import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/shell.dart';
import '../companion/companion_engine.dart';

/// A backup job the user watches (table backup_jobs, synced).
@immutable
class BackupJob {
  const BackupJob({
    required this.id,
    required this.serverId,
    required this.name,
    this.unit,
    this.timer,
    this.marker,
    this.graceMinutes = 120,
    this.enabled = true,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String serverId;
  final String name;

  /// systemd service that makes the backup (e.g. "x-backup.service").
  final String? unit;

  /// Timer that starts it (gives the schedule).
  final String? timer;

  /// Status file the backup writes (backup-status.txt).
  final String? marker;

  /// How late a planned run may be before it counts as overdue.
  final int graceMinutes;
  final bool enabled;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory BackupJob.fromRow(Map<String, Object?> r) => BackupJob(
        id: r['id']! as String,
        serverId: r['server_id']! as String,
        name: r['name']! as String,
        unit: r['unit'] as String?,
        timer: r['timer'] as String?,
        marker: r['marker'] as String?,
        graceMinutes: (r['grace_minutes'] as int?) ?? 120,
        enabled: (r['enabled'] as int?) != 0,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
      );

  /// What it watches, for the list ("x-backup.service + .timer · status file").
  String get sources => [
        ?unit,
        if (timer != null) unit != null && timer!.replaceAll('.timer', '') == unit!.replaceAll('.service', '') ? '+ timer' : timer!,
        ?marker,
      ].join(' · ');
}

/// Something that looks like a backup, found on a server.
@immutable
class BackupCandidate {
  const BackupCandidate({required this.name, this.unit, this.timer, this.marker});
  final String name;
  final String? unit;
  final String? timer;
  final String? marker;

  /// Same sources as [job] (already watched).
  bool sameAs(BackupJob job) => job.unit == unit && job.timer == timer && job.marker == marker;
}

/// Result of one check of a job.
@immutable
class BackupCheck {
  const BackupCheck({required this.jobId, required this.checkedAt, required this.health, this.lastSuccess, this.since, this.detail = ''});
  final String jobId;
  final DateTime checkedAt;
  final BackupHealth health;
  final DateTime? lastSuccess;

  /// When the current problem (or run) began; identifies a failure so it is
  /// reported once.
  final DateTime? since;
  final String detail;
}

/// What the check script read from the server.
@immutable
class BackupFacts {
  const BackupFacts({this.unit = const {}, this.timer = const {}, this.markerTime, this.markerText, this.markerMissing = false, this.serverNow, this.tzOffset});
  final Map<String, String> unit;
  final Map<String, String> timer;

  /// Modification time of the status file.
  final DateTime? markerTime;
  final String? markerText;
  final bool markerMissing;
  final DateTime? serverNow;
  final Duration? tzOffset;
}

/// The read-only commands. Nothing here starts, stops or changes a backup,
/// uses sudo, or reads anything but `systemctl show` properties and files
/// named exactly `backup-status.txt`.
abstract final class BackupScripts {
  /// Lists services and timers with "backup" in their name and status files.
  /// The search for status files stays in the usual data folders, never
  /// in home folders.
  static const String discover = r'''
export LC_ALL=C SYSTEMD_COLORS=0
T=''; command -v timeout >/dev/null 2>&1 && T='timeout 20'
if command -v systemctl >/dev/null 2>&1; then
  systemctl list-unit-files --no-legend --no-pager --type=service 2>/dev/null | awk '{print $1}' | grep -i backup | grep -v '@\.' | sed 's/^/@@service /'
  systemctl list-unit-files --no-legend --no-pager --type=timer 2>/dev/null | awk '{print $1}' | grep -i backup | grep -v '@\.' | while read -r t; do
    echo "@@timer $t $(systemctl show -p Unit --value "$t" 2>/dev/null)"
  done
fi
for d in /data /mnt /srv /backup /backups /var/backups /media; do
  [ -d "$d" ] && $T find "$d" -maxdepth 5 -type f -name backup-status.txt 2>/dev/null
done | head -n 50 | sed 's/^/@@marker /'
echo '@@end'
''';

  static final _unitName = RegExp(r'^[A-Za-z0-9:_.\-]+\.(service|timer)$');
  static final _markerPath = RegExp(r'^/[^\n\r\x00]*/backup-status\.txt$');

  static bool validUnit(String? v) => v != null && _unitName.hasMatch(v) && !v.contains('@.');
  static bool validMarker(String? v) => v != null && _markerPath.hasMatch(v) && !v.split('/').contains('..');

  static const _unitProps = '-p LoadState -p ActiveState -p SubState -p Result -p ExecMainStatus -p ExecMainStartTimestamp -p ExecMainExitTimestamp -p InactiveEnterTimestamp';
  static const _timerProps = '-p LoadState -p ActiveState -p LastTriggerUSec -p NextElapseUSecRealtime -p TimersCalendar';

  /// Reads the state of one job.
  static String check(BackupJob job) {
    final b = StringBuffer()
      ..writeln('export LC_ALL=C SYSTEMD_COLORS=0')
      ..writeln(r'echo "@@tz $(date +%z)"')
      ..writeln(r'echo "@@now $(date +%s)"');
    if (validUnit(job.unit)) {
      final u = shQuote(job.unit!);
      b
        ..writeln("echo '@@unit'")
        ..writeln('systemctl show --timestamp=utc $_unitProps $u 2>/dev/null || systemctl show $_unitProps $u 2>/dev/null');
    }
    if (validUnit(job.timer)) {
      final t = shQuote(job.timer!);
      b
        ..writeln("echo '@@timer'")
        ..writeln('systemctl show --timestamp=utc $_timerProps $t 2>/dev/null || systemctl show $_timerProps $t 2>/dev/null');
    }
    if (validMarker(job.marker)) {
      final m = shQuote(job.marker!);
      b
        ..writeln("echo '@@marker'")
        ..writeln("if [ -r $m ]; then stat -c '%Y' $m; head -c 2048 $m; echo; else echo '@@nomarker'; fi");
    }
    b.writeln("echo '@@end'");
    return b.toString();
  }
}

abstract final class BackupParsers {
  /// Candidates from the discovery output: each service with its timer, each
  /// timer whose service has no "backup" name, each status file.
  static List<BackupCandidate> parseDiscovery(String out) {
    final services = <String>[];
    final timers = <String, String?>{};
    final markers = <String>[];
    for (final raw in out.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('@@service ')) {
        final s = line.substring(10).trim();
        if (BackupScripts.validUnit(s) && s.endsWith('.service') && !services.contains(s)) services.add(s);
      } else if (line.startsWith('@@timer ')) {
        final p = line.substring(8).trim().split(RegExp(r'\s+'));
        if (p.isEmpty || !BackupScripts.validUnit(p.first) || !p.first.endsWith('.timer')) continue;
        final unit = p.length > 1 && BackupScripts.validUnit(p[1]) ? p[1] : null;
        timers[p.first] = unit;
      } else if (line.startsWith('@@marker ')) {
        final m = line.substring(9).trim();
        if (BackupScripts.validMarker(m) && !markers.contains(m)) markers.add(m);
      }
    }
    final out2 = <BackupCandidate>[];
    final usedTimers = <String>{};
    for (final s in services) {
      final base = s.substring(0, s.length - '.service'.length);
      String? timer;
      for (final t in timers.entries) {
        if (t.value == s || t.key == '$base.timer') {
          timer = t.key;
          break;
        }
      }
      if (timer != null) usedTimers.add(timer);
      out2.add(BackupCandidate(name: _niceName(base), unit: s, timer: timer));
    }
    for (final t in timers.entries) {
      if (usedTimers.contains(t.key)) continue;
      final unit = t.value;
      out2.add(BackupCandidate(name: _niceName(t.key.substring(0, t.key.length - '.timer'.length)), unit: unit != null && unit.endsWith('.service') ? unit : null, timer: t.key));
    }
    for (final m in markers) {
      final parts = m.split('/')..removeWhere((p) => p.isEmpty);
      // ".../homeserver/immich/backup-status.txt" -> "homeserver immich"
      final name = parts.length >= 3 ? '${parts[parts.length - 3]} ${parts[parts.length - 2]}' : (parts.length == 2 ? parts.first : 'Backup');
      out2.add(BackupCandidate(name: '${_niceName(name)} (status file)', marker: m));
    }
    return out2;
  }

  static String _niceName(String base) {
    final s = base.replaceAll(RegExp(r'[-_.]+'), ' ').trim();
    return s.isEmpty ? 'Backup' : s[0].toUpperCase() + s.substring(1);
  }

  static Map<String, String> _props(Iterable<String> lines) => {
        for (final l in lines)
          if (l.contains('=')) l.substring(0, l.indexOf('=')).trim(): l.substring(l.indexOf('=') + 1).trim(),
      };

  /// Parses the output of [BackupScripts.check].
  static BackupFacts parseCheck(String out) {
    Duration? tz;
    DateTime? now;
    final unit = <String>[], timer = <String>[], marker = <String>[];
    List<String>? into;
    for (final raw in out.split('\n')) {
      final line = raw.trimRight();
      if (line.startsWith('@@tz ')) {
        tz = parseOffset(line.substring(5).trim());
        continue;
      }
      if (line.startsWith('@@now ')) {
        final s = int.tryParse(line.substring(6).trim());
        if (s != null) now = DateTime.fromMillisecondsSinceEpoch(s * 1000, isUtc: true);
        continue;
      }
      switch (line.trim()) {
        case '@@unit':
          into = unit;
          continue;
        case '@@timer':
          into = timer;
          continue;
        case '@@marker':
          into = marker;
          continue;
        case '@@end':
          into = null;
          continue;
      }
      into?.add(line);
    }
    DateTime? mtime;
    String? text;
    var missing = false;
    final m = marker.where((l) => l.trim().isNotEmpty).toList();
    if (m.isNotEmpty) {
      if (m.first.trim() == '@@nomarker') {
        missing = true;
      } else {
        final s = int.tryParse(m.first.trim());
        if (s != null) mtime = DateTime.fromMillisecondsSinceEpoch(s * 1000, isUtc: true);
        text = marker.skipWhile((l) => l.trim().isEmpty).skip(1).join('\n').trim();
      }
    }
    return BackupFacts(unit: _props(unit), timer: _props(timer), markerTime: mtime, markerText: text, markerMissing: missing, serverNow: now, tzOffset: tz);
  }

  /// "+0530" -> 5 h 30 min.
  static Duration? parseOffset(String s) {
    final m = RegExp(r'^([+-])(\d{2}):?(\d{2})$').firstMatch(s);
    if (m == null) return null;
    final d = Duration(hours: int.parse(m.group(2)!), minutes: int.parse(m.group(3)!));
    return m.group(1) == '-' ? -d : d;
  }

  static final _sysTime = RegExp(r'(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})(?:\.\d+)?(?: (\S+))?');

  /// A systemd timestamp ("Sat 2026-11-28 15:21:03 UTC", "@1764343263",
  /// or the server's local time with [tz]); null for "n/a", empty or 0.
  static DateTime? parseTime(String? v, Duration? tz) {
    if (v == null) return null;
    final s = v.trim();
    if (s.isEmpty || s == 'n/a' || s == '0') return null;
    if (s.startsWith('@')) {
      final n = int.tryParse(s.substring(1).split('.').first);
      return n == null || n == 0 ? null : DateTime.fromMillisecondsSinceEpoch(n * 1000, isUtc: true);
    }
    final m = _sysTime.firstMatch(s);
    if (m == null) return null;
    final t = DateTime.utc(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!), int.parse(m.group(4)!), int.parse(m.group(5)!), int.parse(m.group(6)!));
    final zone = m.group(7);
    if (zone == null || zone == 'UTC' || zone == 'GMT') return zone == null && tz != null ? t.subtract(tz) : t;
    final off = parseOffset(zone);
    if (off != null) return t.subtract(off);
    // A zone abbreviation (IST, CET, ...): the server's current offset.
    return tz == null ? t : t.subtract(tz);
  }

