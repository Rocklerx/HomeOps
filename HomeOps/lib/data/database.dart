import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqlite3/common.dart';

import '../core/app_log.dart';
import 'db_open_io.dart' if (dart.library.js_interop) 'db_open_web.dart' as opener;

/// Loads SQLite where it has to be loaded first (the browser).
Future<void> prepareDatabase() => opener.prepareSqlite();

/// Local SQLite database. Each HomeOps installation owns its own database;
/// nothing is shared with other devices or hosted on the servers.
///
/// No credentials are stored here: passwords, private keys, passphrases and
/// API tokens live exclusively in OS secure storage (see `SecretStore`).
class AppDatabase {
  AppDatabase._(this.db) {
    _configure();
    _migrate();
  }

  /// Opens (and migrates) the database file at [path].
  factory AppDatabase.open(String path) => AppDatabase._(opener.openSqliteFile(path));

  /// Volatile database for tests (and the browser, see db_open_web.dart).
  factory AppDatabase.inMemory() => AppDatabase._(opener.openSqliteMemory());

  final CommonDatabase db;

  /// v2 (1.1): Wake-on-LAN columns on servers, container web link overrides.
  /// v3 (1.2): medication list and intake log, sync bookkeeping.
  /// v4 (1.3): disk meters, weather places, messages and reminder rules,
  /// backup jobs, smart-home devices, groups and scenes, shared settings.
  static const int schemaVersion = 4;

  final _changes = StreamController<String>.broadcast(sync: false);

  /// Emits a table name whenever a repository modified that table.
  Stream<String> get changes => _changes.stream;

  void notifyChanged(String table) {
    if (!_changes.isClosed) _changes.add(table);
  }

  void _configure() {
    db.execute('PRAGMA foreign_keys = ON');
    // The Android background check and a notification button may open the
    // database while the app has it open too: wait instead of failing.
    db.execute('PRAGMA busy_timeout = 3000');
    try {
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = NORMAL');
    } catch (e) {
      // In-memory databases do not support WAL; that is fine.
      log.d('db', 'WAL not enabled: $e');
    }
  }

  void _migrate() {
    final current = db.userVersion;
    if (current > schemaVersion) {
      throw StateError(
        'Database schema v$current is newer than this app (v$schemaVersion). '
        'Please update HomeOps.',
      );
    }
    if (current < 1) {
      transaction(() {
        for (final stmt in _schemaV1) {
          db.execute(stmt);
        }
        db.userVersion = 1;
      });
      log.i('db', 'Created schema v1');
    }
    if (db.userVersion < 2) {
      transaction(() {
        for (final stmt in _schemaV2) {
          db.execute(stmt);
        }
        db.userVersion = 2;
      });
      log.i('db', 'Migrated to schema v2');
    }
    if (db.userVersion < 3) {
      transaction(() {
        for (final stmt in _schemaV3) {
          db.execute(stmt);
        }
        db.userVersion = 3;
      });
      log.i('db', 'Migrated to schema v3');
    }
    if (db.userVersion < 4) {
      transaction(() {
        for (final stmt in _schemaV4) {
          db.execute(stmt);
        }
        db.userVersion = 4;
      });
      log.i('db', 'Migrated to schema v4');
    }
  }

