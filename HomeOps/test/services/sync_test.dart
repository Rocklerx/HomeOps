import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/medication_repository.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/models/host_key.dart';
import 'package:homeops/models/metrics.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/sync/sync_crypto.dart';
import 'package:homeops/services/sync/sync_engine.dart';
import 'package:homeops/services/sync/sync_store.dart';
import 'package:pointycastle/export.dart' show Argon2BytesGenerator, Argon2Parameters;

Uint8List _fill(int n, int v) => Uint8List.fromList(List.filled(n, v));
String _hex(List<int> b) => b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

/// One device: its own database and secure storage.
class _Device {
  _Device(this.id, this.name) : s = AppServices.forTesting(secrets: MemorySecretStore());
  final String id;
  final String name;
  final AppServices s;
  MemorySecretStore get secrets => s.secrets as MemorySecretStore;

  Future<SyncReport> sync(SyncStore store, Uint8List key) =>
      s.syncEngine.run(store, key: key, deviceId: id, deviceName: name, platform: 'test');

  ServerConfig addServer(String name, {String host = '192.168.1.10', String user = 'admin'}) {
    final srv = s.newServer(name: name, host: host, username: user, authMethod: AuthMethod.password);
    s.saveServer(srv, isNew: true);
    return srv;
  }
}