  static final _isoInText = RegExp(r'(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}(?::\d{2})?)(Z|[+-]\d{2}:?\d{2})?');
  static final _epochInText = RegExp(r'\b(1[6-9]\d{8})\b');

  /// Status and time written in a status file. Formats differ between
  /// scripts, so this only trusts clear words: FAIL/ERROR or SUCCESS/OK.
  static (bool? ok, DateTime? at) parseMarker(String text, Duration? tz) {
    bool? ok;
    final explicit = RegExp(r'(?:status|result|state)\s*[:=]\s*"?([A-Za-z]+)', caseSensitive: false).firstMatch(text);
    String? word = explicit?.group(1);
    if (word == null) {
      final w = RegExp(r'\b(FAILED|FAILURE|FAIL|ERROR|SUCCESS|SUCCEEDED|SUCCESSFUL|COMPLETED|OK|DONE)\b', caseSensitive: false).firstMatch(text);
      word = w?.group(1);
    }
    if (word != null) {
      final u = word.toUpperCase();
      if (u.startsWith('FAIL') || u == 'ERROR') ok = false;
      if (u.startsWith('SUCCE') || u == 'OK' || u == 'COMPLETED' || u == 'DONE') ok = true;
    }
    DateTime? at;
    final iso = _isoInText.firstMatch(text);
    if (iso != null) {
      final base = DateTime.tryParse('${iso.group(1)}T${iso.group(2)!.length == 5 ? '${iso.group(2)}:00' : iso.group(2)}Z');
      if (base != null) {
        final z = iso.group(3);
        if (z == 'Z') {
          at = base;
        } else if (z != null) {
          final off = parseOffset(z);
          at = off == null ? base : base.subtract(off);
        } else {
          at = tz == null ? base : base.subtract(tz);
        }
      }
    } else {
      final e = _epochInText.firstMatch(text);
      if (e != null) at = DateTime.fromMillisecondsSinceEpoch(int.parse(e.group(1)!) * 1000, isUtc: true);
    }
    return (ok, at);
  }
}

