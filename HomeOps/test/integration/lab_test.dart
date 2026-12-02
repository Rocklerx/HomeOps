// Integration tests against the local HomeOpsTestLab WSL distribution.
//
// The lab is a disposable Ubuntu 24.04 system created by testlab/create_lab.py
// and testlab/provision.sh. It runs OpenSSH on 127.0.0.1:2222, systemd and
// Docker. These tests only ever contact that lab. When the lab is not
// reachable every test is skipped (and reported as skipped, not passed).
//
// Run only these tests:   flutter test test/integration
// Run everything else:    flutter test --exclude-tags lab
@Tags(['lab'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/core/shell.dart';
import 'package:homeops/models/activity.dart';
import 'package:homeops/models/connection.dart';
import 'package:homeops/models/docker.dart';
import 'package:homeops/models/host_key.dart';
import 'package:homeops/models/remote_file.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/models/systemd.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/discovery/discovery_service.dart';
import 'package:homeops/services/files/sftp_service.dart';
import 'package:homeops/services/files/transfer_manager.dart';
import 'package:homeops/services/key_installer.dart';
import 'package:homeops/services/terminal/terminal_manager.dart';

final String labHost = Platform.environment['HOMEOPS_LAB_HOST'] ?? '127.0.0.1';
final int labPort = int.tryParse(Platform.environment['HOMEOPS_LAB_PORT'] ?? '') ?? 2222;
const String labDistro = 'HomeOpsTestLab';

/// A port on the lab host where nothing listens.
const int closedPort = 2299;

const Map<String, String> labPasswords = {
  'homeops': 'homeops-lab-pass',
  'nopass': 'nopass-lab-pass',
  'limited': 'limited-lab-pass',
};

bool _probeLab() {
  try {
    final s = RawSynchronousSocket.connectSync(labHost, labPort);
    s.closeSync();
    return true;
  } catch (_) {
    return false;
  }
}

final bool labUp = _probeLab();
final Object labSkip = labUp ? false : 'HomeOpsTestLab is not reachable at $labHost:$labPort';

/// `wsl.exe` is used to change the lab from outside (stop sshd, check state).
final bool canControlLab = Platform.isWindows && labHost == '127.0.0.1';

Future<String> labRoot(String command) async {
  final r = await Process.run('wsl', ['-d', labDistro, '-u', 'root', '--', 'sh', '-c', command]);
  return '${r.stdout}'.trim();
}

Future<HostKeyDecision> trustAll(HostKeyPrompt p) async => HostKeyDecision.trust;

Future<ServerConfig> addPasswordServer(
  AppServices s,
  String user, {
  SudoMode sudo = SudoMode.none,
  int? port,
  String? password,
  String? host,
  List<String> alternates = const [],
}) async {
  final server = s.newServer(
    name: 'lab-$user',
    host: host ?? labHost,
    port: port ?? labPort,
    username: user,
    authMethod: AuthMethod.password,
    sudoMode: sudo,
    alternateAddresses: alternates,
  );
  s.saveServer(server, isNew: true);
  await s.credentials.setServerPassword(server.id, password ?? labPasswords[user]);
  return server;
}

Future<void> waitFor(bool Function() condition, {Duration timeout = const Duration(seconds: 20), String? what}) async {
  final end = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('Timed out waiting for ${what ?? 'condition'}');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Matcher failureKind(FailureKind kind) =>
    isA<ConnectionFailure>().having((f) => f.kind, 'kind', kind);

String fixtureKey(String name) => File('test/fixtures/keys/$name').readAsStringSync();

/// Writes [size] bytes of pseudo-random data (deterministic, every MiB differs).
Future<void> writeTestFile(File f, int size) async {
  final rnd = Random(42);
  final block = Uint8List(1 << 20);
  for (var i = 0; i < block.length; i++) {
    block[i] = rnd.nextInt(256);
  }
  final sink = f.openWrite();
  var written = 0;
  var n = 0;
  while (written < size) {
    final len = min(block.length, size - written);
    final chunk = Uint8List.fromList(block.sublist(0, len));
    if (len >= 4) ByteData.sublistView(chunk).setUint32(0, n++);
    sink.add(chunk);
    written += len;
  }
  await sink.close();
}

Future<String> sha256OfFile(File f) async => (await sha256.bind(f.openRead()).first).toString();

AppServices newServices() {
  final s = AppServices.forTesting();
  s.connections.promptHandler = trustAll;
  return s;
}

void main() {
  group('HomeOpsTestLab', skip: labSkip, () {
    group('connection and host keys', () {
      late AppServices s;
      setUp(() => s = newServices());
      tearDown(() => s.dispose());

      test('first connection asks for approval and the fingerprint matches OpenSSH', () async {
        final server = await addPasswordServer(s, 'homeops');
        HostKeyPrompt? asked;
        s.connections.promptHandler = (p) async {
          asked = p;
          return HostKeyDecision.trust;
        };
        final conn = s.connections.of(server);
        await conn.ensure(interactive: true);

        expect(asked, isNotNull);
        expect(asked!.isChange, isFalse);
        expect(conn.info.value.status, ConnectionStatus.connected);
        expect(conn.info.value.serverVersion, contains('OpenSSH'));
        final known = s.hostKeys.known(server.id)!;
        expect(known.fingerprint, asked!.fingerprint);

        final keys = await conn.run(r'for f in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$f"; done');
        expect(keys.stdout, contains(known.fingerprint), reason: 'HomeOps must show the same fingerprint as ssh-keygen');
        final who = await conn.run('id -un');
        expect(who.stdout.trim(), 'homeops');
        final actions = s.activity.list(serverId: server.id).map((e) => e.action);
        expect(actions, containsAll(['Host key approved', 'Connected']));
      });

      test('an approved key is accepted again without asking', () async {
        final server = await addPasswordServer(s, 'homeops');
        final conn = s.connections.of(server);
        await conn.ensure(interactive: true);
        conn.disconnect();
        var prompts = 0;
        s.connections.promptHandler = (p) async {
          prompts++;
          return HostKeyDecision.reject;
        };
        await conn.ensure(); // background connection
        expect(conn.isConnected, isTrue);
        expect(prompts, 0);
      });

      test('a background connection never trusts an unknown key', () async {
        final server = await addPasswordServer(s, 'homeops');
        var prompts = 0;
        s.connections.promptHandler = (p) async {
          prompts++;
          return HostKeyDecision.trust;
        };
        final conn = s.connections.of(server);
        await expectLater(conn.ensure(), throwsA(failureKind(FailureKind.hostKeyUnknown)));
        expect(prompts, 0, reason: 'background connections never show dialogs');
        expect(s.hostKeys.known(server.id), isNull);
        expect(s.connections.pendingHostKeys.value.map((p) => p.server.id), contains(server.id));
        expect(conn.info.value.status, ConnectionStatus.hostKeyUnknown);
      });

      test('rejecting an unknown key cancels the connection and stores nothing', () async {
        final server = await addPasswordServer(s, 'homeops');
        s.connections.promptHandler = (p) async => HostKeyDecision.reject;
        final conn = s.connections.of(server);
        await expectLater(conn.ensure(interactive: true), throwsA(failureKind(FailureKind.hostKeyUnknown)));
        expect(s.hostKeys.known(server.id), isNull);
        expect(conn.isConnected, isFalse);
      });

      test('a changed host key is blocked, logged and never silently accepted', () async {
        final server = await addPasswordServer(s, 'homeops');
        final conn = s.connections.of(server);
        await conn.ensure(interactive: true);
        final real = s.hostKeys.known(server.id)!;
        conn.disconnect();

        // Pretend a different key was approved earlier, as if another machine
        // now answers on this address.
        final now = DateTime.now();
        s.knownHosts.put(KnownHostKey(
          serverId: server.id,
          keyType: real.keyType,
          fingerprint: 'SHA256:${base64.encode(List.filled(32, 7)).replaceAll('=', '')}',
          approvedAt: now,
          lastSeenAt: now,
        ));
        var prompts = 0;
        s.connections.promptHandler = (p) async {
          prompts++;
          return HostKeyDecision.trust;
        };
        await expectLater(conn.ensure(interactive: true), throwsA(failureKind(FailureKind.hostKeyChanged)));
        expect(prompts, 0, reason: 'a changed key is never offered as a simple approval');
        expect(conn.info.value.status, ConnectionStatus.hostKeyChanged);
        expect(s.connections.pendingHostKeys.value.single.isChange, isTrue);
        final security = s.activity.list(serverId: server.id, category: ActivityCategory.security);
        expect(security.any((e) => e.action == 'Host key mismatch' && e.outcome == ActivityOutcome.failure), isTrue);
        // The approved (fake) key is still the stored one.
        expect(s.hostKeys.known(server.id)!.fingerprint, isNot(real.fingerprint));
        // Background attempts do not reconnect while the problem is unresolved.
        final sw = Stopwatch()..start();
        await expectLater(conn.ensure(), throwsA(isA<ConnectionFailure>()));
        expect(sw.elapsedMilliseconds, lessThan(500));
      });

      test('a wrong password is an authentication failure and is not retried in the background', () async {
        final server = await addPasswordServer(s, 'homeops', password: 'definitely-wrong');
        final conn = s.connections.of(server);
        await expectLater(conn.ensure(interactive: true), throwsA(failureKind(FailureKind.authFailed)));
        expect(conn.info.value.status, ConnectionStatus.authFailed);
        expect(conn.info.value.nextRetryAt, isNull);
        final sw = Stopwatch()..start();
        await expectLater(conn.ensure(), throwsA(isA<ConnectionFailure>()));
        expect(sw.elapsedMilliseconds, lessThan(500), reason: 'no new login attempt');
        final message = conn.info.value.failure!.toString();
        expect(message, isNot(contains('definitely-wrong')));
      });

      test('a closed port is reported as offline and scheduled for retry', () async {
        final server = await addPasswordServer(s, 'homeops', port: closedPort);
        final conn = s.connections.of(server);
        await expectLater(
          conn.ensure(interactive: true),
          throwsA(isA<ConnectionFailure>().having((f) => f.retryable, 'retryable', isTrue)),
        );
        expect(conn.info.value.status, ConnectionStatus.unreachable);
        expect(conn.info.value.nextRetryAt, isNotNull);
      });

      test('an alternate address is used when the primary one fails, and remembered', () async {
        final server = await addPasswordServer(s, 'homeops', host: 'homeops-lab.invalid', alternates: [labHost]);
        final conn = s.connections.of(server);
        final h = await conn.ensure(interactive: true);
        expect(h.address, labHost);
        final stored = s.servers.get(server.id)!;
        expect(stored.lastGoodAddress, labHost);
        expect(stored.candidateAddresses.first, labHost);
      }, timeout: const Timeout(Duration(seconds: 90)));

      test('discovery probe reads the same host key without logging in', () async {
        final probe = await DiscoveryService.probeHostKey(labHost, labPort);
        expect(probe, isNotNull);
        expect(probe!.banner, contains('OpenSSH'));
        final server = await addPasswordServer(s, 'homeops');
        await s.connections.of(server).ensure(interactive: true);
        expect(probe.fingerprint, s.hostKeys.known(server.id)!.fingerprint);
        expect(probe.type, s.hostKeys.known(server.id)!.keyType);
      });

      test('sudo runs as root and the password never appears in a command line', () async {
        final server = await addPasswordServer(s, 'homeops', sudo: SudoMode.password);
        final conn = s.connections.of(server);
        final id = await conn.run('id -u', privileged: true, interactive: true);
        expect(id.stdout.trim(), '0', reason: id.errorText);
        final ps = await conn.run('ps -eo args', privileged: true);
        expect(ps.ok, isTrue, reason: ps.errorText);
        expect(ps.stdout, contains('sudo'));
        expect(ps.stdout, isNot(contains('homeops-lab-pass')));
      });

      test('passwordless sudo (NOPASSWD) runs as root', () async {
        final server = await addPasswordServer(s, 'nopass', sudo: SudoMode.passwordless);
        final r = await s.connections.of(server).run('id -u', privileged: true, interactive: true);
        expect(r.stdout.trim(), '0', reason: r.errorText);
      });
    });

    group('key authentication', () {
      late AppServices s;
      late ServerConfig pwServer;
      setUp(() async {
        s = newServices();
        pwServer = await addPasswordServer(s, 'homeops');
      });
      tearDown(() async {
        // Remove the keys these tests added to the lab user.
        await s.connections
            .of(pwServer)
            .run("sed -i '/ homeops-itest/d' \"\$HOME/.ssh/authorized_keys\" 2>/dev/null; true", interactive: true);
        s.dispose();
      });

      Future<void> loginWith(SshKeyInfo key) async {
        await installPublicKey(connection: s.connections.of(pwServer), key: key, activity: s.activity);
        final server = s.newServer(
          name: 'lab-key-${key.keyType}',
          host: labHost,
          port: labPort,
          username: 'homeops',
          keyId: key.id,
        );
        s.saveServer(server, isNew: true);
        final conn = s.connections.of(server);
        await conn.ensure(interactive: true);
        final r = await conn.run('id -un');
        expect(r.stdout.trim(), 'homeops');
      }

      test('generated Ed25519 key, installed like ssh-copy-id (idempotent)', () async {
        final key = await s.credentials.generateEd25519(label: 'homeops-itest-gen');
        await loginWith(key);
        await installPublicKey(connection: s.connections.of(pwServer), key: key, activity: s.activity);
        final r = await s.connections.of(pwServer).run('grep -c -F ${shQuote(key.publicKey)} "\$HOME/.ssh/authorized_keys"');
        expect(r.stdout.trim(), '1');
        final perms = await s.connections.of(pwServer).run(r'stat -c %a "$HOME/.ssh" "$HOME/.ssh/authorized_keys"');
        expect(perms.stdout.trim().split('\n'), ['700', '600']);
      });

      test('imported passphrase-protected OpenSSH key', () async {
        final key = await s.credentials.importKey(
          label: 'homeops-itest-enc',
          pem: fixtureKey('id_ed25519_enc'),
          passphrase: 'lab-passphrase',
        );
        await loginWith(key);
      });

      test('imported PEM RSA key (rsa-sha2 signatures accepted by OpenSSH 9)', () async {
        final key = await s.credentials.importKey(label: 'homeops-itest-rsa', pem: fixtureKey('id_rsa_pem'));
        await loginWith(key);
      });

      test('imported ECDSA key', () async {
        final key = await s.credentials.importKey(label: 'homeops-itest-ec', pem: fixtureKey('id_ecdsa'));
        await loginWith(key);
      });

      test('a key the server does not know is rejected', () async {
        final key = await s.credentials.generateEd25519(label: 'homeops-itest-unknown');
        final server = s.newServer(name: 'lab-badkey', host: labHost, port: labPort, username: 'homeops', keyId: key.id);
        s.saveServer(server, isNew: true);
        await expectLater(s.connections.of(server).ensure(interactive: true), throwsA(failureKind(FailureKind.authFailed)));
      });
    });

    group('monitoring', () {
      late AppServices s;
      setUp(() => s = newServices());
      tearDown(() => s.dispose());

      test('collects real metrics and computes rates from consecutive samples', () async {
        final server = await addPasswordServer(s, 'homeops');
        await s.monitor.refreshNow(server.id);
        var st = s.monitor.current(server.id);
        expect(st.error, isNull);
        expect(st.metrics, isNotNull);
        expect(st.metrics!.cpuPercent, isNull, reason: 'one sample cannot give a CPU rate');

        await Future<void>.delayed(const Duration(seconds: 2));
        await s.monitor.refreshNow(server.id);
        st = s.monitor.current(server.id);
        final m = st.metrics!;
        final info = st.staticInfo!;
        expect(m.cpuPercent, inInclusiveRange(0, 100));
        expect(m.perCorePercent.length, info.cpuThreads);
        expect(m.disks.map((d) => d.mount), contains('/'));
        expect(m.interfaces.map((i) => i.name), contains('eth0'));
        expect(m.interfaces.firstWhere((i) => i.name == 'eth0').rxBps, isNotNull);
        expect(m.uptimeSeconds, greaterThan(0));
        expect(s.metricsRepo.count(server.id), 1, reason: 'history sample stored once rates exist');
        expect(s.snapshots.get(server.id, 'static'), isNotNull);

        // Cross-check with the server's own tools.
        final conn = s.connections.of(server);
        final host = await conn.run('hostname');
        expect(info.hostname, host.stdout.trim());
        final mem = await conn.run("awk '/^MemTotal:/ {print \$2}' /proc/meminfo");
        expect(m.memTotal, int.parse(mem.stdout.trim()) * 1024);
        final cores = await conn.run('nproc --all');
        expect(info.cpuThreads, int.parse(cores.stdout.trim()));
        final df = await conn.run("df -B1 --output=size / | tail -n 1");
        expect(m.disks.firstWhere((d) => d.mount == '/').total, int.parse(df.stdout.trim()));
      });

      test('works for a user without any extra rights', () async {
        final server = await addPasswordServer(s, 'limited');
        await s.monitor.refreshNow(server.id);
        final st = s.monitor.current(server.id);
        expect(st.error, isNull);
        expect(st.metrics!.memTotal, greaterThan(0));
        expect(st.staticInfo!.dockerAvailable, isNotNull);
      });
    });

    group('docker', () {
      late AppServices s;
      late ServerConfig server;
      setUp(() async {
        s = newServices();
        server = await addPasswordServer(s, 'homeops');
      });
      tearDown(() async {
        // Leave lab-worker running for the next run.
        await s.connections.of(server).run('docker start lab-worker >/dev/null 2>&1; true', interactive: true);
        s.dispose();
      });

      DockerContainer byName(DockerInventory inv, String name) => inv.containers.firstWhere((c) => c.name == name);

      test('lists containers with state, health, compose project and live stats', () async {
        final inv = await s.docker.refresh(server, withStats: true, interactive: true);
        expect(inv.availability, DockerAvailability.available, reason: inv.message);
        expect(inv.version, isNotNull);
        expect(inv.usedSudo, isFalse);
        expect(inv.containers.map((c) => c.name), containsAll(['lab-web', 'lab-worker', 'lab-stopped']));
        final web = byName(inv, 'lab-web');
        expect(web.isRunning, isTrue);
        expect(web.health, 'healthy');
        expect(web.composeProject, 'homeops-lab');
        expect(web.ports, contains('8080'));
        expect(web.memUsage, greaterThan(0));
        expect(byName(inv, 'lab-stopped').state, ContainerState.created);
      });

      test('restart, stop and start are verified against the real container state', () async {
        var inv = await s.docker.refresh(server, interactive: true);
        var worker = byName(inv, 'lab-worker');
        final conn = s.connections.of(server);
        Future<String> realState() async =>
            (await conn.run("docker inspect -f '{{.State.Status}}' lab-worker")).stdout.trim();

        if (!worker.isRunning) {
          expect((await s.docker.action(server, worker, ContainerAction.start)).success, isTrue);
          inv = await s.docker.refresh(server, interactive: true);
          worker = byName(inv, 'lab-worker');
        }
        final startedBefore = worker.startedAt!;

        var r = await s.docker.action(server, worker, ContainerAction.restart);
        expect(r.success, isTrue, reason: r.message);
        expect(r.state, ContainerState.running);
        inv = await s.docker.refresh(server, interactive: true);
        expect(byName(inv, 'lab-worker').startedAt!.isAfter(startedBefore), isTrue);

        r = await s.docker.action(server, worker, ContainerAction.stop);
        expect(r.success, isTrue, reason: r.message);
        expect(r.state, ContainerState.exited);
        expect(await realState(), 'exited');

        r = await s.docker.action(server, worker, ContainerAction.start);
        expect(r.success, isTrue, reason: r.message);
        expect(await realState(), 'running');

        final logged = s.activity.list(serverId: server.id, category: ActivityCategory.docker).map((e) => e.action);
        expect(logged, containsAll(['Restart container', 'Stop container', 'Start container']));
      }, timeout: const Timeout(Duration(minutes: 3)));

      test('logs, live log follow and inspect with masked environment values', () async {
        final inv = await s.docker.refresh(server, interactive: true);
        final worker = byName(inv, 'lab-worker');
        final logs = await s.docker.logs(server, worker, tail: 20);
        expect(logs, contains('tick'));
        final live = await s.docker
            .followLogs(server, worker, tail: 1)
            .firstWhere((chunk) => chunk.contains('tick'))
            .timeout(const Duration(seconds: 20));
        expect(live, contains('tick'));
        final masked = await s.docker.inspect(server, worker);
        expect(masked, isNot(contains('lab-secret-value')));
        expect(masked, contains('SECRET_TOKEN='));
        final revealed = await s.docker.inspect(server, worker, revealEnv: true);
        expect(revealed, contains('lab-secret-value'));
      });

      test('container ids that did not come from the server are refused', () async {
        await s.docker.refresh(server, interactive: true);
        const injected = DockerContainer(id: 'abc; reboot', name: 'x', image: 'x', state: ContainerState.running, status: '');
        await expectLater(s.docker.action(server, injected, ContainerAction.stop), throwsArgumentError);
        final unknown = DockerContainer(id: 'a' * 64, name: 'x', image: 'x', state: ContainerState.running, status: '');
        await expectLater(s.docker.action(server, unknown, ContainerAction.stop), throwsStateError);
      });

      test('a user without Docker access gets an explanation instead of data', () async {
        final limited = await addPasswordServer(s, 'limited');
        final inv = await s.docker.refresh(limited, interactive: true);
        expect(inv.availability, DockerAvailability.permissionDenied);
        expect(inv.containers, isEmpty);
        expect(inv.message, contains('docker'));
      });

      test('sudo is used automatically when the user is not in the docker group', () async {
        final np = await addPasswordServer(s, 'nopass', sudo: SudoMode.passwordless);
        final inv = await s.docker.refresh(np, interactive: true);
        expect(inv.availability, DockerAvailability.available, reason: inv.message);
        expect(inv.usedSudo, isTrue);
        expect(inv.containers.map((c) => c.name), contains('lab-web'));
      });
    });

    group('systemd', () {
      late AppServices s;
      late ServerConfig server;
      const demo = 'homeops-demo.service';
      setUp(() async {
        s = newServices();
        server = await addPasswordServer(s, 'homeops', sudo: SudoMode.password);
      });
      tearDown(() async {
        await s.connections.of(server).run('systemctl disable --now $demo', privileged: true, interactive: true);
        s.dispose();
      });

      SystemdUnit unit(SystemdInventory inv, String name) => inv.units.firstWhere((u) => u.name == name);
      Future<String> isActive() async =>
          (await s.connections.of(server).run('systemctl is-active $demo', interactive: true)).stdout.trim();
      Future<String> isEnabled() async =>
          (await s.connections.of(server).run('systemctl is-enabled $demo', interactive: true)).stdout.trim();

      test('lists services with their real state', () async {
        final inv = await s.systemd.refresh(server, interactive: true);
        expect(inv.available, isTrue, reason: inv.message);
        expect(unit(inv, 'ssh.service').isActive, isTrue);
        expect(unit(inv, demo).unitFileState, 'disabled');
        expect(unit(inv, demo).isActive, isFalse);
      });

      test('start, restart, stop, enable and disable via sudo, each verified', () async {
        final inv = await s.systemd.refresh(server, interactive: true);
        final u = unit(inv, demo);

        var r = await s.systemd.action(server, u, ServiceAction.start);
        expect(r.success, isTrue, reason: r.message);
        expect(await isActive(), 'active');

        r = await s.systemd.action(server, u, ServiceAction.restart);
        expect(r.success, isTrue, reason: r.message);
        expect(await isActive(), 'active');

        final status = await s.systemd.status(server, u);
        expect(status, contains(demo));
        expect(status, contains('active (running)'));
        final logs = await s.systemd.logs(server, u);
        expect(logs, contains('homeops-demo heartbeat'));

        r = await s.systemd.action(server, u, ServiceAction.stop);
        expect(r.success, isTrue, reason: r.message);
        expect(await isActive(), 'inactive');

        r = await s.systemd.action(server, u, ServiceAction.enable);
        expect(r.success, isTrue, reason: r.message);
        expect(await isEnabled(), 'enabled');

        r = await s.systemd.action(server, u, ServiceAction.disable);
        expect(r.success, isTrue, reason: r.message);
        expect(await isEnabled(), 'disabled');

        final logged = s.activity.list(serverId: server.id, category: ActivityCategory.service);
        expect(logged.where((e) => e.outcome == ActivityOutcome.success).map((e) => e.action),
            containsAll(['Start service', 'Restart service', 'Stop service', 'Enable service', 'Disable service']));
      }, timeout: const Timeout(Duration(minutes: 2)));

      test('a user without rights gets a clear message and nothing changes', () async {
        final limited = await addPasswordServer(s, 'limited');
        final inv = await s.systemd.refresh(limited, interactive: true);
        final r = await s.systemd.action(limited, unit(inv, demo), ServiceAction.start);
        expect(r.success, isFalse);
        expect(r.message, contains('needs root'));
        expect(await isActive(), 'inactive');
      });

      test('a wrong sudo password is reported and nothing changes', () async {
        final wrong = await addPasswordServer(s, 'homeops', sudo: SudoMode.password);
        await s.credentials.setSudoPassword(wrong.id, 'wrong-sudo-password');
        final inv = await s.systemd.refresh(wrong, interactive: true);
        final r = await s.systemd.action(wrong, unit(inv, demo), ServiceAction.start);
        expect(r.success, isFalse);
        expect(r.message, contains('sudo'));
        expect(r.message, isNot(contains('wrong-sudo-password')));
        expect(await isActive(), 'inactive');
      }, timeout: const Timeout(Duration(minutes: 1)));

      test('service names that did not come from the server are refused', () async {
        await s.systemd.refresh(server, interactive: true);
        await expectLater(
          s.systemd.action(server, const SystemdUnit(name: 'x.service; reboot'), ServiceAction.stop),
          throwsArgumentError,
        );
        await expectLater(
          s.systemd.action(server, const SystemdUnit(name: 'not-listed.service'), ServiceAction.stop),
          throwsStateError,
        );
      });
    });

    group('files (SFTP)', () {
      late AppServices s;
      late ServerConfig server;
      late String root;
      late Directory local;
      setUp(() async {
        s = newServices();
        server = await addPasswordServer(s, 'homeops');
        final home = await s.files.home(server);
        expect(home, '/home/homeops');
        root = '$home/homeops-itest-${DateTime.now().microsecondsSinceEpoch}';
        await s.files.mkdir(server, root);
        local = Directory.systemTemp.createTempSync('homeops_itest_');
      });
      tearDown(() async {
        await s.connections.of(server).run('rm -rf -- ${shQuote(root)}', interactive: true);
        s.dispose();
        // Another program (for example a virus scanner looking into the new
        // .tar.gz) can still hold a file that was just written; seen once on
        // 2 Dec with the temporary folder on D:. Try again for up to 5 s.
        for (var i = 0;; i++) {
          try {
            local.deleteSync(recursive: true);
            break;
          } on FileSystemException {
            if (i >= 9) rethrow;
            await Future<void>.delayed(const Duration(milliseconds: 500));
          }
        }
      });

      Future<List<String>> names(String dir) async => (await s.files.list(server, dir)).map((e) => e.name).toList();

      test('create, list, rename, copy, move, chmod, symlinks, search and delete', () async {
        final f = s.files;
        final conn = s.connections.of(server);
        await f.createFile(server, '$root/a.txt');
        await expectLater(f.createFile(server, '$root/a.txt'), throwsA(isA<RemoteFileException>()));
        await f.mkdir(server, '$root/sub');
        await f.rename(server, '$root/a.txt', '$root/b.txt');
        expect(await f.exists(server, '$root/a.txt'), isFalse);
        expect(await f.exists(server, '$root/b.txt'), isTrue);

        await f.createFile(server, '$root/c.txt');
        await expectLater(f.rename(server, '$root/c.txt', '$root/b.txt'), throwsA(isA<RemoteFileException>()),
            reason: 'rename never overwrites an existing file');

        await f.copy(server, ['$root/b.txt'], '$root/sub');
        expect(await f.exists(server, '$root/sub/b.txt'), isTrue);
        expect(await f.exists(server, '$root/b.txt'), isTrue);

        await f.mkdir(server, '$root/dest');
        await f.move(server, ['$root/c.txt'], '$root/dest');
        expect(await f.exists(server, '$root/dest/c.txt'), isTrue);
        expect(await f.exists(server, '$root/c.txt'), isFalse);

        await f.chmod(server, '$root/b.txt', 0x1A0); // 0640
        expect((await f.stat(server, '$root/b.txt')).mode, 0x1A0);
        expect((await conn.run('stat -c %a ${shQuote('$root/b.txt')}')).stdout.trim(), '640');

        await conn.run('ln -s b.txt ${shQuote('$root/link')}');
        final entries = await f.list(server, root);
        expect(entries.map((e) => e.name), containsAll(['b.txt', 'sub', 'dest', 'link']));
        final link = entries.firstWhere((e) => e.name == 'link');
        expect(link.isSymlink, isTrue);
        expect(link.linkTarget, 'b.txt');
        expect(entries.firstWhere((e) => e.name == 'b.txt').owner, 'homeops');

        final found = await f.search(server, root, 'B.TX');
        expect(found.map((e) => e.path), containsAll(['$root/b.txt', '$root/sub/b.txt']));

        final removed = await f.delete(server, [entries.firstWhere((e) => e.name == 'sub'), link]);
        expect(removed, 3);
        expect(await f.exists(server, '$root/sub'), isFalse);
        expect(await f.exists(server, '$root/b.txt'), isTrue, reason: 'deleting a link keeps its target');
      });

      test('protected system folders cannot be deleted', () async {
        const etc = RemoteEntry(name: 'etc', path: '/etc', type: RemoteEntryType.directory);
        await expectLater(s.files.delete(server, [etc]), throwsA(isA<RemoteFileException>()));
        final r = await s.connections.of(server).run('test -d /etc && echo present');
        expect(r.stdout.trim(), 'present');
      });

      test('text editing saves atomically, keeps permissions and detects conflicting edits', () async {
        final f = s.files;
        final conn = s.connections.of(server);
        final path = '$root/config.yml';
        await conn.run("printf 'a: 1\\n' > ${shQuote(path)} && chmod 600 ${shQuote(path)}");
        final opened = await f.readText(server, path);
        expect(opened.content, 'a: 1\n');

        final saved = await f.writeText(server, path, 'a: 2\n', original: opened);
        expect((await conn.run('cat ${shQuote(path)}')).stdout, 'a: 2\n');
        expect((await f.stat(server, path)).mode, 0x180, reason: 'permissions are kept');
        expect((await names(root)).where((n) => n.contains('homeops-')), isEmpty, reason: 'no temporary files left');

        // Same size, different content: detected through the modification time.
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        await conn.run("printf 'a: 9\\n' > ${shQuote(path)}");
        await expectLater(f.writeText(server, path, 'a: 5\n', original: saved), throwsA(isA<RemoteFileException>()));
        expect((await conn.run('cat ${shQuote(path)}')).stdout, 'a: 9\n', reason: 'the other edit is not overwritten');

        await f.writeText(server, path, 'a: 5\n', original: saved, force: true);
        expect((await conn.run('cat ${shQuote(path)}')).stdout, 'a: 5\n');
      });

      test('Windows line endings are preserved when saving', () async {
        final f = s.files;
        final conn = s.connections.of(server);
        final path = '$root/crlf.txt';
        await conn.run("printf 'x\\r\\ny\\r\\n' > ${shQuote(path)}");
        final opened = await f.readText(server, path);
        expect(opened.hadCrlf, isTrue);
        expect(opened.content, 'x\ny\n');
        await f.writeText(server, path, 'x\ny\nz\n', original: opened);
        final cr = await conn.run("tr -cd '\\r' < ${shQuote(path)} | wc -c");
        expect(cr.stdout.trim(), '3');
      });

      test('binary files are not opened as text', () async {
        final path = '$root/blob.bin';
        await s.connections.of(server).run('head -c 4096 /dev/urandom > ${shQuote(path)}');
        await expectLater(s.files.readText(server, path), throwsA(isA<RemoteFileException>()));
      });

      test('large upload and download are streamed and verified with SHA-256', () async {
        final src = File('${local.path}${Platform.pathSeparator}big.bin');
        await writeTestFile(src, 48 * 1024 * 1024);
        final localHash = await sha256OfFile(src);

        final up = s.transfers.upload(server: server, remoteDir: root, name: 'big.bin', localPath: src.path);
        expect(await s.transfers.wait(up), TransferState.completed, reason: up.error);
        expect(up.transferred, 48 * 1024 * 1024);
        expect(await s.files.remoteSha256(server, '$root/big.bin'), localHash);
        expect((await names(root)).where((n) => n.contains('homeops-part')), isEmpty);

        final again = s.transfers.upload(server: server, remoteDir: root, name: 'big.bin', localPath: src.path);
        expect(await s.transfers.wait(again), TransferState.failed);
        expect(again.error, contains('already exists'));

        final entry = await s.files.stat(server, '$root/big.bin');
        final dst = '${local.path}${Platform.pathSeparator}big.download';
        final down = s.transfers.download(server: server, remote: entry, localPath: dst);
        expect(await s.transfers.wait(down), TransferState.completed, reason: down.error);
        expect(await sha256OfFile(File(dst)), localHash);
        expect(File('$dst.part').existsSync(), isFalse);

        final over = s.transfers.download(server: server, remote: entry, localPath: dst);
        expect(await s.transfers.wait(over), TransferState.failed, reason: 'no silent local overwrite');
      }, timeout: const Timeout(Duration(minutes: 5)));

      test('cancelled transfers leave no partial files on either side', () async {
        final src = File('${local.path}${Platform.pathSeparator}cancel.bin');
        await writeTestFile(src, 96 * 1024 * 1024);
        final up = s.transfers.upload(server: server, remoteDir: root, name: 'cancel.bin', localPath: src.path);
        await waitFor(() => up.transferred > 0 || !up.isActive, what: 'upload progress');
        up.cancel();
        expect(await s.transfers.wait(up), TransferState.cancelled);
        final remote = await names(root);
        expect(remote, isNot(contains('cancel.bin')));
        expect(remote.where((n) => n.contains('homeops-part')), isEmpty);

        await s.connections.of(server).run('head -c 100663296 /dev/zero > ${shQuote('$root/zeros.bin')}');
        final entry = await s.files.stat(server, '$root/zeros.bin');
        final dst = '${local.path}${Platform.pathSeparator}zeros.bin';
        final down = s.transfers.download(server: server, remote: entry, localPath: dst);
        await waitFor(() => down.transferred > 0 || !down.isActive, what: 'download progress');
        down.cancel();
        expect(await s.transfers.wait(down), TransferState.cancelled);
        expect(File(dst).existsSync(), isFalse);
        expect(File('$dst.part').existsSync(), isFalse);
      }, timeout: const Timeout(Duration(minutes: 3)));

      test('folder download is streamed as a valid .tar.gz', () async {
        final conn = s.connections.of(server);
        await conn.run('mkdir -p ${shQuote('$root/folder/inner')} && echo hello > ${shQuote('$root/folder/inner/hello.txt')}');
        final folder = await s.files.stat(server, '$root/folder');
        final dst = '${local.path}${Platform.pathSeparator}folder.tar.gz';
        final t = s.transfers.downloadFolderArchive(server: server, folder: folder, localPath: dst);
        expect(await s.transfers.wait(t), TransferState.completed, reason: t.error);
        final bytes = File(dst).readAsBytesSync();
        expect(bytes.sublist(0, 2), [0x1f, 0x8b], reason: 'gzip header');
        final tar = gzip.decode(bytes);
        expect(latin1.decode(tar, allowInvalid: true), contains('folder/inner/hello.txt'));
      });
    });

    group('terminal', () {
      late AppServices s;
      setUp(() => s = newServices());
      tearDown(() => s.dispose());

      test('real PTY shell: input, output, UTF-8, Ctrl+C and resize', () async {
        final server = await addPasswordServer(s, 'homeops');
        final t = s.terminals.open(server);
        await waitFor(() => t.state == TerminalSessionState.connected, what: 'shell');
        String screen() => t.terminal.buffer.getText();

        t.terminal.textInput('tty; echo HOMEOPS_\$((6*7))\r');
        await waitFor(() => screen().contains('HOMEOPS_42'), what: 'command output');
        expect(screen(), contains('/dev/pts/'));

        t.terminal.textInput("printf '\\342\\234\\223 utf8 ok\\n'\r");
        await waitFor(() => screen().contains('\u2713 utf8 ok'), what: 'UTF-8 output');

        t.terminal.textInput('sleep 30\r');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        t.terminal.textInput('\x03'); // Ctrl+C
        t.terminal.textInput('echo AFTER_\$((1+1))\r');
        await waitFor(() => screen().contains('AFTER_2'), timeout: const Duration(seconds: 10), what: 'Ctrl+C');

        t.terminal.resize(100, 30);
        t.terminal.textInput('stty size\r');
        await waitFor(() => screen().contains('30 100'), what: 'resize');

        t.terminal.textInput('exit\r');
        await waitFor(() => t.state == TerminalSessionState.closed, what: 'shell exit');
      }, timeout: const Timeout(Duration(minutes: 1)));

      test('several tabs share one SSH connection', () async {
        final server = await addPasswordServer(s, 'homeops');
        final a = s.terminals.open(server);
        final b = s.terminals.open(server);
        await waitFor(() => a.isOpen && b.isOpen, what: 'two shells');
        expect(s.terminals.sessions.length, 2);
        a.terminal.textInput('echo TAB_A\r');
        b.terminal.textInput('echo TAB_B\r');
        await waitFor(() => a.terminal.buffer.getText().contains('TAB_A') && b.terminal.buffer.getText().contains('TAB_B'));
        expect(a.terminal.buffer.getText(), isNot(contains('TAB_B')));
        s.terminals.closeSession(a.id);
        expect(s.terminals.sessions.single.id, b.id);
        expect(s.connections.of(server).isConnected, isTrue);
      });
    });

    group('offline and recovery', skip: canControlLab ? false : 'needs wsl.exe to stop the lab sshd', () {
      test('going offline is detected, cached data stays visible and reconnect works', () async {
        final s = newServices();
        addTearDown(s.dispose);
        addTearDown(() => labRoot('systemctl start ssh.socket'));
        final server = await addPasswordServer(s, 'homeops');
        final conn = s.connections.of(server);
        await s.monitor.refreshNow(server.id);
        expect(s.monitor.current(server.id).metrics, isNotNull);
        final docker = await s.docker.refresh(server, interactive: true);
        expect(docker.containers, isNotEmpty);

        // Stop sshd and drop the existing session processes.
        await labRoot("systemctl stop ssh.socket ssh.service; pkill -f 'sshd: homeops' ; true");
        await waitFor(() => !conn.isConnected, timeout: const Duration(seconds: 30), what: 'disconnect');

        await s.monitor.refreshNow(server.id);
        final st = s.monitor.current(server.id);
        expect(st.error, isNotNull);
        expect(st.fromCache, isTrue);
        expect(st.metrics, isNotNull, reason: 'last known values stay visible');
        expect(conn.info.value.status.isOnline, isFalse);
        expect(conn.info.value.failure!.retryable, isTrue);
        await expectLater(s.docker.refresh(server, interactive: true), throwsA(isA<ConnectionFailure>()));
        final cached = s.docker.current(server.id)!;
        expect(cached.containers, isNotEmpty);
        expect(cached.message, startsWith('offline'));

        await labRoot('systemctl start ssh.socket');
        await s.monitor.refreshNow(server.id);
        expect(s.monitor.current(server.id).error, isNull);
        expect(s.monitor.current(server.id).fromCache, isFalse);
        expect(conn.isConnected, isTrue);
        final actions = s.activity.list(serverId: server.id, category: ActivityCategory.connection).map((e) => e.action);
        expect(actions, containsAll(['Connected', 'Went offline', 'Back online']));
      }, timeout: const Timeout(Duration(minutes: 2)));
    });
  });
}
