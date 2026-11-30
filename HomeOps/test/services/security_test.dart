import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/app_settings.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/models/connection.dart';
import 'package:homeops/models/docker.dart';
import 'package:homeops/models/metrics.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/models/systemd.dart';
import 'package:homeops/services/activity_log.dart';
import 'package:homeops/services/alerts.dart';
import 'package:homeops/services/credential_service.dart';
import 'package:homeops/services/monitoring/monitor_service.dart';
import 'package:homeops/ssh/host_key_verifier.dart';
import 'package:homeops/ssh/ssh_errors.dart';

String key(String name) => File('test/fixtures/keys/$name').readAsStringSync();

ServerConfig server(String id, {AuthMethod auth = AuthMethod.key, String? keyId}) {
  final now = DateTime.now();
  return ServerConfig(id: id, name: 'srv-$id', host: '127.0.0.1', port: 2222, username: 'homeops', authMethod: auth, keyId: keyId, createdAt: now, updatedAt: now);
}

void main() {
  late AppDatabase db;
  late MemorySecretStore secrets;
  late CredentialService creds;

  setUp(() {
    db = AppDatabase.inMemory();
    secrets = MemorySecretStore();
    creds = CredentialService(secrets, KeyRepository(db));
  });
  tearDown(() => db.close());

  group('CredentialService', () {
    test('imports an unencrypted OpenSSH ed25519 key; private key only in secret store', () async {
      final info = await creds.importKey(label: 'lab', pem: key('id_ed25519'));
      expect(info.keyType, 'ssh-ed25519');
      final expected = File('test/fixtures/keys/fingerprints.txt').readAsLinesSync().firstWhere((l) => l.contains('lab-ed25519') && !l.contains('enc'));
      expect(expected, contains(info.fingerprint));
      expect(secrets.values[SecretKeys.privateKey(info.id)], contains('OPENSSH PRIVATE KEY'));
      final dbDump = db.db.select('SELECT * FROM ssh_keys').toString();
      expect(dbDump.contains('PRIVATE KEY'), isFalse);
    });

    test('encrypted key requires the right passphrase', () async {
      await expectLater(
        creds.importKey(label: 'enc', pem: key('id_ed25519_enc')),
        throwsA(isA<ConnectionFailure>().having((f) => f.kind, 'kind', FailureKind.keyInvalid)),
      );
      await expectLater(
        creds.importKey(label: 'enc', pem: key('id_ed25519_enc'), passphrase: 'wrong'),
        throwsA(isA<ConnectionFailure>()),
      );
      final info = await creds.importKey(label: 'enc', pem: key('id_ed25519_enc'), passphrase: 'lab-passphrase');
      expect(info.hasPassphrase, isTrue);
      final s = server('a', keyId: info.id);
      ServerRepository(db).upsert(s);
      final r = await creds.resolve(s);
      expect(r.identities, hasLength(1));
    });

    test('imports PEM RSA and ECDSA keys', () async {
      expect((await creds.importKey(label: 'rsa', pem: key('id_rsa_pem'))).keyType, 'ssh-rsa');
      expect((await creds.importKey(label: 'ec', pem: key('id_ecdsa'))).keyType, startsWith('ecdsa-sha2-nistp256'));
    });

    test('rejects garbage', () async {
      await expectLater(creds.importKey(label: 'x', pem: 'not a key'), throwsA(isA<ConnectionFailure>()));
    });

    test('generated ed25519 key round-trips and produces an authorized_keys line', () async {
      final info = await creds.generateEd25519(label: 'phone');
      expect(info.publicKey, startsWith('ssh-ed25519 AAAA'));
      expect(info.publicKey, endsWith('phone'));
      final pem = secrets.values[SecretKeys.privateKey(info.id)]!;
      final pairs = SSHKeyPair.fromPem(pem);
      expect(pairs.single.type, 'ssh-ed25519');
    });

    test('missing credentials are reported, not guessed', () async {
      await expectLater(creds.resolve(server('p', auth: AuthMethod.password)),
          throwsA(isA<ConnectionFailure>().having((f) => f.kind, 'kind', FailureKind.credentialsMissing)));
      await expectLater(creds.resolve(server('k')), throwsA(isA<ConnectionFailure>()));
    });

    test('sudo password falls back to login password only for password auth', () async {
      final p = server('p', auth: AuthMethod.password);
      await creds.setServerPassword('p', 'login-pw');
      expect(await creds.sudoPassword(p), 'login-pw');
      await creds.setSudoPassword('p', 'sudo-pw');
      expect(await creds.sudoPassword(p), 'sudo-pw');
      final k = server('k');
      await creds.setServerPassword('k', 'x');
      expect(await creds.sudoPassword(k), isNull);
    });

    test('a key in use cannot be deleted', () async {
      final info = await creds.generateEd25519(label: 'used');
      ServerRepository(db).upsert(server('u', keyId: info.id));
      await expectLater(creds.deleteKey(info.id), throwsStateError);
    });
  });

  group('HostKeyVerifier', () {
    late HostKeyVerifier verifier;
    late ServerConfig s;

    setUp(() {
      verifier = HostKeyVerifier(KnownHostRepository(db), ActivityLog(ActivityRepository(db)));
      s = server('h');
      ServerRepository(db).upsert(s);
    });

    test('unknown key is not trusted until approved', () {
      final r = verifier.check(server: s, address: '10.0.0.1', keyType: 'ssh-ed25519', fingerprint: 'SHA256:AAA');
      expect(r.verdict, HostKeyVerdict.unknown);
      expect(r.prompt!.isChange, isFalse);
      verifier.approve(r.prompt!);
      expect(verifier.check(server: s, address: '10.0.0.1', keyType: 'ssh-ed25519', fingerprint: 'SHA256:AAA').verdict, HostKeyVerdict.trusted);
    });

    test('changed key is a mismatch and is logged as a security event', () {
      final first = verifier.check(server: s, address: 'a', keyType: 'ssh-ed25519', fingerprint: 'SHA256:AAA');
      verifier.approve(first.prompt!);
      final r = verifier.check(server: s, address: 'a', keyType: 'ssh-ed25519', fingerprint: 'SHA256:EVIL');
      expect(r.verdict, HostKeyVerdict.mismatch);
      expect(r.prompt!.known!.fingerprint, 'SHA256:AAA');
      final log = ActivityRepository(db).list();
      expect(log.any((e) => e.action == 'Host key mismatch'), isTrue);
      // A different key type is treated as a change, not silently accepted.
      expect(verifier.check(server: s, address: 'a', keyType: 'ssh-rsa', fingerprint: 'SHA256:AAA').verdict, HostKeyVerdict.mismatch);
    });

    test('same key on a new address is trusted (identity follows the key)', () {
      verifier.approve(verifier.check(server: s, address: '192.168.1.10', keyType: 'ssh-ed25519', fingerprint: 'SHA256:K').prompt!);
      expect(verifier.check(server: s, address: '100.64.0.5', keyType: 'ssh-ed25519', fingerprint: 'SHA256:K').verdict, HostKeyVerdict.trusted);
      expect(KnownHostRepository(db).get('h')!.lastAddress, '100.64.0.5');
    });
  });

  group('Error classification', () {
    test('network errors', () {
      expect(classifySshError(const SocketException('Connection refused', osError: OSError('refused', 10061))).kind, FailureKind.unreachable);
      expect(classifySshError(const SocketException('Failed host lookup: x')).message, contains('resolved'));
    });

    test('host key verdicts win over generic errors', () {
      expect(classifySshError(SSHHostkeyError('x'), hostKey: HostKeyVerdict.mismatch).kind, FailureKind.hostKeyChanged);
      expect(classifySshError(SSHHostkeyError('x'), hostKey: HostKeyVerdict.unknown).kind, FailureKind.hostKeyUnknown);
    });

    test('auth failure is not retryable; network failure is', () {
      final auth = classifySshError(SSHAuthFailError('All authentication methods failed'));
      expect(auth.kind, FailureKind.authFailed);
      expect(auth.retryable, isFalse);
      expect(classifySshError(const SocketException('x', osError: OSError('timed out', 10060))).retryable, isTrue);
    });

    test('messages never leak registered secrets', () {
      final secret = 'Sup3rSecretPw';
      MemorySecretStore().write('k', secret);
      final f = classifySshError(Exception('auth failed with $secret'));
      expect(f.toString(), isNot(contains(secret)));
    });
  });

  group('Alerts', () {
    test('derived from real state only', () {
      final s = server('x');
      final m = ServerMetrics(
        timestamp: DateTime.now(),
        cpuPercent: 97,
        memTotal: 100,
        memAvailable: 50,
        disks: const [DiskUsage(device: '/dev/sda1', mount: '/', fsType: 'ext4', total: 100, used: 95, available: 5)],
      );
      final alerts = computeAlerts(
        servers: [s],
        connection: (_) => const ConnectionInfo(status: ConnectionStatus.connected),
        monitor: (_) => MonitorState(metrics: m, lastUpdated: DateTime.now()),
        docker: (_) => DockerInventory(
          availability: DockerAvailability.available,
          fetchedAt: DateTime.now(),
          containers: const [DockerContainer(id: 'a', name: 'immich', image: 'i', state: ContainerState.running, status: 'Up (unhealthy)', health: 'unhealthy')],
        ),
        systemd: (_) => SystemdInventory(available: true, fetchedAt: DateTime.now(), units: const [SystemdUnit(name: 'x.service', active: 'failed', sub: 'failed')]),
        settings: const AppSettings(),
      );
      final titles = alerts.map((a) => a.title).join('|');
      expect(titles, contains('high CPU'));
      expect(titles, contains('almost full'));
      expect(titles, contains('immich unhealthy'));
      expect(titles, contains('failed service'));
      expect(titles, isNot(contains('temperature')), reason: 'no sensor, no alert');
      expect(titles, isNot(contains('memory')));
    });

    test('security problems are critical', () {
      final alerts = computeAlerts(
        servers: [server('y')],
        connection: (_) => const ConnectionInfo(status: ConnectionStatus.hostKeyChanged),
        monitor: (_) => const MonitorState(),
        docker: (_) => null,
        systemd: (_) => null,
        settings: const AppSettings(),
      );
      expect(alerts.single.severity, AlertSeverity.critical);
    });
  });
}
