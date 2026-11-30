import 'dart:convert';

import '../models/activity.dart';
import '../models/discovery.dart';
import '../models/host_key.dart';
import '../models/metrics.dart';
import '../models/server.dart';
import 'database.dart';

Map<String, Object?> _row(Map<String, dynamic> r) => Map<String, Object?>.from(r);

class ServerRepository {
  ServerRepository(this._db);
  final AppDatabase _db;

  List<ServerConfig> all() => _db.db
      .select('SELECT * FROM servers ORDER BY sort_order, name COLLATE NOCASE')
      .map((r) => ServerConfig.fromRow(_row(r)))
      .toList();

  ServerConfig? get(String id) {
    final rows = _db.db.select('SELECT * FROM servers WHERE id = ?', [id]);
    return rows.isEmpty ? null : ServerConfig.fromRow(_row(rows.first));
  }

  void upsert(ServerConfig s) {
    final row = s.toRow();
    final cols = row.keys.toList();
    final placeholders = List.filled(cols.length, '?').join(', ');
    final updates = cols.where((c) => c != 'id').map((c) => '$c = excluded.$c').join(', ');
    _db.db.execute(
      'INSERT INTO servers (${cols.join(', ')}) VALUES ($placeholders) '
      'ON CONFLICT(id) DO UPDATE SET $updates',
      row.values.toList(),
    );
    _db.notifyChanged('servers');
  }

  void setLastGoodAddress(String id, String? address) {
    _db.db.execute('UPDATE servers SET last_good_address = ? WHERE id = ?', [address, id]);
    _db.notifyChanged('servers');
  }

  void delete(String id) {
    _db.db.execute('DELETE FROM servers WHERE id = ?', [id]);
    _db.notifyChanged('servers');
  }

  int nextSortOrder() {
    final r = _db.db.select('SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM servers');
    return r.first['n'] as int;
  }
}

/// Web addresses the user set for containers (they override the addresses
/// HomeOps works out from Docker). Keyed by container name, which survives
/// re-creating the container.
class WebLinkRepository {
  WebLinkRepository(this._db);
  final AppDatabase _db;

  Map<String, String> forServer(String serverId) => {
        for (final r in _db.db.select('SELECT container, url FROM web_links WHERE server_id = ?', [serverId]))
          r['container'] as String: r['url'] as String,
      };

  void set(String serverId, String container, String url) {
    _db.db.execute(
      'INSERT OR REPLACE INTO web_links (server_id, container, url, updated_at) VALUES (?, ?, ?, ?)',
      [serverId, container, url, DateTime.now().millisecondsSinceEpoch],
    );
    _db.notifyChanged('web_links');
  }

  void remove(String serverId, String container) {
    _db.db.execute('DELETE FROM web_links WHERE server_id = ? AND container = ?', [serverId, container]);
    _db.notifyChanged('web_links');
  }
}

class KeyRepository {
  KeyRepository(this._db);
  final AppDatabase _db;

  List<SshKeyInfo> all() => _db.db
      .select('SELECT * FROM ssh_keys ORDER BY label COLLATE NOCASE')
      .map((r) => SshKeyInfo.fromRow(_row(r)))
      .toList();

  SshKeyInfo? get(String id) {
    final rows = _db.db.select('SELECT * FROM ssh_keys WHERE id = ?', [id]);
    return rows.isEmpty ? null : SshKeyInfo.fromRow(_row(rows.first));
  }

  void insert(SshKeyInfo k) {
    final row = k.toRow();
    _db.db.execute(
      'INSERT INTO ssh_keys (${row.keys.join(', ')}) VALUES (${List.filled(row.length, '?').join(', ')})',
      row.values.toList(),
    );
    _db.notifyChanged('ssh_keys');
  }

  void delete(String id) {
    _db.db.execute('DELETE FROM ssh_keys WHERE id = ?', [id]);
    _db.notifyChanged('ssh_keys');
  }

  /// Servers that reference the key (to prevent deleting a key in use).
  int usageCount(String id) =>
      _db.db.select('SELECT COUNT(*) AS c FROM servers WHERE key_id = ?', [id]).first['c'] as int;
}

