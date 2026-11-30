import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/backup_repository.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/services/backup/backup_checks.dart';
import 'package:homeops/services/companion/companion_engine.dart';

/// Generic fixtures (not the owner's servers): a daily config backup with a
/// timer, an app backup that only writes a status file.
BackupJob job({String? unit = 'srv2-config-backup.service', String? timer = 'srv2-config-backup.timer', String? marker, int grace = 120}) => BackupJob(
      id: 'j1',
      serverId: 's1',
      name: 'Config backup',
      unit: unit,
      timer: timer,
      marker: marker,
      graceMinutes: grace,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

String checkOutput({
  String now = '1795879800', // 2026-11-28 15:30:00 UTC
  String unitActive = 'inactive',
  String unitSub = 'dead',
  String result = 'success',
  String status = '0',
  String start = 'Fri 2026-11-27 15:20:00 UTC',
  String exit = 'Fri 2026-11-27 15:21:30 UTC',
  String lastTrigger = 'Fri 2026-11-27 15:20:00 UTC',
  String next = 'Sat 2026-11-28 15:20:00 UTC',
  String timerActive = 'active',
  String? marker,
}) =>
    '''
@@tz +0530
@@now $now
@@unit
LoadState=loaded
ActiveState=$unitActive
SubState=$unitSub
Result=$result
ExecMainStatus=$status
ExecMainStartTimestamp=$start
ExecMainExitTimestamp=$exit
InactiveEnterTimestamp=$exit
@@timer
LoadState=loaded
ActiveState=$timerActive
LastTriggerUSec=$lastTrigger
NextElapseUSecRealtime=$next
TimersCalendar={ OnCalendar=*-*-* 20:50:00 ; next_elapse=Sat 2026-11-28 15:20:00 UTC }
${marker == null ? '' : '@@marker\n$marker'}
@@end
''';

void main() {
  final client = DateTime.utc(2026, 11, 28, 15, 30);

  group('parsers', () {
    test('systemd times: UTC, unix, local with the server offset, n/a', () {
      const tz = Duration(hours: 5, minutes: 30);
      expect(BackupParsers.parseTime('Sat 2026-11-28 15:21:03 UTC', tz), DateTime.utc(2026, 11, 28, 15, 21, 3));
      expect(BackupParsers.parseTime('@1764343263', tz), DateTime.fromMillisecondsSinceEpoch(1764343263000, isUtc: true));
      expect(BackupParsers.parseTime('Sat 2026-11-28 20:51:03 IST', tz), DateTime.utc(2026, 11, 28, 15, 21, 3));
      expect(BackupParsers.parseTime('Sat 2026-11-28 20:51:03 +0530', null), DateTime.utc(2026, 11, 28, 15, 21, 3));
      expect(BackupParsers.parseTime('n/a', tz), isNull);
      expect(BackupParsers.parseTime('', tz), isNull);
      expect(BackupParsers.parseOffset('-0700'), const Duration(hours: -7));
    });

    test('status files: clear words only', () {
      const tz = Duration(hours: 5, minutes: 30);
      var (ok, at) = BackupParsers.parseMarker('STATUS=SUCCESS\nTIME=2026-11-28T20:51:03+05:30', tz);
      expect(ok, isTrue);
      expect(at, DateTime.utc(2026, 11, 28, 15, 21, 3));
      (ok, at) = BackupParsers.parseMarker('2026-11-28 20:51 FAILED rsync exit 23', tz);
      expect(ok, isFalse);
      expect(at, DateTime.utc(2026, 11, 28, 15, 21));
      (ok, at) = BackupParsers.parseMarker('last run 1764343263 ok', tz);
      expect(ok, isTrue);
      expect(at, DateTime.fromMillisecondsSinceEpoch(1764343263000, isUtc: true));
      (ok, _) = BackupParsers.parseMarker('backup finished', tz);
      expect(ok, isNull);
    });

    test('discovery pairs services with their timers and lists status files', () {
      const out = '''
@@service srv2-config-backup.service
@@service weekly-backup.service
@@service backup@.service
@@timer srv2-config-backup.timer srv2-config-backup.service
@@timer photos-backup.timer photo-sync.service
@@marker /data/backups/srv2/system/backup-status.txt
@@marker /data/backups/srv1/photos/backup-status.txt
@@marker /data/x/../etc/backup-status.txt
@@marker /data/evil;rm -rf/notes.txt
@@end
''';
      final c = BackupParsers.parseDiscovery(out);
      expect(c.map((x) => x.unit), ['srv2-config-backup.service', 'weekly-backup.service', 'photo-sync.service', null, null]);
      expect(c[0].timer, 'srv2-config-backup.timer');
      expect(c[0].name, 'Srv2 config backup');
      expect(c[1].timer, isNull);
      expect(c[2].timer, 'photos-backup.timer');
      expect(c[3].marker, '/data/backups/srv2/system/backup-status.txt');
      expect(c[3].name, 'Srv2 system (status file)');
      expect(c.length, 5, reason: 'template units, ".." paths and other files are left out');
    });

    test('check script quotes every name and refuses odd ones', () {
      final s = BackupScripts.check(job(marker: "/data/backups/it's here/backup-status.txt"));
      expect(s, contains("'/data/backups/it'\\''s here/backup-status.txt'"));
      expect(s, contains('systemctl show --timestamp=utc'));
      expect(s, isNot(contains('sudo')));
      final bad = BackupScripts.check(job(unit: r'x.service; rm -rf /', timer: null));
      expect(bad, isNot(contains('rm -rf')));
      expect(BackupScripts.discover, isNot(contains('/home')));
    });
  });

  group('judge', () {
    BackupCheck judge(BackupJob j, String out) => BackupJudge.judge(j, BackupParsers.parseCheck(out), clientNow: client);

    test('last run succeeded and the next is planned: OK', () {
      final c = judge(job(), checkOutput(next: 'Sat 2026-11-28 15:20:00 UTC', now: '1795879500')); // 15:25, within grace
      expect(c.health, BackupHealth.ok);
      expect(c.lastSuccess, DateTime.utc(2026, 11, 27, 15, 21, 30));
    });

    test('running now', () {
      final c = judge(job(), checkOutput(unitActive: 'activating', unitSub: 'start', start: 'Sat 2026-11-28 15:20:01 UTC'));
      expect(c.health, BackupHealth.running);
      expect(c.since, DateTime.utc(2026, 11, 28, 15, 20, 1));
    });

    test('last run failed: Failed with the exit code, identified by its end time', () {
      final c = judge(job(), checkOutput(unitActive: 'failed', result: 'exit-code', status: '23'));
      expect(c.health, BackupHealth.failed);
      expect(c.detail, contains('exit code 23'));
      expect(c.since, DateTime.utc(2026, 11, 27, 15, 21, 30));
    });

    test('the timer did not start it: Overdue after the grace time', () {
      final c = judge(job(), checkOutput(next: 'Fri 2026-11-27 12:00:00 UTC'));
      expect(c.health, BackupHealth.overdue);
      expect(c.detail, contains('did not start'));
    });

    test('timer stopped: Overdue', () {
      final c = judge(job(), checkOutput(timerActive: 'inactive'));
      expect(c.health, BackupHealth.overdue);
      expect(c.detail, contains('not active'));
    });

    test('an old status file alone is not a failure', () {
      final j = job(unit: null, timer: null, marker: '/data/backups/srv1/photos/backup-status.txt');
      final c = judge(j, '''
@@tz +0000
@@now 1795879800
@@marker
1794535200
SUCCESS 2026-11-13T02:00:00Z
@@end
''');
      expect(c.health, BackupHealth.ok);
    });

    test('status file says FAILED and is newer than the last success: Failed', () {
      final c = judge(job(marker: '/data/backups/srv2/system/backup-status.txt'), checkOutput(marker: '1795879200\nFAILED 2026-11-28T15:20:00Z'));
      expect(c.health, BackupHealth.failed);
      expect(c.detail, contains('status file'));
    });

    test('status file missing, no unit: Unknown', () {
      final c = judge(job(unit: null, timer: null, marker: '/data/b/backup-status.txt'), '@@now 1795879800\n@@marker\n@@nomarker\n@@end\n');
      expect(c.health, BackupHealth.unknown);
    });

    test('unit removed from the server: Unknown', () {
      final c = judge(job(), checkOutput().replaceFirst('LoadState=loaded', 'LoadState=not-found'));
      expect(c.health, BackupHealth.unknown);
      expect(c.detail, contains('no longer exists'));
    });
  });

  test('repository: watched jobs, last check, statuses for the companion', () {
    final db = AppDatabase.inMemory();
    final now = DateTime.now().millisecondsSinceEpoch;
    db.db.execute("INSERT INTO servers (id, name, host, port, username, auth_method, sudo_mode, created_at, updated_at) VALUES ('s1', 'Server two', 'h', 22, 'u', 'key', 'none', ?, ?)", [now, now]);
    final repo = BackupRepository(db);
    final j = repo.watch('s1', const BackupCandidate(name: 'Config backup', unit: 'a-backup.service', timer: 'a-backup.timer'));
    expect(repo.statuses().single.health, BackupHealth.unknown);
    repo.saveCheck(BackupCheck(jobId: j.id, checkedAt: DateTime.now(), health: BackupHealth.failed, since: DateTime.utc(2026, 11, 27), detail: 'Failed'));
    final s = repo.statuses().single;
    expect(s.health, BackupHealth.failed);
    expect(s.serverName, 'Server two');
    expect(s.serverId, 's1');
    repo.unwatch(j.id);
    expect(repo.statuses(), isEmpty);
    expect(repo.lastCheck(j.id), isNull, reason: 'the check goes with the job');
    db.close();
  });
}