void main() {
  group('sync encryption', () {
    test('Argon2id matches the RFC 9106 test vector', () {
      final params = Argon2Parameters(
        Argon2Parameters.ARGON2_id,
        _fill(16, 0x02),
        desiredKeyLength: 32,
        secret: _fill(8, 0x03),
        additional: _fill(12, 0x04),
        iterations: 3,
        memory: 32,
        lanes: 4,
        version: Argon2Parameters.ARGON2_VERSION_13,
      );
      final out = (Argon2BytesGenerator()..init(params)).process(_fill(32, 0x01));
      expect(_hex(out), '0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659');
    });

    test('seal and open; wrong key, changed bytes and foreign data are refused', () {
      final key = SyncCrypto.randomBytes(32);
      final plain = Uint8List.fromList(utf8.encode('server.x.password = hunter2'));
      final a = SyncCrypto.seal(key, plain);
      final b = SyncCrypto.seal(key, plain);
      expect(_hex(a), isNot(_hex(b)), reason: 'fresh nonce every time');
      expect(SyncCrypto.open(key, a), plain);
      expect(utf8.decode(a, allowMalformed: true).contains('hunter2'), isFalse);

      expect(() => SyncCrypto.open(SyncCrypto.randomBytes(32), a), throwsA(isA<SyncDecryptError>()));
      final tampered = Uint8List.fromList(a)..[a.length - 1] ^= 1;
      expect(() => SyncCrypto.open(key, tampered), throwsA(isA<SyncDecryptError>()));
      expect(() => SyncCrypto.open(key, Uint8List.fromList(utf8.encode('{"not":"ours"} padding padding padding padding'))),
          throwsA(isA<SyncDecryptError>()));
      expect(SyncCrypto.openJson(key, SyncCrypto.sealJson(key, {'a': 1})), {'a': 1});
    });

    test('passphrase: unlock, wrong passphrase, new passphrase keeps the data key', () async {
      final sw = Stopwatch()..start();
      final (meta, key) = await SyncMeta.create('correct horse battery staple');
      final created = sw.elapsedMilliseconds;
      // Round trip through JSON, as stored on Google Drive.
      final stored = SyncMeta.fromJson((jsonDecode(jsonEncode(meta.toJson())) as Map).cast<String, Object?>());
      expect(await stored.unlock('correct horse battery staple'), key);
      await expectLater(stored.unlock('wrong horse battery staple'), throwsA(isA<SyncDecryptError>()));
      final next = await SyncMeta.rewrap(key, 'a new passphrase for sync');
      expect(next.keyId, meta.keyId);
      expect(await next.unlock('a new passphrase for sync'), key);
      await expectLater(next.unlock('correct horse battery staple'), throwsA(isA<SyncDecryptError>()));
      expect(meta.toJson().toString().contains('correct horse'), isFalse);
      // Argon2id with 19 MiB: a few seconds at most on this PC.
      expect(created, lessThan(20000), reason: 'key derivation took $created ms');
    });
  });

  group('sync engine (two devices, one store)', () {
    late _Device a;
    late _Device b;
    late MemorySyncStore store;
    final key = SyncCrypto.randomBytes(32);

    setUp(() {
      a = _Device('aaaaaaaa-0000-4000-8000-000000000001', 'Tablet');
      b = _Device('bbbbbbbb-0000-4000-8000-000000000002', 'PC');
      store = MemorySyncStore();
    });
    tearDown(() {
      a.s.dispose();
      b.s.dispose();
    });

    test('servers, passwords, host keys, web addresses and the medicine log reach the other device', () async {
      final srv = a.addServer('homeserver');
      await a.s.credentials.setServerPassword(srv.id, 'lab-secret-pass');
      a.s.knownHosts.put(KnownHostKey(
        serverId: srv.id,
        keyType: 'ssh-ed25519',
        fingerprint: 'SHA256:abc',
        approvedAt: DateTime(2026, 11, 1),
        lastSeenAt: DateTime(2026, 11, 2),
        lastAddress: '192.168.1.10',
      ));
      a.s.webLinks.set(srv.id, 'jellyfin', 'http://192.168.1.10:8096');
      final med = a.s.medications.create(name: 'Medicine A', dose: '1 tablet', slots: [DoseSlot.morning, DoseSlot.night]);
      a.s.medications.logDose(med.id, DoseSlot.morning, day: '2026-11-27', at: DateTime(2026, 11, 27, 8, 5));

      final ra = await a.sync(store, key);
      expect(ra.uploaded, isTrue);
      final rb = await b.sync(store, key);
      expect(rb.received, greaterThanOrEqualTo(6));
      expect(rb.devices.single.name, 'Tablet');

      final got = b.s.servers.get(srv.id)!;
      expect(got.name, 'homeserver');
      expect(got.lastGoodAddress, isNull, reason: 'each device learns its own working address');
      expect(await b.secrets.read(SecretKeys.serverPassword(srv.id)), 'lab-secret-pass');
      expect(b.s.knownHosts.get(srv.id)!.fingerprint, 'SHA256:abc');
      expect(b.s.webLinks.forServer(srv.id), {'jellyfin': 'http://192.168.1.10:8096'});
      expect(b.s.medications.all().single.title, 'Medicine A · 1 tablet');
      expect(b.s.medications.entries(fromDay: '2026-11-27', toDay: '2026-11-27').single.takenAt, DateTime(2026, 11, 27, 8, 5));

      // Google only ever sees encrypted bytes.
      for (final f in store.files.values) {
        final text = latin1.decode(f.$2);
        expect(text.contains('lab-secret-pass'), isFalse);
        expect(text.contains('homeserver'), isFalse);
        expect(text.contains('Medicine A'), isFalse);
      }
      // Nothing new: no upload.
      expect((await a.sync(store, key)).uploaded, isFalse);
    });

    test('an edit on one device wins over the older copy; deletions travel', () async {
      final srv = a.addServer('nas');
      await a.s.credentials.setServerPassword(srv.id, 'p1');
      await a.sync(store, key);
      await b.sync(store, key);

      await Future<void>.delayed(const Duration(milliseconds: 5));
      b.s.saveServer(b.s.servers.get(srv.id)!.copyWith(name: 'nas (renamed)', port: 2222));
      await b.s.credentials.setServerPassword(srv.id, 'p2');
      await b.sync(store, key);
      await a.sync(store, key);
      expect(a.s.servers.get(srv.id)!.name, 'nas (renamed)');
      expect(a.s.servers.get(srv.id)!.port, 2222);
      expect(await a.secrets.read(SecretKeys.serverPassword(srv.id)), 'p2');

      await a.s.deleteServer(a.s.servers.get(srv.id)!);
      await a.sync(store, key);
      await b.sync(store, key);
      expect(b.s.servers.get(srv.id), isNull);
      expect(await b.secrets.read(SecretKeys.serverPassword(srv.id)), isNull);
      // And it stays deleted.
      await b.sync(store, key);
      await a.sync(store, key);
      expect(a.s.servers.get(srv.id), isNull);
      expect(b.s.servers.get(srv.id), isNull);
    });

    test('undoing a logged dose on one device removes it on the other', () async {
      final med = a.s.medications.create(name: 'M', slots: [DoseSlot.night]);
      a.s.medications.logDose(med.id, DoseSlot.night, day: '2026-11-28');
      await a.sync(store, key);
      await b.sync(store, key);
      expect(b.s.medications.day('2026-11-28'), hasLength(1));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      b.s.medications.unlogDose(med.id, DoseSlot.night, '2026-11-28');
      await b.sync(store, key);
      await a.sync(store, key);
      expect(a.s.medications.day('2026-11-28'), isEmpty);
    });

    test('a server set up on both devices before the first sync appears once, keeping history', () async {
      final sa = a.addServer('homeserver', host: '192.168.1.10', user: 'admin');
      await a.s.credentials.setServerPassword(sa.id, 'from-a');
      final sb = b.addServer('HomeServer', host: '192.168.1.10', user: 'admin');
      await b.s.credentials.setServerPassword(sb.id, 'from-b');
      b.s.metricsRepo.insert(MetricSample(serverId: sb.id, time: DateTime(2026, 11, 27, 12), cpu: 12));
      b.addServer('only-on-b', host: '10.0.0.5', user: 'pi');

      await a.sync(store, key);
      final r = await b.sync(store, key);
      expect(r.merged, 1);
      final names = b.s.servers.all().map((s) => s.name).toList()..sort();
      expect(names, ['homeserver', 'only-on-b']);
      expect(b.s.servers.get(sa.id), isNotNull, reason: 'B now uses A\'s id');
      expect(b.s.servers.get(sb.id), isNull);
      expect(b.s.metricsRepo.range(sa.id, DateTime(2026, 11, 27), DateTime(2026, 11, 28)), hasLength(1), reason: 'history moved');
      expect(await b.secrets.read(SecretKeys.serverPassword(sa.id)), 'from-a', reason: 'the copy already in the sync wins');

      await a.sync(store, key);
      final aNames = a.s.servers.all().map((s) => s.name).toList()..sort();
      expect(aNames, ['homeserver', 'only-on-b']);
    });

    test('data written with another key is reported, not applied', () async {
      a.addServer('x');
      await a.sync(store, SyncCrypto.randomBytes(32));
      final r = await b.sync(store, key);
      expect(r.warnings, isNotEmpty);
      expect(b.s.servers.all(), isEmpty);
    });

    test('secrets outside the allowed names are never applied', () async {
      final srv = a.addServer('x');
      await a.sync(store, key);
      // A forged record in another device's file trying to plant a sync key.
      final forged = {
        'format': 1,
        'device': {'name': 'evil', 'platform': 'x'},
        'generated': DateTime.now().toUtc().toIso8601String(),
        'records': [
          {'k': 'secret', 'i': 'sync.data_key', 'u': DateTime.now().millisecondsSinceEpoch + 100000, 'v': {'v': 'planted'}},
          {'k': 'server', 'i': srv.id, 'u': 1, 'v': {'name': 'old'}},
        ],
      };
      await store.upload(SyncEngine.deviceFileName('cccccccc-0000-4000-8000-000000000003'), SyncCrypto.sealJson(key, forged));
      final r = await b.sync(store, key);
      expect(await b.secrets.read('sync.data_key'), isNull);
      expect(b.s.servers.get(srv.id)!.name, 'x', reason: 'older forged copy loses');
      expect(r.warnings.where((w) => w.contains('password or key')), isNotEmpty);
    });
  });
}