class KnownHostRepository {
  KnownHostRepository(this._db);
  final AppDatabase _db;

  KnownHostKey? get(String serverId) {
    final rows = _db.db.select('SELECT * FROM known_hosts WHERE server_id = ?', [serverId]);
    return rows.isEmpty ? null : KnownHostKey.fromRow(_row(rows.first));
  }

  List<KnownHostKey> all() =>
      _db.db.select('SELECT * FROM known_hosts').map((r) => KnownHostKey.fromRow(_row(r))).toList();

  /// Finds servers whose approved key has [fingerprint] (identity matching
  /// for discovery and changed IP addresses).
  List<String> serversWithFingerprint(String fingerprint) => _db.db
      .select('SELECT server_id FROM known_hosts WHERE fingerprint = ?', [fingerprint])
      .map((r) => r['server_id'] as String)
      .toList();

  void put(KnownHostKey k) {
    final row = k.toRow();
    _db.db.execute(
      'INSERT OR REPLACE INTO known_hosts (${row.keys.join(', ')}) '
      'VALUES (${List.filled(row.length, '?').join(', ')})',
      row.values.toList(),
    );
    _db.notifyChanged('known_hosts');
  }

  void touch(String serverId, String address) {
    _db.db.execute(
      'UPDATE known_hosts SET last_seen_at = ?, last_address = ? WHERE server_id = ?',
      [DateTime.now().millisecondsSinceEpoch, address, serverId],
    );
  }

  void delete(String serverId) {
    _db.db.execute('DELETE FROM known_hosts WHERE server_id = ?', [serverId]);
    _db.notifyChanged('known_hosts');
  }
}

class MetricsRepository {
  MetricsRepository(this._db);
  final AppDatabase _db;

  void insert(MetricSample s) {
    _db.db.execute(
      'INSERT OR REPLACE INTO metric_samples '
      '(server_id, ts, cpu, mem_used, mem_total, swap_used, load1, rx, tx, rd, wr, temp, disk_pct) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        s.serverId,
        s.time.millisecondsSinceEpoch,
        s.cpu,
        s.memUsed,
        s.memTotal,
        s.swapUsed,
        s.load1,
        s.rxBps,
        s.txBps,
        s.readBps,
        s.writeBps,
        s.cpuTemp,
        s.diskPercent,
      ],
    );
  }

  /// Returns history between [from] and [to], averaged into at most
  /// [maxPoints] buckets so charts stay fast for long ranges.
  List<MetricSample> range(String serverId, DateTime from, DateTime to, {int maxPoints = 400}) {
    final fromMs = from.millisecondsSinceEpoch;
    final toMs = to.millisecondsSinceEpoch;
    final span = (toMs - fromMs).clamp(1, 1 << 62);
    final bucket = (span / maxPoints).ceil().clamp(1, 1 << 62);
    final rows = _db.db.select(
      'SELECT (ts / ?) * ? AS b, AVG(cpu) AS cpu, AVG(mem_used) AS mem_used, MAX(mem_total) AS mem_total, '
      'AVG(swap_used) AS swap_used, AVG(load1) AS load1, AVG(rx) AS rx, AVG(tx) AS tx, AVG(rd) AS rd, '
      'AVG(wr) AS wr, AVG(temp) AS temp, MAX(disk_pct) AS disk_pct '
      'FROM metric_samples WHERE server_id = ? AND ts BETWEEN ? AND ? GROUP BY b ORDER BY b',
      [bucket, bucket, serverId, fromMs, toMs],
    );
    double? d(Object? v) => v is num ? v.toDouble() : null;
    int? i(Object? v) => v is num ? v.round() : null;
    return rows
        .map(
          (r) => MetricSample(
            serverId: serverId,
            time: DateTime.fromMillisecondsSinceEpoch(r['b'] as int),
            cpu: d(r['cpu']),
            memUsed: i(r['mem_used']),
            memTotal: i(r['mem_total']),
            swapUsed: i(r['swap_used']),
            load1: d(r['load1']),
            rxBps: d(r['rx']),
            txBps: d(r['tx']),
            readBps: d(r['rd']),
            writeBps: d(r['wr']),
            cpuTemp: d(r['temp']),
            diskPercent: d(r['disk_pct']),
          ),
        )
        .toList();
  }

  int count(String serverId) =>
      _db.db.select('SELECT COUNT(*) AS c FROM metric_samples WHERE server_id = ?', [serverId]).first['c'] as int;

  /// Deletes samples older than [cutoff]. Returns number of deleted rows.
  int purgeOlderThan(DateTime cutoff) {
    _db.db.execute('DELETE FROM metric_samples WHERE ts < ?', [cutoff.millisecondsSinceEpoch]);
    return _db.db.updatedRows;
  }
}

