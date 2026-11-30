import 'package:uuid/uuid.dart';

import '../services/backup/backup_checks.dart';
import '../services/companion/companion_engine.dart';
import 'database.dart';

/// Watched backup jobs (synced) and the last check of each (this device).
class BackupRepository {
  BackupRepository(this._db);
  final AppDatabase _db;
  static const _uuid = Uuid();

  List<BackupJob> jobs({String? serverId}) => [
        for (final r in serverId == null
            ? _db.db.select('SELECT * FROM backup_jobs ORDER BY name')
            : _db.db.select('SELECT * FROM backup_jobs WHERE server_id = ? ORDER BY name', [serverId]))
          BackupJob.fromRow(r),
      ];

  BackupJob? job(String id) {
    final r = _db.db.select('SELECT * FROM backup_jobs WHERE id = ?', [id]);
    return r.isEmpty ? null : BackupJob.fromRow(r.first);
  }

  /// Starts watching [c] on [serverId].
  BackupJob watch(String serverId, BackupCandidate c, {DateTime? now}) {
    final t = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final id = _uuid.v4();
    _db.db.execute(
      'INSERT INTO backup_jobs (id, server_id, name, unit, timer, marker, grace_minutes, enabled, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, 120, 1, ?, ?)',
      [id, serverId, c.name, c.unit, c.timer, c.marker, t, t],
    );
    _db.notifyChanged('backup_jobs');
    return job(id)!;
  }

  void rename(String id, String name, {int? graceMinutes}) {
    _db.db.execute(
      'UPDATE backup_jobs SET name = ?, grace_minutes = COALESCE(?, grace_minutes), updated_at = ? WHERE id = ?',
      [name, graceMinutes, DateTime.now().millisecondsSinceEpoch, id],
    );
    _db.notifyChanged('backup_jobs');
  }

  void unwatch(String id) {
    _db.db.execute('DELETE FROM backup_jobs WHERE id = ?', [id]);
    _db.notifyChanged('backup_jobs');
    _db.notifyChanged('backup_state');
  }

  void saveCheck(BackupCheck c) {
    _db.db.execute(
      'INSERT OR REPLACE INTO backup_state (job_id, checked_at, health, last_success, since, detail) VALUES (?, ?, ?, ?, ?, ?)',
      [c.jobId, c.checkedAt.millisecondsSinceEpoch, c.health.name, c.lastSuccess?.millisecondsSinceEpoch, c.since?.millisecondsSinceEpoch, c.detail],
    );
    _db.notifyChanged('backup_state');
  }

  BackupCheck? lastCheck(String jobId) {
    final r = _db.db.select('SELECT * FROM backup_state WHERE job_id = ?', [jobId]);
    return r.isEmpty ? null : _check(r.first);
  }

  static BackupCheck _check(Map<String, Object?> r) {
    DateTime? t(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
    return BackupCheck(
      jobId: r['job_id']! as String,
      checkedAt: t(r['checked_at'])!,
      health: BackupHealth.values.where((h) => h.name == r['health']).firstOrNull ?? BackupHealth.unknown,
      lastSuccess: t(r['last_success']),
      since: t(r['since']),
      detail: (r['detail'] as String?) ?? '',
    );
  }

  /// Every watched job with its last result (unknown when not checked yet),
  /// for the companion's backup rule.
  List<BackupStatus> statuses() {
    final rows = _db.db.select('''
      SELECT j.id, j.name, j.enabled, j.server_id, s.name AS server_name, b.health, b.last_success, b.since, b.detail
      FROM backup_jobs j JOIN servers s ON s.id = j.server_id
      LEFT JOIN backup_state b ON b.job_id = j.id
      ORDER BY j.name''');
    DateTime? t(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
    return [
      for (final r in rows)
        if (r['enabled'] != 0)
          BackupStatus(
            jobId: r['id']! as String,
            name: r['name']! as String,
            serverName: r['server_name']! as String,
            serverId: r['server_id'] as String?,
            health: BackupHealth.values.where((h) => h.name == r['health']).firstOrNull ?? BackupHealth.unknown,
            lastSuccess: t(r['last_success']),
            since: t(r['since']),
            detail: (r['detail'] as String?) ?? '',
          ),
    ];
  }
}