  /// Changes from v3 to v4 (1.3): one new column, new tables.
  static const List<String> _schemaV4 = [
    // JSON list of {"mount": "/mnt/hdd", "label": "External HDD"};
    // NULL = automatic (USB drives get a meter when first seen).
    'ALTER TABLE servers ADD COLUMN disk_meters TEXT',
    // Places for the weather page, typed in by the user (synced).
    '''
    CREATE TABLE weather_places (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      region TEXT NOT NULL DEFAULT '',
      latitude REAL NOT NULL,
      longitude REAL NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      rain_alerts INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )''',
    // Last forecast per place, shown at once on start (this device only).
    '''
    CREATE TABLE weather_cache (
      place_id TEXT PRIMARY KEY,
      fetched_at INTEGER NOT NULL,
      data TEXT NOT NULL
    )''',
    // Rules of the personal companion (synced). times = JSON ["07:30"],
    // days = JSON [1..7] (Monday = 1), params = rule-specific JSON.
    '''
    CREATE TABLE reminder_rules (
      id TEXT PRIMARY KEY,
      kind TEXT NOT NULL,
      title TEXT NOT NULL,
      body TEXT NOT NULL DEFAULT '',
      enabled INTEGER NOT NULL DEFAULT 1,
      important INTEGER NOT NULL DEFAULT 0,
      times TEXT NOT NULL DEFAULT '[]',
      days TEXT NOT NULL DEFAULT '[1,2,3,4,5,6,7]',
      params TEXT NOT NULL DEFAULT '{}',
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )''',
    // Messages shown to the user and what happened to them (synced, kept
    // 90 days). The id is the message's key ("<rule>:<subject>:<day>"), so
    // the same message is never created twice, also not on two devices.
    '''
    CREATE TABLE messages (
      id TEXT PRIMARY KEY,
      rule_id TEXT,
      kind TEXT NOT NULL,
      title TEXT NOT NULL,
      body TEXT NOT NULL DEFAULT '',
      important INTEGER NOT NULL DEFAULT 0,
      due_at INTEGER NOT NULL,
      state TEXT NOT NULL,
      state_at INTEGER,
      snooze_until INTEGER,
      action TEXT,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )''',
    'CREATE INDEX messages_due ON messages(due_at)',
    // Backup jobs the user chose to watch (synced).
    '''
    CREATE TABLE backup_jobs (
      id TEXT PRIMARY KEY,
      server_id TEXT NOT NULL REFERENCES servers(id) ON DELETE CASCADE,
      name TEXT NOT NULL,
      unit TEXT,
      timer TEXT,
      marker TEXT,
      grace_minutes INTEGER NOT NULL DEFAULT 120,
      enabled INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )''',
    // How Home Assistant entities are shown (synced). The devices
    // themselves and their state live in Home Assistant.
    // kind = socket / light / echo / appletv / other; extra = JSON, e.g.
    // {"ping": "binary_sensor.echo_kitchen"} for an Echo's network check.
    '''
    CREATE TABLE home_devices (
      entity_id TEXT PRIMARY KEY,
      name TEXT NOT NULL DEFAULT '',
      kind TEXT NOT NULL DEFAULT '',
      hidden INTEGER NOT NULL DEFAULT 0,
      essential INTEGER NOT NULL DEFAULT 0,
      confirm_off INTEGER NOT NULL DEFAULT 0,
      extra TEXT NOT NULL DEFAULT '{}',
      sort_order INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL
    )''',
    '''
    CREATE TABLE home_groups (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      entities TEXT NOT NULL DEFAULT '[]',
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )''',
    // Scenes run by HomeOps: steps = JSON list (see scene_engine.dart).
    '''
    CREATE TABLE scenes (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      icon TEXT NOT NULL DEFAULT '',
      steps TEXT NOT NULL DEFAULT '[]',
      confirm INTEGER NOT NULL DEFAULT 0,
      enabled INTEGER NOT NULL DEFAULT 1,
      schedule TEXT,
      sort_order INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )''',
    // Result of the last backup check per job (this device only; the
    // companion's backup rule reads it).
    '''
    CREATE TABLE backup_state (
      job_id TEXT PRIMARY KEY REFERENCES backup_jobs(id) ON DELETE CASCADE,
      checked_at INTEGER NOT NULL,
      health TEXT NOT NULL,
      last_success INTEGER,
      since INTEGER,
      detail TEXT NOT NULL DEFAULT ''
    )''',
    // Last Google Calendar events and Tasks read (this device only).
    '''
    CREATE TABLE google_cache (
      key TEXT PRIMARY KEY,
      fetched_at INTEGER NOT NULL,
      data TEXT NOT NULL
    )''',
    // Settings that are the same on all devices (synced): quiet hours,
    // Home Assistant addresses, weather units. Device-only settings stay
    // in the settings table.
    '''
    CREATE TABLE shared_settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    )''',
  ];

  /// Changes from v2 to v3: new tables only.
  static const List<String> _schemaV3 = [
    // Medicines the user logs. [slots] is a JSON list of 'morning'/'night'.
    '''
    CREATE TABLE medications (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      dose TEXT NOT NULL DEFAULT '',
      slots TEXT NOT NULL DEFAULT '[]',
      sort_order INTEGER NOT NULL DEFAULT 0,
      active INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )''',
    // One row per dose taken. The id is "<medication>:<day>:<slot>" so the
    // same dose logged on two devices is the same record when syncing.
    '''
    CREATE TABLE medication_log (
      id TEXT PRIMARY KEY,
      medication_id TEXT NOT NULL,
      day TEXT NOT NULL,
      slot TEXT NOT NULL,
      taken_at INTEGER NOT NULL
    )''',
    'CREATE INDEX medication_log_day ON medication_log(day)',
    // What this device last sent to / received from the sync, per record:
    // a hash of the record's content and the time it last changed.
    '''
    CREATE TABLE sync_records (
      kind TEXT NOT NULL,
      id TEXT NOT NULL,
      hash TEXT NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted INTEGER NOT NULL DEFAULT 0,
      PRIMARY KEY (kind, id)
    ) WITHOUT ROWID''',
  ];

  @visibleForTesting
  static List<String> get schemaV1ForTesting => _schemaV1;