/// Last known state per server and kind (metrics, static info, docker,
/// systemd) so that offline servers still show cached information.
class SnapshotRepository {
  SnapshotRepository(this._db);
  final AppDatabase _db;

  void put(String serverId, String kind, Object json) {
    _db.db.execute(
      'INSERT OR REPLACE INTO snapshots (server_id, kind, ts, json) VALUES (?, ?, ?, ?)',
      [serverId, kind, DateTime.now().millisecondsSinceEpoch, jsonEncode(json)],
    );
  }

  ({DateTime time, Object? json})? get(String serverId, String kind) {
    final rows = _db.db.select('SELECT ts, json FROM snapshots WHERE server_id = ? AND kind = ?', [serverId, kind]);
    if (rows.isEmpty) return null;
    try {
      return (
        time: DateTime.fromMillisecondsSinceEpoch(rows.first['ts'] as int),
        json: jsonDecode(rows.first['json'] as String),
      );
    } catch (_) {
      return null;
    }
  }
}

class InventoryItem {
  const InventoryItem({
    required this.key,
    required this.name,
    required this.firstSeen,
    required this.lastSeen,
    this.removedAt,
    this.lastState,
  });

  final String key;
  final String name;
  final DateTime firstSeen;
  final DateTime lastSeen;
  final DateTime? removedAt;
  final String? lastState;

  bool get removed => removedAt != null;
}

class InventoryChanges {
  const InventoryChanges(this.added, this.removed);
  final List<String> added;
  final List<String> removed;

  bool get isEmpty => added.isEmpty && removed.isEmpty;
}

/// Tracks discovered Docker containers and systemd services over time so that
/// removed items stay visible in history instead of silently disappearing.
class InventoryRepository {
  InventoryRepository(this._db);
  final AppDatabase _db;

