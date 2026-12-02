import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../core/app_info.dart';
import '../../core/app_log.dart';
import '../../data/database.dart';
import '../../data/secret_store.dart';
import '../../models/server.dart';
import 'sync_crypto.dart';
import 'sync_store.dart';

/// One synced item: a server, a secret, a host key, a medicine, ...
class SyncRecord {
  const SyncRecord({required this.kind, required this.id, required this.updatedAt, this.deleted = false, this.data});

  final String kind;
  final String id;

  /// Milliseconds since epoch of the last change (0 = "older than anything").
  final int updatedAt;
  final bool deleted;
  final Map<String, Object?>? data;

  String get key => '$kind/$id';

  Map<String, Object?> toJson() => {'k': kind, 'i': id, 'u': updatedAt, if (deleted) 'd': true, if (!deleted) 'v': data};

  static SyncRecord? tryParse(Object? j) {
    if (j is! Map) return null;
    final k = j['k'], i = j['i'], u = j['u'];
    if (k is! String || i is! String || u is! int) return null;
    final deleted = j['d'] == true;
    final v = j['v'];
    if (!deleted && v is! Map) return null;
    return SyncRecord(kind: k, id: i, updatedAt: u, deleted: deleted, data: deleted ? null : (v as Map).cast<String, Object?>());
  }
}

class SyncDevice {
  const SyncDevice({required this.id, required this.name, required this.platform, this.appVersion, this.generated});
  final String id;
  final String name;
  final String platform;
  final String? appVersion;
  final DateTime? generated;
}

class SyncReport {
  SyncReport({required this.received, required this.sent, required this.uploaded, required this.devices, required this.warnings, required this.merged});

  /// Changes from other devices applied here.
  final int received;

  /// Records in this device's upload.
  final int sent;
  final bool uploaded;
  final List<SyncDevice> devices;
  final List<String> warnings;

  /// Servers added on several devices that were recognised as the same.
  final int merged;
}

/// Hooks so the app can react to changes that arrive from other devices.
class SyncCallbacks {
  const SyncCallbacks({this.serverChanged, this.serverRemoved, this.serverRekeyed, this.tablesChanged});
  final void Function(ServerConfig server)? serverChanged;
  final Future<void> Function(String serverId)? serverRemoved;
  final void Function(String oldId, String newId)? serverRekeyed;
  final void Function(Set<String> tables)? tablesChanged;
}

