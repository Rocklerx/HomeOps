import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/app_settings.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/models/activity.dart';
import 'package:homeops/models/discovery.dart';
import 'package:homeops/models/host_key.dart';
import 'package:homeops/models/metrics.dart';
import 'package:homeops/models/server.dart';

ServerConfig server(String id, {String name = 'homeserver'}) {
  final now = DateTime(2026, 11, 27);
  return ServerConfig(
    id: id,
    name: name,
    host: '$name.tail1234.ts.net',
    username: 'admin',
    alternateAddresses: const ['192.168.1.10'],
    tags: const ['main'],
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.inMemory());
  tearDown(() => db.close());

  test('schema is created and versioned', () {
    expect(db.db.userVersion, AppDatabase.schemaVersion);
    final tables = db.db.select("SELECT name FROM sqlite_master WHERE type='table'").map((r) => r['name']).toSet();
    expect(tables, containsAll(['servers', 'known_hosts', 'metric_samples', 'activity', 'inventory', 'snapshots', 'settings', 'ssh_keys', 'discovered_hosts']));
  });

  test('servers round-trip and contain no credential columns', () {
    final repo = ServerRepository(db);
    final s = server('s1');
    repo.upsert(s);
    final back = repo.get('s1')!;
    expect(back.name, 'homeserver');
    expect(back.alternateAddresses, ['192.168.1.10']);
    expect(back.tags, ['main']);
    final cols = db.db.select('PRAGMA table_info(servers)').map((r) => (r['name'] as String).toLowerCase()).toList();
    expect(cols.any((c) => c.contains('password') || c.contains('secret') || c.contains('private')), isFalse);
    repo.upsert(back.copyWith(name: 'renamed'));
    expect(repo.all().single.name, 'renamed');
  });

  test('candidate addresses are ordered and de-duplicated', () {
    final s = server('s1').copyWith(lastGoodAddress: '192.168.1.10', alternateAddresses: ['192.168.1.10', '100.64.0.1']);
    expect(s.candidateAddresses, ['192.168.1.10', 'homeserver.tail1234.ts.net', '100.64.0.1']);
  });

  test('deleting a server cascades host keys, metrics, snapshots and inventory but keeps activity', () {
    final servers = ServerRepository(db)..upsert(server('s1'));
    KnownHostRepository(db).put(KnownHostKey(
      serverId: 's1',
      keyType: 'ssh-ed25519',
      fingerprint: 'SHA256:abc',
      approvedAt: DateTime.now(),
      lastSeenAt: DateTime.now(),
    ));
    MetricsRepository(db).insert(MetricSample(serverId: 's1', time: DateTime.now(), cpu: 10));
    SnapshotRepository(db).put('s1', 'metrics', {'a': 1});
    InventoryRepository(db).reconcile('s1', 'docker', {'web': (name: 'web', state: 'running')});
    ActivityRepository(db).add(ActivityEntry(time: DateTime.now(), serverId: 's1', serverName: 'homeserver', category: ActivityCategory.server, action: 'x', outcome: ActivityOutcome.info));

    servers.delete('s1');
    for (final t in ['known_hosts', 'metric_samples', 'snapshots', 'inventory']) {
      expect(db.db.select('SELECT COUNT(*) c FROM $t').first['c'], 0, reason: t);
    }
    expect(db.db.select('SELECT COUNT(*) c FROM activity').first['c'], 1);
  });

  test('metric history is downsampled and purged', () {
    ServerRepository(db).upsert(server('s1'));
    final m = MetricsRepository(db);
    final start = DateTime(2026, 11, 27, 10);
    for (var i = 0; i < 600; i++) {
      m.insert(MetricSample(serverId: 's1', time: start.add(Duration(seconds: i * 10)), cpu: (i % 100).toDouble(), memUsed: 100, memTotal: 200));
    }
    expect(m.count('s1'), 600);
    final r = m.range('s1', start, start.add(const Duration(hours: 2)), maxPoints: 50);
    expect(r.length, lessThanOrEqualTo(51));
    expect(r.first.memPercent, 50);
    final purged = m.purgeOlderThan(start.add(const Duration(minutes: 50)));
    expect(purged, 300);
    expect(m.count('s1'), 300);
  });

  test('inventory reconcile reports new and removed items and keeps history', () {
    ServerRepository(db).upsert(server('s1'));
    final inv = InventoryRepository(db);
    var c = inv.reconcile('s1', 'docker', {'a': (name: 'a', state: 'running'), 'b': (name: 'b', state: 'running')});
    expect(c.isEmpty, isTrue, reason: 'first listing is a baseline, not news');
    c = inv.reconcile('s1', 'docker', {'a': (name: 'a', state: 'running'), 'c': (name: 'c', state: 'created')});
    expect(c.added, ['c']);
    expect(c.removed, ['b']);
    final removed = inv.removedItems('s1', 'docker');
    expect(removed.single.name, 'b');
    expect(removed.single.lastState, 'running');
    c = inv.reconcile('s1', 'docker', {'a': (name: 'a', state: 'running'), 'b': (name: 'b', state: 'running'), 'c': (name: 'c', state: 'x')});
    expect(c.added, ['b'], reason: 'reappearing items are reported');
    expect(inv.removedItems('s1', 'docker'), isEmpty);
  });

  test('activity list filters and purge', () {
    final a = ActivityRepository(db);
    final old = DateTime.now().subtract(const Duration(days: 100));
    a.add(ActivityEntry(time: old, category: ActivityCategory.docker, action: 'old', outcome: ActivityOutcome.success));
    a.add(ActivityEntry(time: DateTime.now(), category: ActivityCategory.security, action: 'Host key approved', outcome: ActivityOutcome.success, message: 'SHA256:x'));
    expect(a.list(category: ActivityCategory.security).single.action, 'Host key approved');
    expect(a.list(search: 'approved').length, 1);
    expect(a.purge(olderThan: DateTime.now().subtract(const Duration(days: 90))), 1);
    expect(a.list().length, 1);
  });

  test('discovery upsert keeps status and merges fields', () {
    final d = DiscoveryRepository(db);
    final h = DiscoveredHost(key: 'ts:n1', name: 'c1', addresses: const ['100.64.0.12'], sources: const {DiscoverySource.tailscaleLocal}, firstSeen: DateTime.now());
    d.upsert(h);
    d.setStatus('ts:n1', DiscoveryStatus.ignored);
    d.upsert(h.copyWith(sshBanner: 'SSH-2.0-OpenSSH_9.6'));
    final back = d.get('ts:n1')!;
    expect(back.status, DiscoveryStatus.ignored);
    expect(back.sshBanner, 'SSH-2.0-OpenSSH_9.6');
    expect(back.sources, {DiscoverySource.tailscaleLocal});
  });

  test('settings persist with defaults and clamping', () {
    final repo = SettingsRepository(db);
    expect(AppSettings.load(repo).refreshIntervalSec, const AppSettings().refreshIntervalSec);
    const AppSettings().copyWith(refreshIntervalSec: 42, themeMode: AppThemeMode.light, lanScanPorts: [22, 2222]).save(repo);
    final s = AppSettings.load(repo);
    expect(s.refreshIntervalSec, 42);
    expect(s.themeMode, AppThemeMode.light);
    expect(s.lanScanPorts, [22, 2222]);
    repo.set('refreshIntervalSec', '999999');
    expect(AppSettings.load(repo).refreshIntervalSec, 3600);
    repo.set('liveIntervalSec', 'garbage');
    expect(AppSettings.load(repo).liveIntervalSec, const AppSettings().liveIntervalSec);
  });

  test('snapshots store JSON per kind', () {
    ServerRepository(db).upsert(server('s1'));
    final snaps = SnapshotRepository(db);
    final metrics = ServerMetrics(timestamp: DateTime(2026, 11, 27), cpuPercent: 12.5, memTotal: 100, memAvailable: 60);
    snaps.put('s1', 'metrics', metrics.toJson());
    final back = ServerMetrics.fromJson((snaps.get('s1', 'metrics')!.json! as Map).cast<String, Object?>());
    expect(back.cpuPercent, 12.5);
    expect(back.memPercent, 40);
    expect(snaps.get('s1', 'docker'), isNull);
  });

  test('change notifications are emitted per table', () async {
    final events = <String>[];
    final sub = db.changes.listen(events.add);
    ServerRepository(db).upsert(server('s1'));
    ActivityRepository(db).add(ActivityEntry(time: DateTime.now(), category: ActivityCategory.app, action: 'x', outcome: ActivityOutcome.info));
    await Future<void>.delayed(Duration.zero);
    expect(events, containsAll(['servers', 'activity']));
    await sub.cancel();
  });
}