  /// Reconciles the current listing [current] (key -> (name, state)) with the
  /// stored inventory and returns what was added and removed.
  InventoryChanges reconcile(
    String serverId,
    String kind,
    Map<String, ({String name, String state})> current,
  ) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing = {
      for (final r in _db.db.select(
        'SELECT item_key, removed_at FROM inventory WHERE server_id = ? AND kind = ?',
        [serverId, kind],
      ))
        r['item_key'] as String: r['removed_at'] as int?,
    };
    final firstListing = existing.isEmpty;
    final added = <String>[];
    final removed = <String>[];
    _db.transaction(() {
      for (final e in current.entries) {
        if (!existing.containsKey(e.key)) {
          _db.db.execute(
            'INSERT INTO inventory (server_id, kind, item_key, name, first_seen, last_seen, last_state) '
            'VALUES (?, ?, ?, ?, ?, ?, ?)',
            [serverId, kind, e.key, e.value.name, now, now, e.value.state],
          );
          if (!firstListing) added.add(e.value.name);
        } else {
          if (existing[e.key] != null) added.add(e.value.name);
          _db.db.execute(
            'UPDATE inventory SET name = ?, last_seen = ?, removed_at = NULL, last_state = ? '
            'WHERE server_id = ? AND kind = ? AND item_key = ?',
            [e.value.name, now, e.value.state, serverId, kind, e.key],
          );
        }
      }
      for (final e in existing.entries) {
        if (e.value == null && !current.containsKey(e.key)) {
          _db.db.execute(
            'UPDATE inventory SET removed_at = ? WHERE server_id = ? AND kind = ? AND item_key = ?',
            [now, serverId, kind, e.key],
          );
          final name = _db.db.select(
            'SELECT name FROM inventory WHERE server_id = ? AND kind = ? AND item_key = ?',
            [serverId, kind, e.key],
          );
          removed.add(name.isEmpty ? e.key : name.first['name'] as String);
        }
      }
    });
    if (added.isNotEmpty || removed.isNotEmpty) _db.notifyChanged('inventory');
    return InventoryChanges(added, removed);
  }

  List<InventoryItem> removedItems(String serverId, String kind) => _db.db
      .select(
        'SELECT * FROM inventory WHERE server_id = ? AND kind = ? AND removed_at IS NOT NULL '
        'ORDER BY removed_at DESC',
        [serverId, kind],
      )
      .map(
        (r) => InventoryItem(
          key: r['item_key'] as String,
          name: r['name'] as String,
          firstSeen: DateTime.fromMillisecondsSinceEpoch(r['first_seen'] as int),
          lastSeen: DateTime.fromMillisecondsSinceEpoch(r['last_seen'] as int),
          removedAt: DateTime.fromMillisecondsSinceEpoch(r['removed_at'] as int),
          lastState: r['last_state'] as String?,
        ),
      )
      .toList();

  Map<String, DateTime> firstSeen(String serverId, String kind) => {
        for (final r in _db.db.select(
          'SELECT item_key, first_seen FROM inventory WHERE server_id = ? AND kind = ?',
          [serverId, kind],
        ))
          r['item_key'] as String: DateTime.fromMillisecondsSinceEpoch(r['first_seen'] as int),
      };

  void forget(String serverId, String kind, String key) {
    _db.db.execute(
      'DELETE FROM inventory WHERE server_id = ? AND kind = ? AND item_key = ?',
      [serverId, kind, key],
    );
    _db.notifyChanged('inventory');
  }
}

class ActivityRepository {
  ActivityRepository(this._db);
  final AppDatabase _db;

  int add(ActivityEntry e) {
    final row = e.toRow();
    _db.db.execute(
      'INSERT INTO activity (${row.keys.join(', ')}) VALUES (${List.filled(row.length, '?').join(', ')})',
      row.values.toList(),
    );
    _db.notifyChanged('activity');
    return _db.db.lastInsertRowId;
  }

  List<ActivityEntry> list({String? serverId, ActivityCategory? category, int limit = 200, String? search}) {
    final where = <String>[];
    final args = <Object?>[];
    if (serverId != null) {
      where.add('server_id = ?');
      args.add(serverId);
    }
    if (category != null) {
      where.add('category = ?');
      args.add(category.name);
    }
    if (search != null && search.trim().isNotEmpty) {
      where.add('(action LIKE ? OR target LIKE ? OR message LIKE ? OR server_name LIKE ?)');
      final q = '%${search.trim()}%';
      args.addAll([q, q, q, q]);
    }
    args.add(limit);
    final sql = 'SELECT * FROM activity ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} '
        'ORDER BY ts DESC, id DESC LIMIT ?';
    return _db.db.select(sql, args).map((r) => ActivityEntry.fromRow(_row(r))).toList();
  }

  int purge({required DateTime olderThan, int keepAtMost = 20000}) {
    _db.db.execute('DELETE FROM activity WHERE ts < ?', [olderThan.millisecondsSinceEpoch]);
    var n = _db.db.updatedRows;
    _db.db.execute(
      'DELETE FROM activity WHERE id NOT IN (SELECT id FROM activity ORDER BY ts DESC, id DESC LIMIT ?)',
      [keepAtMost],
    );
    n += _db.db.updatedRows;
    if (n > 0) _db.notifyChanged('activity');
    return n;
  }

  void clear() {
    _db.db.execute('DELETE FROM activity');
    _db.notifyChanged('activity');
  }
}

class DiscoveryRepository {
  DiscoveryRepository(this._db);
  final AppDatabase _db;