  /// Changes from v1 to v2. Existing rows keep their data; new columns get
  /// defaults.
  static const List<String> _schemaV2 = [
    'ALTER TABLE servers ADD COLUMN wol_mac TEXT',
    'ALTER TABLE servers ADD COLUMN wol_broadcast TEXT',
    'ALTER TABLE servers ADD COLUMN wol_port INTEGER NOT NULL DEFAULT 9',
    'ALTER TABLE servers ADD COLUMN wol_iface TEXT',
    'ALTER TABLE servers ADD COLUMN wol_lan_id TEXT',
    "ALTER TABLE servers ADD COLUMN wol_relays TEXT NOT NULL DEFAULT '[]'",
    "ALTER TABLE servers ADD COLUMN wol_tools TEXT NOT NULL DEFAULT '[]'",
    'ALTER TABLE servers ADD COLUMN wol_armed TEXT',
    'ALTER TABLE servers ADD COLUMN wol_wireless INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE servers ADD COLUMN wol_manual INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE servers ADD COLUMN wol_checked_at INTEGER',
    '''
    CREATE TABLE web_links (
      server_id TEXT NOT NULL REFERENCES servers(id) ON DELETE CASCADE,
      container TEXT NOT NULL,
      url TEXT NOT NULL,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (server_id, container)
    )''',
  ];

  /// Runs [action] in a transaction, rolling back on error.
  T transaction<T>(T Function() action) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      db.execute('COMMIT');
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  void close() {
    _changes.close();
    db.close();
  }

  static const List<String> _schemaV1 = [
    '''
    CREATE TABLE servers (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      host TEXT NOT NULL,
      port INTEGER NOT NULL DEFAULT 22,
      username TEXT NOT NULL,
      auth_method TEXT NOT NULL,
      key_id TEXT,
      sudo_mode TEXT NOT NULL DEFAULT 'none',
      alt_addresses TEXT NOT NULL DEFAULT '[]',
      last_good_address TEXT,
      tailscale_node_id TEXT,
      tailscale_name TEXT,
      notes TEXT NOT NULL DEFAULT '',
      tags TEXT NOT NULL DEFAULT '[]',
      sort_order INTEGER NOT NULL DEFAULT 0,
      monitoring_enabled INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )''',
    '''
    CREATE TABLE ssh_keys (
      id TEXT PRIMARY KEY,
      label TEXT NOT NULL,
      key_type TEXT NOT NULL,
      public_key TEXT NOT NULL,
      fingerprint TEXT NOT NULL,
      has_passphrase INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    )''',
    '''
    CREATE TABLE known_hosts (
      server_id TEXT PRIMARY KEY REFERENCES servers(id) ON DELETE CASCADE,
      key_type TEXT NOT NULL,
      fingerprint TEXT NOT NULL,
      approved_at INTEGER NOT NULL,
      last_seen_at INTEGER NOT NULL,
      last_address TEXT
    )''',
    '''
    CREATE TABLE metric_samples (
      server_id TEXT NOT NULL REFERENCES servers(id) ON DELETE CASCADE,
      ts INTEGER NOT NULL,
      cpu REAL,
      mem_used INTEGER,
      mem_total INTEGER,
      swap_used INTEGER,
      load1 REAL,
      rx REAL,
      tx REAL,
      rd REAL,
      wr REAL,
      temp REAL,
      disk_pct REAL,
      PRIMARY KEY (server_id, ts)
    ) WITHOUT ROWID''',
    '''
    CREATE TABLE snapshots (
      server_id TEXT NOT NULL REFERENCES servers(id) ON DELETE CASCADE,
      kind TEXT NOT NULL,
      ts INTEGER NOT NULL,
      json TEXT NOT NULL,
      PRIMARY KEY (server_id, kind)
    )''',
    '''
    CREATE TABLE inventory (
      server_id TEXT NOT NULL REFERENCES servers(id) ON DELETE CASCADE,
      kind TEXT NOT NULL,
      item_key TEXT NOT NULL,
      name TEXT NOT NULL,
      first_seen INTEGER NOT NULL,
      last_seen INTEGER NOT NULL,
      removed_at INTEGER,
      last_state TEXT,
      PRIMARY KEY (server_id, kind, item_key)
    )''',
    '''
    CREATE TABLE activity (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      ts INTEGER NOT NULL,
      server_id TEXT,
      server_name TEXT,
      category TEXT NOT NULL,
      action TEXT NOT NULL,
      target TEXT,
      outcome TEXT NOT NULL,
      message TEXT
    )''',
    'CREATE INDEX activity_ts ON activity(ts)',
    '''
    CREATE TABLE discovered_hosts (
      key TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      addresses TEXT NOT NULL,
      port INTEGER NOT NULL,
      sources TEXT NOT NULL,
      ssh_banner TEXT,
      os TEXT,
      tailscale_node_id TEXT,
      tailscale_name TEXT,
      host_key_type TEXT,
      host_key_fp TEXT,
      status TEXT NOT NULL,
      first_seen INTEGER NOT NULL,
      last_seen INTEGER
    )''',
    '''
    CREATE TABLE settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    )''',
  ];
}