/// Merges this device's data with the other devices' sync files.
///
/// Each device writes only its own file (`homeops-dev-<id>.bin`) with the
/// full state it knows, so devices never overwrite each other. For every
/// record the newest change wins; deletions travel as "tombstones" and are
/// forgotten after 180 days. What this device last sent is remembered in
/// the `sync_records` table, which is how local edits and deletions are
/// recognised without hooks in every screen.
class SyncEngine {
  SyncEngine({required AppDatabase db, required SecretStore secrets, this.callbacks = const SyncCallbacks(), int Function()? clock})
      : _db = db,
        _secrets = secrets,
        _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    _kinds = [
      _SshKeyKind(this),
      _ServerKind(this),
      _SecretKind(this),
      _HostKeyKind(this),
      _WebLinkKind(this),
      _MedicationKind(this),
      _DoseKind(this),
      // 1.3
      _TableKind(this, name: 'wplace', label: 'weather place', table: 'weather_places', columns: const {
        'name': _Col.text, 'region': _Col.text, 'latitude': _Col.real, 'longitude': _Col.real,
        'sort_order': _Col.integer, 'rain_alerts': _Col.integer, 'created_at': _Col.integer,
      }, mustHave: const {'name', 'latitude', 'longitude'}),
      _TableKind(this, name: 'rule', label: 'reminder rule', table: 'reminder_rules', columns: const {
        'kind': _Col.text, 'title': _Col.text, 'body': _Col.text, 'enabled': _Col.integer, 'important': _Col.integer,
        'times': _Col.text, 'days': _Col.text, 'params': _Col.text, 'sort_order': _Col.integer, 'created_at': _Col.integer,
      }, mustHave: const {'kind', 'title'}),
      _TableKind(this, name: 'msg', label: 'message', table: 'messages', columns: const {
        'rule_id': _Col.textOrNull, 'kind': _Col.text, 'title': _Col.text, 'body': _Col.text, 'important': _Col.integer,
        'due_at': _Col.integer, 'state': _Col.text, 'state_at': _Col.integerOrNull, 'snooze_until': _Col.integerOrNull,
        'action': _Col.textOrNull, 'created_at': _Col.integer,
      }, mustHave: const {'kind', 'title', 'due_at', 'state'}),
      _TableKind(this, name: 'backup', label: 'backup job', table: 'backup_jobs', columns: const {
        'server_id': _Col.text, 'name': _Col.text, 'unit': _Col.textOrNull, 'timer': _Col.textOrNull,
        'marker': _Col.textOrNull, 'grace_minutes': _Col.integer, 'enabled': _Col.integer, 'created_at': _Col.integer,
      }, mustHave: const {'server_id', 'name'}, needsServer: true),
      _TableKind(this, name: 'hdev', label: 'smart-home device', table: 'home_devices', idColumn: 'entity_id', columns: const {
        'name': _Col.text, 'kind': _Col.text, 'hidden': _Col.integer, 'essential': _Col.integer, 'confirm_off': _Col.integer,
        'extra': _Col.text, 'sort_order': _Col.integer,
      }),
      _TableKind(this, name: 'hgroup', label: 'device group', table: 'home_groups', columns: const {
        'name': _Col.text, 'entities': _Col.text, 'sort_order': _Col.integer, 'created_at': _Col.integer,
      }, mustHave: const {'name'}),
      _TableKind(this, name: 'scene', label: 'scene', table: 'scenes', columns: const {
        'name': _Col.text, 'icon': _Col.text, 'steps': _Col.text, 'confirm': _Col.integer, 'enabled': _Col.integer,
        'schedule': _Col.textOrNull, 'sort_order': _Col.integer, 'created_at': _Col.integer,
      }, mustHave: const {'name'}),
      _TableKind(this, name: 'shared', label: 'shared setting', table: 'shared_settings', idColumn: 'key', columns: const {
        'value': _Col.text,
      }, mustHave: const {'value'}),
    ];
  }

  final AppDatabase _db;
  final SecretStore _secrets;
  final SyncCallbacks callbacks;
  final int Function() _clock;
  late final List<_Kind> _kinds;
  final Set<String> _touched = {};

  static const tombstoneLifetime = Duration(days: 180);
  static final _deviceFile = RegExp(r'^homeops-dev-([A-Za-z0-9-]{8,64})\.bin$');

  static String deviceFileName(String deviceId) => 'homeops-dev-$deviceId.bin';

  /// Runs one sync. [key] is the data key from [SyncMeta].
  Future<SyncReport> run(
    SyncStore store, {
    required Uint8List key,
    required String deviceId,
    required String deviceName,
    required String platform,
  }) async {
    final now = _clock();
    final files = await store.list();
    final warnings = <String>[];
    final devices = <SyncDevice>[];
    String? ownFileId;

    // 1. What the other devices have.
    final remote = <String, (SyncRecord, String)>{};
    for (final f in files) {
      final m = _deviceFile.firstMatch(f.name);
      if (m == null) continue;
      final dev = m.group(1)!;
      if (dev == deviceId) {
        ownFileId = f.id;
        continue;
      }
      try {
        final j = SyncCrypto.openJson(key, await store.download(f.id));
        if (j is! Map) throw const SyncDecryptError('unexpected content');
        final d = j['device'];
        if (d is Map) {
          devices.add(SyncDevice(
            id: dev,
            name: '${d['name'] ?? 'Device'}',
            platform: '${d['platform'] ?? ''}',
            appVersion: d['app'] as String?,
            generated: DateTime.tryParse('${j['generated']}'),
          ));
        }
        for (final raw in (j['records'] as List? ?? const [])) {
          final r = SyncRecord.tryParse(raw);
          if (r == null || !_kinds.any((k) => k.name == r.kind)) continue;
          final cur = remote[r.key];
          if (cur == null || _newer(r, dev, cur.$1, cur.$2)) remote[r.key] = (r, dev);
        }
      } on SyncDecryptError catch (e) {
        warnings.add('The data of another device could not be read (${e.message}).');
      }
    }

    // 2. What this device has.
    final known = _loadKnown();
    final firstSync = known.isEmpty;
    var merged = 0;
    if (firstSync) merged = await _adoptMatchingServers(remote);
    final local = <String, SyncRecord>{};
    for (final kind in _kinds) {
      final items = await kind.collect();
      for (final e in items.entries) {
        final k = '${kind.name}/${e.key}';
        final h = _hash(e.value);
        final prev = known[k];
        final int ts;
        if (prev != null && !prev.deleted && prev.hash == h) {
          ts = prev.updatedAt;
        } else if (prev == null && firstSync && remote.containsKey(k)) {
          // First sync of this device: the copy already in the sync wins.
          ts = 0;
        } else {
          ts = now;
        }
        local[k] = SyncRecord(kind: kind.name, id: e.key, updatedAt: ts, data: e.value);
      }
    }
    for (final e in known.entries) {
      if (local.containsKey(e.key)) continue;
      final slash = e.key.indexOf('/');
      local[e.key] = SyncRecord(
        kind: e.key.substring(0, slash),
        id: e.key.substring(slash + 1),
        updatedAt: e.value.deleted ? e.value.updatedAt : now,
        deleted: true,
      );
    }

    // 3. Newest wins.
    final result = <String, SyncRecord>{};
    final apply = <SyncRecord>[];
    for (final k in {...local.keys, ...remote.keys}) {
      final l = local[k];
      final r = remote[k];
      if (r != null && (l == null || _newer(r.$1, r.$2, l, deviceId))) {
        result[k] = r.$1;
        final same = l != null &&
            l.deleted == r.$1.deleted &&
            (r.$1.deleted || _hash(l.data!) == _hash(r.$1.data!));
        if (!same && !(l == null && r.$1.deleted)) apply.add(r.$1);
      } else {
        result[k] = l!;
      }
    }

    // 4. Apply what came from the other devices. A change that cannot be
    // applied is not recorded as synced, so it is tried again next time
    // (and never turns into a deletion).
    _touched.clear();
    var received = 0;
    final failed = <String>{};
    for (final kind in _kinds) {
      for (final r in apply.where((r) => r.kind == kind.name && !r.deleted)) {
        try {
          await kind.apply(r.id, r.data!);
          received++;
        } catch (e) {
          failed.add(r.key);
          warnings.add('Could not apply a synced ${kind.label}: $e');
          log.w('sync', 'apply ${r.key} failed', e);
        }
      }
    }
    for (final kind in _kinds.reversed) {
      for (final r in apply.where((r) => r.kind == kind.name && r.deleted)) {
        try {
          await kind.remove(r.id);
          received++;
        } catch (e) {
          failed.add(r.key);
          warnings.add('Could not remove a synced ${kind.label}: $e');
        }
      }
    }
    for (final k in failed) {
      final l = local[k];
      if (l != null) {
        result[k] = l;
      } else {
        result.remove(k);
      }
    }
    if (_touched.isNotEmpty) {
      for (final t in _touched) {
        _db.notifyChanged(t);
      }
      callbacks.tablesChanged?.call(Set.of(_touched));
    }

    // 5. Remember the merged state; forget old tombstones.
    final cutoff = now - tombstoneLifetime.inMilliseconds;
    result.removeWhere((_, r) => r.deleted && r.updatedAt < cutoff);
    // Re-read applied records so the stored hash matches what this device
    // will collect next time (local columns may differ from the remote copy).
    final after = <String, String>{};
    for (final kind in _kinds) {
      if (!apply.any((r) => r.kind == kind.name)) continue;
      final items = await kind.collect();
      for (final e in items.entries) {
        after['${kind.name}/${e.key}'] = _hash(e.value);
      }
    }
    _db.transaction(() {
      _db.db.execute('DELETE FROM sync_records');
      final stmt = _db.db.prepare('INSERT INTO sync_records (kind, id, hash, updated_at, deleted) VALUES (?, ?, ?, ?, ?)');
      try {
        for (final r in result.values) {
          final h = r.deleted ? '' : (after[r.key] ?? _hash(r.data!));
          stmt.execute([r.kind, r.id, h, r.updatedAt, r.deleted ? 1 : 0]);
        }
      } finally {
        stmt.close();
      }
    });

    // 6. Upload this device's file when anything changed.
    final records = result.values.toList()..sort((a, b) => a.key.compareTo(b.key));
    final digest = sha256.convert(utf8.encode(jsonEncode([for (final r in records) r.toJson()]))).toString();
    final lastDigest = _setting('sync.lastUploadDigest');
    var uploaded = false;
    if (ownFileId == null || digest != lastDigest) {
      final payload = {
        'format': 1,
        'device': {'name': deviceName, 'platform': platform, 'app': AppInfo.fullVersion},
        'generated': DateTime.fromMillisecondsSinceEpoch(now).toUtc().toIso8601String(),
        'records': [for (final r in records) r.toJson()],
      };
      await store.upload(deviceFileName(deviceId), SyncCrypto.sealJson(key, payload), existingId: ownFileId);
      _setSetting('sync.lastUploadDigest', digest);
      uploaded = true;
    }
    log.i('sync', 'Sync done: received $received, sent ${records.length} records, uploaded $uploaded');
    return SyncReport(
      received: received,
      sent: records.length,
      uploaded: uploaded,
      devices: devices,
      warnings: warnings,
      merged: merged,
    );
  }

  /// Forgets what was synced (after "delete synced data" or a new account):
  /// the next sync starts like the first one.
  void resetState() {
    _db.db.execute('DELETE FROM sync_records');
    _db.db.execute("DELETE FROM settings WHERE key = 'sync.lastUploadDigest'");
  }

  static bool _newer(SyncRecord a, String aDev, SyncRecord b, String bDev) {
    if (a.updatedAt != b.updatedAt) return a.updatedAt > b.updatedAt;
    if (a.deleted != b.deleted) return a.deleted;
    return aDev.compareTo(bDev) > 0;
  }

  static String _hash(Map<String, Object?> data) =>
      sha256.convert(utf8.encode(jsonEncode(SplayTreeMap<String, Object?>.from(data)))).toString();

  Map<String, ({String hash, int updatedAt, bool deleted})> _loadKnown() => {
        for (final r in _db.db.select('SELECT kind, id, hash, updated_at, deleted FROM sync_records'))
          '${r['kind']}/${r['id']}': (hash: r['hash'] as String, updatedAt: r['updated_at'] as int, deleted: (r['deleted'] as int) == 1),
      };

  String? _setting(String key) {
    final rows = _db.db.select('SELECT value FROM settings WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  void _setSetting(String key, String value) =>
      _db.db.execute('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)', [key, value]);

  /// First sync: a server that was added on this device and on another one
  /// gets the other device's id, so it appears once (history kept).
  Future<int> _adoptMatchingServers(Map<String, (SyncRecord, String)> remote) async {
    final remoteServers = [
      for (final v in remote.values)
        if (v.$1.kind == 'server' && !v.$1.deleted) v.$1,
    ];
    if (remoteServers.isEmpty) return 0;
    var n = 0;
    final taken = <String>{};
    final rows = _db.db.select('SELECT id, name, host, port, username FROM servers');
    for (final l in rows) {
      final lid = l['id'] as String;
      if (remote.containsKey('server/$lid')) continue;
      String norm(Object? v) => '${v ?? ''}'.trim().toLowerCase();
      SyncRecord? match;
      for (final r in remoteServers) {
        if (taken.contains(r.id)) continue;
        final d = r.data!;
        final sameUser = norm(d['username']) == norm(l['username']);
        final sameName = norm(d['name']) == norm(l['name']);
        final sameAddr = norm(d['host']) == norm(l['host']) && '${d['port']}' == '${l['port']}';
        if (sameUser && (sameName || sameAddr)) {
          match = r;
          break;
        }
      }
      if (match == null || _db.db.select('SELECT 1 FROM servers WHERE id = ?', [match.id]).isNotEmpty) continue;
      taken.add(match.id);
      _rekeyServer(lid, match.id);
      for (final s in [SecretKeys.serverPassword, SecretKeys.serverSudoPassword]) {
        final v = await _secrets.read(s(lid));
        if (v != null) {
          await _secrets.write(s(match.id), v);
          await _secrets.delete(s(lid));
        }
      }
      callbacks.serverRekeyed?.call(lid, match.id);
      n++;
    }
    if (n > 0) _db.notifyChanged('servers');
    return n;
  }

  void _rekeyServer(String oldId, String newId) {
    _db.transaction(() {
      _db.db.execute('PRAGMA defer_foreign_keys = ON');
      _db.db.execute('UPDATE servers SET id = ? WHERE id = ?', [newId, oldId]);
      for (final t in ['known_hosts', 'metric_samples', 'snapshots', 'inventory', 'web_links', 'activity', 'backup_jobs']) {
        _db.db.execute('UPDATE $t SET server_id = ? WHERE server_id = ?', [newId, oldId]);
      }
      _db.db.execute("UPDATE servers SET wol_relays = REPLACE(wol_relays, ?, ?)", ['"$oldId"', '"$newId"']);
    });
    log.i('sync', 'Server $oldId is the same as $newId on another device');
  }
}

// ---------------------------------------------------------------------------
// Record kinds
// ---------------------------------------------------------------------------

abstract class _Kind {
  _Kind(this.e);
  final SyncEngine e;
  String get name;
  String get label;
  AppDatabase get db => e._db;

  Future<Map<String, Map<String, Object?>>> collect();
  Future<void> apply(String id, Map<String, Object?> data);
  Future<void> remove(String id);

  static Map<String, Object?> without(Map<String, Object?> row, Set<String> drop) =>
      {for (final x in row.entries) if (!drop.contains(x.key)) x.key: x.value};

  /// Keeps only primitive JSON values (defensive against odd remote input).
  static Map<String, Object?> clean(Map<String, Object?> data) =>
      {for (final x in data.entries) if (x.value == null || x.value is String || x.value is num || x.value is bool) x.key: x.value};

  bool exists(String table, String col, String id) => db.db.select('SELECT 1 FROM $table WHERE $col = ?', [id]).isNotEmpty;
}

class _ServerKind extends _Kind {
  _ServerKind(super.e);
  @override
  String get name => 'server';
  @override
  String get label => 'server';

  /// Columns that describe this device's view, not the server.
  static const _local = {'id', 'last_good_address', 'wol_checked_at', 'updated_at'};

  @override
  Future<Map<String, Map<String, Object?>>> collect() async => {
        for (final r in db.db.select('SELECT * FROM servers')) r['id'] as String: _Kind.without(Map<String, Object?>.from(r), _local),
      };

  @override
  Future<void> apply(String id, Map<String, Object?> data) async {
    final existing = db.db.select('SELECT last_good_address, wol_checked_at FROM servers WHERE id = ?', [id]);
    final row = <String, Object?>{
      ..._Kind.clean(data),
      'id': id,
      'last_good_address': existing.isEmpty ? null : existing.first['last_good_address'],
      'wol_checked_at': existing.isEmpty ? null : existing.first['wol_checked_at'],
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    };
    row['created_at'] ??= DateTime.now().millisecondsSinceEpoch;
    final server = ServerConfig.fromRow(row);
    if (server.name.trim().isEmpty || server.host.trim().isEmpty || server.username.trim().isEmpty) {
      throw const FormatException('incomplete server');
    }
    final out = server.toRow();
    final cols = out.keys.toList();
    db.db.execute(
      'INSERT INTO servers (${cols.join(', ')}) VALUES (${List.filled(cols.length, '?').join(', ')}) '
      'ON CONFLICT(id) DO UPDATE SET ${cols.where((c) => c != 'id').map((c) => '$c = excluded.$c').join(', ')}',
      out.values.toList(),
    );
    e._touched.add('servers');
    e.callbacks.serverChanged?.call(server);
  }

  @override
  Future<void> remove(String id) async {
    if (!exists('servers', 'id', id)) return;
    final cb = e.callbacks.serverRemoved;
    if (cb != null) {
      await cb(id);
    } else {
      db.db.execute('DELETE FROM servers WHERE id = ?', [id]);
    }
    e._touched.add('servers');
  }
}

class _SecretKind extends _Kind {
  _SecretKind(super.e);
  @override
  String get name => 'secret';
  @override
  String get label => 'password or key';

  /// Only these secrets travel; never the sync key or the Google sign-in
  /// token. The Home Assistant token (ha.token) travels so every device
  /// can show the Home page after setting it up once; so does the music
  /// server's password (1.6.0, music.password).
  static final _allowed = RegExp(r'^(server\.[A-Za-z0-9-]{1,64}\.(password|sudo)|sshkey\.[A-Za-z0-9-]{1,64}\.(pem|passphrase)|ha\.token|music\.password)$');

  @override
  Future<Map<String, Map<String, Object?>>> collect() async {
    final keys = <String>[
      SecretKeys.homeAssistantToken,
      SecretKeys.musicPassword,
      for (final r in db.db.select('SELECT id FROM servers')) ...[
        SecretKeys.serverPassword(r['id'] as String),
        SecretKeys.serverSudoPassword(r['id'] as String),
      ],
      for (final r in db.db.select('SELECT id FROM ssh_keys')) ...[
        SecretKeys.privateKey(r['id'] as String),
        SecretKeys.keyPassphrase(r['id'] as String),
      ],
    ];
    final out = <String, Map<String, Object?>>{};
    for (final k in keys) {
      if (!_allowed.hasMatch(k)) continue;
      final v = await e._secrets.read(k);
      if (v != null && v.isNotEmpty) out[k] = {'v': v};
    }
    return out;
  }

  @override
  Future<void> apply(String id, Map<String, Object?> data) async {
    final v = data['v'];
    if (!_allowed.hasMatch(id) || v is! String || v.isEmpty) throw const FormatException('rejected secret');
    await e._secrets.write(id, v);
    // 1.6.0: lets the music player (and others) read the new one.
    e._touched.add('secrets');
  }

  @override
  Future<void> remove(String id) async {
    if (!_allowed.hasMatch(id)) return;
    await e._secrets.delete(id);
    e._touched.add('secrets');
  }
}

class _SshKeyKind extends _Kind {
  _SshKeyKind(super.e);
  @override
  String get name => 'sshkey';
  @override
  String get label => 'SSH key';

  @override
  Future<Map<String, Map<String, Object?>>> collect() async => {
        for (final r in db.db.select('SELECT * FROM ssh_keys')) r['id'] as String: _Kind.without(Map<String, Object?>.from(r), const {'id'}),
      };

  @override
  Future<void> apply(String id, Map<String, Object?> data) async {
    final d = _Kind.clean(data);
    for (final c in ['label', 'key_type', 'public_key', 'fingerprint']) {
      if (d[c] is! String) throw const FormatException('incomplete key');
    }
    db.db.execute(
      'INSERT OR REPLACE INTO ssh_keys (id, label, key_type, public_key, fingerprint, has_passphrase, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [id, d['label'], d['key_type'], d['public_key'], d['fingerprint'], d['has_passphrase'] ?? 0, d['created_at'] ?? DateTime.now().millisecondsSinceEpoch],
    );
    e._touched.add('ssh_keys');
  }

  @override
  Future<void> remove(String id) async {
    db.db.execute('DELETE FROM ssh_keys WHERE id = ?', [id]);
    e._touched.add('ssh_keys');
  }
}

class _HostKeyKind extends _Kind {
  _HostKeyKind(super.e);
  @override
  String get name => 'hostkey';
  @override
  String get label => 'host key';

  @override
  Future<Map<String, Map<String, Object?>>> collect() async => {
        for (final r in db.db.select('SELECT server_id, key_type, fingerprint, approved_at FROM known_hosts'))
          r['server_id'] as String: _Kind.without(Map<String, Object?>.from(r), const {'server_id'}),
      };

  @override
  Future<void> apply(String id, Map<String, Object?> data) async {
    if (!exists('servers', 'id', id)) return;
    final d = _Kind.clean(data);
    if (d['key_type'] is! String || d['fingerprint'] is! String) throw const FormatException('incomplete host key');
    final prev = db.db.select('SELECT last_seen_at, last_address FROM known_hosts WHERE server_id = ?', [id]);
    final approved = d['approved_at'] is int ? d['approved_at'] as int : DateTime.now().millisecondsSinceEpoch;
    db.db.execute(
      'INSERT OR REPLACE INTO known_hosts (server_id, key_type, fingerprint, approved_at, last_seen_at, last_address) VALUES (?, ?, ?, ?, ?, ?)',
      [id, d['key_type'], d['fingerprint'], approved, prev.isEmpty ? approved : prev.first['last_seen_at'], prev.isEmpty ? null : prev.first['last_address']],
    );
    e._touched.add('known_hosts');
  }

  @override
  Future<void> remove(String id) async {
    db.db.execute('DELETE FROM known_hosts WHERE server_id = ?', [id]);
    e._touched.add('known_hosts');
  }
}

class _WebLinkKind extends _Kind {
  _WebLinkKind(super.e);
  @override
  String get name => 'weblink';
  @override
  String get label => 'web address';

  @override
  Future<Map<String, Map<String, Object?>>> collect() async => {
        for (final r in db.db.select('SELECT server_id, container, url FROM web_links'))
          '${r['server_id']}|${r['container']}': {'url': r['url']},
      };

  (String, String)? _split(String id) {
    final i = id.indexOf('|');
    return i <= 0 ? null : (id.substring(0, i), id.substring(i + 1));
  }

  @override
  Future<void> apply(String id, Map<String, Object?> data) async {
    final p = _split(id);
    final url = data['url'];
    if (p == null || url is! String || !exists('servers', 'id', p.$1)) return;
    db.db.execute(
      'INSERT OR REPLACE INTO web_links (server_id, container, url, updated_at) VALUES (?, ?, ?, ?)',
      [p.$1, p.$2, url, DateTime.now().millisecondsSinceEpoch],
    );
    e._touched.add('web_links');
  }

  @override
  Future<void> remove(String id) async {
    final p = _split(id);
    if (p == null) return;
    db.db.execute('DELETE FROM web_links WHERE server_id = ? AND container = ?', [p.$1, p.$2]);
    e._touched.add('web_links');
  }
}

/// Column types of a [_TableKind]: values from other devices are checked
/// before they are written.
enum _Col {
  text,
  textOrNull,
  integer,
  integerOrNull,
  real;

  bool accepts(Object? v) => switch (this) {
        _Col.text => v is String,
        _Col.textOrNull => v == null || v is String,
        _Col.integer => v is int,
        _Col.integerOrNull => v == null || v is int,
        _Col.real => v is num,
      };
}

/// A plain table synced column by column (1.3 tables). Unknown columns from
/// newer devices are ignored, missing ones keep the database default, values
/// of the wrong type are refused.
class _TableKind extends _Kind {
  _TableKind(
    super.e, {
    required this.name,
    required this.label,
    required this.table,
    required this.columns,
    this.idColumn = 'id',
    this.mustHave = const {},
    this.needsServer = false,
  });

  @override
  final String name;
  @override
  final String label;
  final String table;
  final String idColumn;
  final Map<String, _Col> columns;
  final Set<String> mustHave;

  /// Rows that belong to a server (`server_id`) wait until it exists.
  final bool needsServer;

  @override
  Future<Map<String, Map<String, Object?>>> collect() async => {
        for (final r in db.db.select('SELECT $idColumn, ${columns.keys.join(', ')} FROM $table'))
          r[idColumn] as String: {for (final c in columns.keys) c: r[c]},
      };

  @override
  Future<void> apply(String id, Map<String, Object?> data) async {
    final d = <String, Object?>{};
    for (final c in columns.entries) {
      if (!data.containsKey(c.key)) continue;
      final v = data[c.key];
      if (!c.value.accepts(v)) throw FormatException('bad ${c.key} in $label');
      d[c.key] = c.value == _Col.real ? (v! as num).toDouble() : v;
    }
    for (final r in mustHave) {
      if (d[r] == null) throw FormatException('incomplete $label');
    }
    if (needsServer && !exists('servers', 'id', d['server_id']! as String)) {
      throw FormatException('$label for an unknown server');
    }
    if (columns.containsKey('created_at')) d['created_at'] ??= DateTime.now().millisecondsSinceEpoch;
    final cols = [idColumn, ...d.keys, 'updated_at'];
    final values = [id, ...d.values, DateTime.now().millisecondsSinceEpoch];
    db.db.execute(
      'INSERT INTO $table (${cols.join(', ')}) VALUES (${List.filled(cols.length, '?').join(', ')}) '
      'ON CONFLICT($idColumn) DO UPDATE SET ${cols.skip(1).map((c) => '$c = excluded.$c').join(', ')}',
      values,
    );
    e._touched.add(table);
  }

  @override
  Future<void> remove(String id) async {
    db.db.execute('DELETE FROM $table WHERE $idColumn = ?', [id]);
    e._touched.add(table);
  }
}

class _MedicationKind extends _Kind {
  _MedicationKind(super.e);
  @override
  String get name => 'med';
  @override
  String get label => 'medicine';

  @override
  Future<Map<String, Map<String, Object?>>> collect() async => {
        for (final r in db.db.select('SELECT * FROM medications')) r['id'] as String: _Kind.without(Map<String, Object?>.from(r), const {'id', 'updated_at'}),
      };

  @override
  Future<void> apply(String id, Map<String, Object?> data) async {
    final d = _Kind.clean(data);
    if (d['name'] is! String) throw const FormatException('incomplete medicine');
    db.db.execute(
      'INSERT OR REPLACE INTO medications (id, name, dose, slots, sort_order, active, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        id,
        d['name'],
        d['dose'] ?? '',
        d['slots'] ?? '[]',
        d['sort_order'] ?? 0,
        d['active'] ?? 1,
        d['created_at'] ?? DateTime.now().millisecondsSinceEpoch,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    e._touched.add('medications');
  }

  @override
  Future<void> remove(String id) async {
    db.db.execute('DELETE FROM medications WHERE id = ?', [id]);
    e._touched.add('medications');
  }
}

class _DoseKind extends _Kind {
  _DoseKind(super.e);
  @override
  String get name => 'medlog';
  @override
  String get label => 'medicine log entry';

  @override
  Future<Map<String, Map<String, Object?>>> collect() async => {
        for (final r in db.db.select('SELECT * FROM medication_log')) r['id'] as String: _Kind.without(Map<String, Object?>.from(r), const {'id'}),
      };

  @override
  Future<void> apply(String id, Map<String, Object?> data) async {
    final d = _Kind.clean(data);
    if (d['medication_id'] is! String || d['day'] is! String || d['slot'] is! String || d['taken_at'] is! int) {
      throw const FormatException('incomplete log entry');
    }
    db.db.execute(
      'INSERT OR REPLACE INTO medication_log (id, medication_id, day, slot, taken_at) VALUES (?, ?, ?, ?, ?)',
      [id, d['medication_id'], d['day'], d['slot'], d['taken_at']],
    );
    e._touched.add('medication_log');
  }

  @override
  Future<void> remove(String id) async {
    db.db.execute('DELETE FROM medication_log WHERE id = ?', [id]);
    e._touched.add('medication_log');
  }
}