  List<DiscoveredHost> all() => _db.db
      .select('SELECT * FROM discovered_hosts ORDER BY name COLLATE NOCASE')
      .map((r) => _fromRow(_row(r)))
      .toList();

  DiscoveredHost? get(String key) {
    final rows = _db.db.select('SELECT * FROM discovered_hosts WHERE key = ?', [key]);
    return rows.isEmpty ? null : _fromRow(_row(rows.first));
  }

  void upsert(DiscoveredHost h) {
    _db.db.execute(
      'INSERT INTO discovered_hosts (key, name, addresses, port, sources, ssh_banner, os, tailscale_node_id, '
      'tailscale_name, host_key_type, host_key_fp, status, first_seen, last_seen) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET name = excluded.name, addresses = excluded.addresses, port = excluded.port, '
      'sources = excluded.sources, ssh_banner = COALESCE(excluded.ssh_banner, ssh_banner), os = COALESCE(excluded.os, os), '
      'tailscale_node_id = COALESCE(excluded.tailscale_node_id, tailscale_node_id), '
      'tailscale_name = COALESCE(excluded.tailscale_name, tailscale_name), '
      'host_key_type = COALESCE(excluded.host_key_type, host_key_type), '
      'host_key_fp = COALESCE(excluded.host_key_fp, host_key_fp), last_seen = excluded.last_seen',
      [
        h.key,
        h.name,
        jsonEncode(h.addresses),
        h.port,
        jsonEncode(h.sources.map((e) => e.name).toList()),
        h.sshBanner,
        h.os,
        h.tailscaleNodeId,
        h.tailscaleName,
        h.hostKeyType,
        h.hostKeyFingerprint,
        h.status.name,
        h.firstSeen.millisecondsSinceEpoch,
        (h.lastSeen ?? DateTime.now()).millisecondsSinceEpoch,
      ],
    );
    _db.notifyChanged('discovered_hosts');
  }

  void setStatus(String key, DiscoveryStatus status) {
    _db.db.execute('UPDATE discovered_hosts SET status = ? WHERE key = ?', [status.name, key]);
    _db.notifyChanged('discovered_hosts');
  }

  void delete(String key) {
    _db.db.execute('DELETE FROM discovered_hosts WHERE key = ?', [key]);
    _db.notifyChanged('discovered_hosts');
  }

  DiscoveredHost _fromRow(Map<String, Object?> r) {
    List<String> list(Object? v) {
      try {
        return (jsonDecode(v as String) as List).map((e) => e.toString()).toList();
      } catch (_) {
        return const [];
      }
    }

    return DiscoveredHost(
      key: r['key']! as String,
      name: r['name']! as String,
      addresses: list(r['addresses']),
      port: r['port'] as int? ?? 22,
      sources: list(r['sources'])
          .map((s) => DiscoverySource.values.where((e) => e.name == s))
          .expand((e) => e)
          .toSet(),
      sshBanner: r['ssh_banner'] as String?,
      os: r['os'] as String?,
      tailscaleNodeId: r['tailscale_node_id'] as String?,
      tailscaleName: r['tailscale_name'] as String?,
      hostKeyType: r['host_key_type'] as String?,
      hostKeyFingerprint: r['host_key_fp'] as String?,
      status: DiscoveryStatus.values.firstWhere((e) => e.name == r['status'], orElse: () => DiscoveryStatus.pending),
      firstSeen: DateTime.fromMillisecondsSinceEpoch(r['first_seen']! as int),
      lastSeen: r['last_seen'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['last_seen']! as int),
    );
  }
}

class SettingsRepository {
  SettingsRepository(this._db);
  final AppDatabase _db;

  Map<String, String> all() => {
        for (final r in _db.db.select('SELECT key, value FROM settings')) r['key'] as String: r['value'] as String,
      };

  void set(String key, String value) {
    _db.db.execute('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)', [key, value]);
    _db.notifyChanged('settings');
  }

  void remove(String key) {
    _db.db.execute('DELETE FROM settings WHERE key = ?', [key]);
    _db.notifyChanged('settings');
  }
}