/// Decides a job's health from what the server reported. A status file that
/// is merely old is not a failure: the schedule (timer), the run history
/// (service result) and the status file are compared.
abstract final class BackupJudge {
  static BackupCheck judge(BackupJob job, BackupFacts f, {required DateTime clientNow, String Function(DateTime t)? fmt}) {
    final now = f.serverNow ?? clientNow.toUtc();
    final show = fmt ?? (DateTime t) => t.toLocal().toIso8601String();
    BackupCheck result(BackupHealth h, String detail, {DateTime? lastSuccess, DateTime? since}) =>
        BackupCheck(jobId: job.id, checkedAt: clientNow, health: h, lastSuccess: lastSuccess, since: since, detail: detail);

    final tz = f.tzOffset;
    final u = f.unit;
    final t = f.timer;
    final hasUnit = job.unit != null && u.isNotEmpty;
    final hasTimer = job.timer != null && t.isNotEmpty;
    if (job.unit != null && u['LoadState'] == 'not-found') return result(BackupHealth.unknown, '${job.unit} no longer exists on the server.');
    if (job.timer != null && t['LoadState'] == 'not-found') return result(BackupHealth.unknown, '${job.timer} no longer exists on the server.');

    final unitStart = BackupParsers.parseTime(u['ExecMainStartTimestamp'], tz);
    final unitEnd = BackupParsers.parseTime(u['ExecMainExitTimestamp'], tz) ?? BackupParsers.parseTime(u['InactiveEnterTimestamp'], tz);
    final active = u['ActiveState'] ?? '';
    final sub = u['SubState'] ?? '';
    final running = hasUnit && (active == 'activating' || active == 'deactivating' || (active == 'active' && (sub == 'running' || sub == 'start' || sub == 'start-post')));
    final resultWord = u['Result'] ?? '';
    final exitStatus = u['ExecMainStatus'] ?? '';
    final ranOnce = unitEnd != null && (unitStart == null || !unitEnd.isBefore(unitStart));
    final unitFailed = hasUnit && (active == 'failed' || (ranOnce && resultWord.isNotEmpty && resultWord != 'success'));
    final unitOk = hasUnit && ranOnce && resultWord == 'success' && (exitStatus.isEmpty || exitStatus == '0');

    bool? markerOk;
    DateTime? markerAt;
    if (job.marker != null && f.markerText != null) {
      final (ok, at) = BackupParsers.parseMarker(f.markerText!, tz);
      markerOk = ok;
      markerAt = at ?? f.markerTime;
    }

    DateTime? latest(DateTime? a, DateTime? b) => a == null ? b : (b == null ? a : (a.isAfter(b) ? a : b));
    final lastSuccess = latest(unitOk ? unitEnd : null, markerOk == true ? markerAt : null);

    final grace = Duration(minutes: math.max(0, job.graceMinutes));
    final lastTrigger = hasTimer ? BackupParsers.parseTime(t['LastTriggerUSec'], tz) : null;
    final next = hasTimer ? BackupParsers.parseTime(t['NextElapseUSecRealtime'], tz) : null;
    Duration? period;
    if (lastTrigger != null && next != null && next.isAfter(lastTrigger)) {
      final p = next.difference(lastTrigger);
      if (p <= const Duration(days: 40)) period = p;
    }

    if (running) return result(BackupHealth.running, unitStart == null ? 'Running now' : 'Running since ${show(unitStart)}', lastSuccess: lastSuccess, since: unitStart);
    if (unitFailed) {
      final code = exitStatus.isNotEmpty && exitStatus != '0' ? ' (exit code $exitStatus)' : (resultWord.isNotEmpty && resultWord != 'success' ? ' ($resultWord)' : '');
      return result(BackupHealth.failed, 'Failed${unitEnd == null ? '' : ' at ${show(unitEnd)}'}$code', lastSuccess: lastSuccess, since: unitEnd ?? unitStart);
    }
    if (markerOk == false && (unitEnd == null || markerAt == null || !markerAt.isBefore(unitEnd.subtract(const Duration(minutes: 10))))) {
      return result(BackupHealth.failed, 'The status file says it failed${markerAt == null ? '' : ' (${show(markerAt)})'}', lastSuccess: lastSuccess, since: markerAt);
    }
    if (hasTimer && t['ActiveState'] != null && t['ActiveState'] != 'active' && t['ActiveState'] != 'activating') {
      return result(BackupHealth.overdue, 'The timer ${job.timer} is not active (${t['ActiveState']}): the backup will not start on its own.', lastSuccess: lastSuccess, since: lastTrigger ?? lastSuccess);
    }
    if (next != null && now.isAfter(next.add(grace))) {
      return result(BackupHealth.overdue, 'Planned ${show(next)} but it did not start.', lastSuccess: lastSuccess, since: next);
    }
    if (period != null && lastSuccess != null && now.difference(lastSuccess) > period + grace) {
      final expected = lastSuccess.add(period);
      return result(BackupHealth.overdue, 'No successful run since ${show(lastSuccess)}.', lastSuccess: lastSuccess, since: expected);
    }
    if (period != null && lastSuccess == null && lastTrigger != null && hasUnit && !ranOnce) {
      return result(BackupHealth.unknown, 'Started ${show(lastTrigger)}, no result yet.', since: lastTrigger);
    }
    if (lastSuccess != null) return result(BackupHealth.ok, 'Last success ${show(lastSuccess)}', lastSuccess: lastSuccess, since: lastSuccess);
    if (f.markerMissing && !hasUnit) return result(BackupHealth.unknown, 'The status file is missing or cannot be read.');
    if (job.marker != null && f.markerText != null && markerOk == null && !hasUnit) {
      return result(BackupHealth.unknown, 'The status file has no clear result${f.markerTime == null ? '' : ' (changed ${show(f.markerTime!)})'}.');
    }
    return result(BackupHealth.unknown, 'No result yet.');
  }
}
