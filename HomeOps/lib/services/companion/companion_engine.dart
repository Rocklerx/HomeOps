import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../../data/medication_repository.dart';
import '../weather/weather.dart';
import 'companion_models.dart';
import '../../core/formatters.dart';

/// A calendar event (Google Calendar, primary calendar).
@immutable
class CalendarEvent {
  const CalendarEvent({required this.id, required this.title, required this.start, this.end, this.allDay = false, this.location = '', this.description = '', this.recurring = false});
  final String id;
  final String title;
  final DateTime start;

  /// For all-day events the day after the last day (as Google keeps it).
  final DateTime? end;
  final bool allDay;
  final String location;
  final String description;

  /// One occurrence of a repeating event: a change applies to this one only.
  final bool recurring;

  /// Whether the event takes place (partly) on the local [day].
  bool onDay(DateTime day) {
    final from = DateTime(day.year, day.month, day.day);
    final to = DateTime(day.year, day.month, day.day + 1);
    final e = end ?? start;
    if (!start.isBefore(to)) return false;
    // An event that ends exactly at midnight does not reach into that day.
    return e.isAfter(from) || (!e.isAfter(start) && !start.isBefore(from));
  }
}

/// An open task (Google Tasks, read only).
@immutable
class TaskItem {
  const TaskItem({required this.id, required this.title, this.due});
  final String id;
  final String title;

  /// Due day (Google Tasks has no time of day).
  final DateTime? due;
}

/// 1.8.0: a device of the Home page, as Home Assistant reports it.
@immutable
class HomeDeviceHealth {
  const HomeDeviceHealth({required this.entityId, required this.name, required this.available, this.since});
  final String entityId;
  final String name;

  /// False when Home Assistant reports it "unavailable"; null when it has no
  /// state yet.
  final bool? available;

  /// When Home Assistant last changed its state (when it went offline, for
  /// an unavailable device).
  final DateTime? since;
}

/// Reachability of a server for the offline rule.
@immutable
class ServerHealth {
  const ServerHealth({required this.id, required this.name, required this.online, this.since});
  final String id;
  final String name;

  /// null = not checked yet.
  final bool? online;

  /// When the current state began.
  final DateTime? since;
}

enum BackupHealth { ok, running, failed, overdue, unknown }

@immutable
class BackupStatus {
  const BackupStatus({required this.jobId, required this.name, required this.serverName, required this.health, this.serverId, this.lastSuccess, this.since, this.detail = ''});
  final String jobId;
  final String name;
  final String serverName;
  final String? serverId;
  final BackupHealth health;
  final DateTime? lastSuccess;

  /// The run that failed or should have happened (identifies the problem).
  final DateTime? since;
  final String detail;
}

/// An external drive with its own meter.
@immutable
class DriveStatus {
  const DriveStatus({required this.serverId, required this.serverName, required this.label, required this.mount, required this.connected, this.percent});
  final String serverId;
  final String serverName;
  final String label;
  final String mount;
  final bool connected;
  final double? percent;
}

/// Everything the rules look at, collected by [CompanionService].
@immutable
class CompanionContext {
  const CompanionContext({
    required this.now,
    this.quiet = const QuietHours(),
    this.medicines = const [],
    this.dosesToday = const {},
    this.forecast,
    this.placeId,
    this.placeName,
    this.rainAlerts = true,
    this.calendarConnected = false,
    this.events = const [],
    this.tasksConnected = false,
    this.tasks = const [],
    this.servers = const [],
    this.backups = const [],
    this.drives = const [],
    this.homeReachable = false,
    this.homeDevices = const [],
  });

  final DateTime now;
  final QuietHours quiet;

  /// Active medicines.
  final List<Medication> medicines;

  /// Ids of doses logged today ([DoseEntry.entryId]).
  final Set<String> dosesToday;
  final Forecast? forecast;
  final String? placeId;
  final String? placeName;
  final bool rainAlerts;
  final bool calendarConnected;
  final List<CalendarEvent> events;
  final bool tasksConnected;

  /// Open tasks.
  final List<TaskItem> tasks;
  final List<ServerHealth> servers;
  final List<BackupStatus> backups;
  final List<DriveStatus> drives;

  /// 1.8.0: this device reaches Home Assistant now (only then is a device
  /// it reports as unavailable news).
  final bool homeReachable;

  /// The devices of the Home page with what Home Assistant says of them.
  final List<HomeDeviceHealth> homeDevices;

  /// Today's medicine day (1.6.0: it starts at 2:00 AM).
  String get today => MedicationRepository.doseDay(now);

  List<Medication> pendingFor(DoseSlot slot, {String? day}) => [
        for (final m in medicines)
          if (m.slots.contains(slot) && !dosesToday.contains(DoseEntry.entryId(m.id, day ?? today, slot))) m,
      ];

  /// Tasks due today or earlier.
  List<TaskItem> get dueTasks {
    final end = DateTime(now.year, now.month, now.day + 1);
    return [for (final t in tasks) if (t.due != null && t.due!.isBefore(end)) t];
  }
}

/// A message a rule wants to show at [dueAt] (valid until [until]).
@immutable
class PlannedMessage {
  const PlannedMessage({
    required this.key,
    required this.rule,
    required this.dueAt,
    required this.until,
    required this.title,
    this.body = '',
    this.action = const {},
    this.repeatMinutes = 0,
  });

  final String key;
  final ReminderRule rule;
  final DateTime dueAt;
  final DateTime until;
  final String title;
  final String body;
  final Map<String, Object?> action;

  /// Important messages ring again after this many minutes (0 = never).
  final int repeatMinutes;

  bool get important => rule.important;

  AppMessage toMessage(DateTime now) => AppMessage(
        id: key,
        ruleId: rule.id,
        kind: rule.kind,
        title: title,
        body: body,
        important: important,
        dueAt: dueAt,
        state: MessageState.active,
        stateAt: now,
        action: action,
        createdAt: now,
        updatedAt: now,
      );
}

/// The greeting of "Today" (1.5.1): a friendly message (Good morning, Have
/// a nice day, Remember to eat dinner, Good night) shown in place of "Good
/// afternoon", instead of a notification.
@immutable
class GreetingLine {
  const GreetingLine({required this.title, this.body = '', required this.ruleId, required this.at});
  final String title;

  /// The rule's own text, or what the morning / night brings (weather,
  /// first event, medicines).
  final String body;
  final String ruleId;

  /// When its time came.
  final DateTime at;

  @override
  bool operator ==(Object other) => other is GreetingLine && other.title == title && other.body == body && other.ruleId == ruleId && other.at == at;

  @override
  int get hashCode => Object.hash(title, body, ruleId, at);
}

/// What to change now.
@immutable
class CompanionDecision {
  const CompanionDecision({this.create = const [], this.resolve = const {}, this.wake = const []});

  /// New messages to show.
  final List<PlannedMessage> create;

  /// Open messages whose reason is gone: id -> why.
  final Map<String, String> resolve;

  /// Snoozed messages whose time has come.
  final List<AppMessage> wake;

  bool get isEmpty => create.isEmpty && resolve.isEmpty && wake.isEmpty;
}

/// The rules of the personal companion, as pure functions (so they can be
/// tested with any clock and situation).
abstract final class CompanionEngine {
  static final _day = DateFormat('yyyyMMdd');
  static final _hm = DateFormat('HHmm');
  static DateFormat get _clock => DateFormat(Fmt.use24h ? 'HH:mm' : 'h:mm a');

  /// Time-based messages due between [from] and [to] (for the system
  /// notifications planned ahead and the "Upcoming" list).
  static List<PlannedMessage> plan(List<ReminderRule> rules, CompanionContext c, DateTime from, DateTime to) {
    final out = <PlannedMessage>[];
    for (final r in rules) {
      if (!r.enabled) continue;
      for (var d = DateTime(from.year, from.month, from.day); !d.isAfter(to); d = DateTime(d.year, d.month, d.day + 1)) {
        for (final p in _forDay(r, c, d)) {
          if (!p.dueAt.isBefore(from) && !p.dueAt.isAfter(to)) out.add(p);
        }
      }
    }
    out.sort((a, b) => a.dueAt.compareTo(b.dueAt));
    return out;
  }

  /// "HH:mm" of sunrise or sunset ([which]) on [day] at the forecast's
  /// place, moved by [offsetMinutes]; null when the forecast does not have
  /// that day (no weather place yet, or too far ahead).
  static String? sunTime(Forecast? f, DateTime day, String which, int offsetMinutes) {
    if (f == null) return null;
    final d = f.daily.where((x) => x.date.year == day.year && x.date.month == day.month && x.date.day == day.day).firstOrNull;
    final base = which == 'sunrise' ? d?.sunrise : (which == 'sunset' ? d?.sunset : null);
    if (base == null) return null;
    final t = base.add(Duration(minutes: offsetMinutes));
    // Stays on the same day (a scene time does not move to the next day).
    if (t.day != day.day) return null;
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  /// A greeting rule (1.5.1): shown in "Today", never a message.
  static bool isGreeting(ReminderRule r) => r.kind == RuleKind.scheduled && r.paramFlag('greeting', false);

  /// How long a greeting stays after its time (unless a later one comes).
  static const greetingHold = Duration(hours: 3);

  /// The times ("HH:mm") of a message at set times on [day]. A scene time
  /// (1.4.0) can follow the sun: sunrise or sunset at the main weather
  /// place, plus or minus some minutes.
  static List<String> _timesOn(ReminderRule r, CompanionContext c, DateTime day) {
    final sun = r.paramText('sun', '');
    return sun.isEmpty ? r.times : [?sunTime(c.forecast, day, sun, r.param('offset', 0))];
  }

  /// The greeting of "Today" now: the newest greeting whose time came less
  /// than [greetingHold] ago (also last night's, after midnight); null when
  /// there is none, then "Today" says "Good afternoon" and the like.
  static GreetingLine? greetingAt(List<ReminderRule> rules, CompanionContext c) {
    final now = c.now;
    GreetingLine? best;
    for (final r in rules) {
      if (!r.enabled || !isGreeting(r)) continue;
      for (final back in const [1, 0]) {
        final day = DateTime(now.year, now.month, now.day - back);
        if (!r.onDay(day)) continue;
        for (final t in _timesOn(r, c, day)) {
          if (!ReminderRule.isTime(t)) continue;
          final at = ReminderRule.at(day, t);
          if (at.isAfter(now) || now.difference(at) >= greetingHold) continue;
          if (best != null && !at.isAfter(best.at)) continue;
          best = GreetingLine(title: r.title, body: r.body.isNotEmpty ? r.body : _contextBody(r, c, day), ruleId: r.id, at: at);
        }
      }
    }
    return best;
  }

  /// Messages of time-based rules on [day].
  static List<PlannedMessage> _forDay(ReminderRule r, CompanionContext c, DateTime day) {
    final key = '${r.id}:${_day.format(day)}';
    final end = DateTime(day.year, day.month, day.day, 23, 59);
    switch (r.kind) {
      case RuleKind.scheduled:
        if (!r.onDay(day) || isGreeting(r)) return const [];
        final times = _timesOn(r, c, day);
        return [
          for (final t in times)
            PlannedMessage(
              key: '$key:${t.replaceAll(':', '')}',
              rule: r,
              dueAt: ReminderRule.at(day, t),
              until: ReminderRule.at(day, t).add(const Duration(hours: 2)),
              title: r.title,
              body: r.body.isNotEmpty ? r.body : _contextBody(r, c, day),
              action: {
                if (r.paramText('scene', '').isNotEmpty) 'scene': r.paramText('scene', ''),
                if (r.paramText('scene', '').isNotEmpty && r.paramFlag('auto', false)) 'auto': true,
                if (r.paramText('context', '') == 'morning') 'open': 'overview',
              },
            ),
        ];
      case RuleKind.medicine:
        if (!r.onDay(day)) return const [];
        final slot = DoseSlot.values.where((s) => s.name == r.paramText('slot', 'morning')).firstOrNull ?? DoseSlot.morning;
        final dayId = MedicationRepository.dayOf(day);
        final pending = c.pendingFor(slot, day: dayId);
        if (pending.isEmpty) return const [];
        return [
          for (final t in r.times)
            PlannedMessage(
              key: '$key:${t.replaceAll(':', '')}',
              rule: r,
              dueAt: ReminderRule.at(day, t),
              // 1.6.0: the night dose is open until the medicine day ends
              // (2:00 AM), so a late dinner still gets its reminder.
              until: slot == DoseSlot.morning
                  ? DateTime(day.year, day.month, day.day, 14)
                  : DateTime(day.year, day.month, day.day + 1, MedicationRepository.dayStartHour),
              title: r.title,
              body: pending.map((m) => m.title).join(', '),
              action: {'slot': slot.name, 'day': dayId, 'open': 'medicines'},
              repeatMinutes: r.important ? r.param('repeat', 15) : 0,
            ),
        ];
      case RuleKind.breaks:
        if (!r.onDay(day)) return const [];
        final from = r.paramText('from', '10:00'), to = r.paramText('to', '18:00');
        if (!ReminderRule.isTime(from) || !ReminderRule.isTime(to)) return const [];
        final every = math.max(15, r.param('every', 120));
        final out = <PlannedMessage>[];
        for (var t = ReminderRule.at(day, from).add(Duration(minutes: every)); !t.isAfter(ReminderRule.at(day, to)); t = t.add(Duration(minutes: every))) {
          out.add(PlannedMessage(key: '$key:${_hm.format(t)}', rule: r, dueAt: t, until: t.add(const Duration(minutes: 30)), title: r.title, body: r.body));
        }
        return out;
      case RuleKind.tasks:
        if (!r.onDay(day) || !c.tasksConnected) return const [];
        final dayEnd = DateTime(day.year, day.month, day.day + 1);
        final due = [for (final t in c.tasks) if (t.due != null && t.due!.isBefore(dayEnd)) t];
        if (due.isEmpty) return const [];
        return [
          for (final t in r.times)
            PlannedMessage(
              key: '$key:${t.replaceAll(':', '')}',
              rule: r,
              dueAt: ReminderRule.at(day, t),
              until: end,
              title: due.length == 1 ? 'You have an unfinished task' : 'You have ${due.length} unfinished tasks',
              body: due.take(3).map((t) => t.title).join(' · ') + (due.length > 3 ? ' …' : ''),
              // 1.6.0: opens the Calendar page at the tasks.
              action: const {'open': 'tasks'},
            ),
        ];
      case RuleKind.event:
        if (!c.calendarConnected) return const [];
        final before = math.max(1, r.param('before', 15));
        return [
          for (final e in c.events)
            if (!e.allDay && e.start.year == day.year && e.start.month == day.month && e.start.day == day.day)
              PlannedMessage(
                key: 'event:${e.id}:${e.start.millisecondsSinceEpoch}',
                rule: r,
                dueAt: e.start.subtract(Duration(minutes: before)),
                until: e.start,
                title: r.title,
                body: '${e.title} at ${_clock.format(e.start)} (in $before min)',
                action: const {'open': 'calendar'},
              ),
        ];
      case RuleKind.rain:
      case RuleKind.serverOffline:
      case RuleKind.homeDevice:
      case RuleKind.backup:
      case RuleKind.disk:
        return const [];
    }
  }

  static String _contextBody(ReminderRule r, CompanionContext c, DateTime day) {
    final parts = <String>[];
    final f = c.forecast;
    final ctx = r.paramText('context', '');
    if (ctx == 'morning') {
      final d = f?.daily.where((x) => x.date.year == day.year && x.date.month == day.month && x.date.day == day.day).firstOrNull;
      if (d != null) parts.add('${WeatherCode.describe(d.code)}, ${d.tempMax?.round() ?? '–'}° / ${d.tempMin?.round() ?? '–'}°, rain ${d.rainChance ?? '–'} %');
      final first = c.events.where((e) => !e.allDay && e.start.isAfter(ReminderRule.at(day, '00:00')) && e.start.day == day.day).firstOrNull;
      if (first != null) parts.add('First event ${_clock.format(first.start)} ${first.title}');
      final meds = c.pendingFor(DoseSlot.morning, day: MedicationRepository.dayOf(day)).length;
      if (meds > 0) parts.add('$meds morning medicine${meds == 1 ? '' : 's'} to take');
    } else if (ctx == 'night') {
      final tomorrow = DateTime(day.year, day.month, day.day + 1);
      final d = f?.daily.where((x) => x.date.year == tomorrow.year && x.date.month == tomorrow.month && x.date.day == tomorrow.day).firstOrNull;
      if (d != null) parts.add('Tomorrow: ${WeatherCode.describe(d.code)}, ${d.tempMax?.round() ?? '–'}°, rain ${d.rainChance ?? '–'} %');
      final meds = c.pendingFor(DoseSlot.night, day: MedicationRepository.dayOf(day)).length;
      if (meds > 0) parts.add('$meds night medicine${meds == 1 ? '' : 's'} not logged yet');
    }
    return parts.join(' · ');
  }

  /// What to change now, given the messages that already exist (by id;
  /// pass at least the last three days).
  static CompanionDecision decide(List<ReminderRule> rules, CompanionContext c, Map<String, AppMessage> existing) {
    final now = c.now;
    final create = <PlannedMessage>[];
    final resolve = <String, String>{};
    final wanted = <String>{};

    void want(PlannedMessage p) {
      wanted.add(p.key);
      if (existing.containsKey(p.key)) return;
      if (now.isBefore(p.dueAt) || !now.isBefore(p.until)) return;
      create.add(p);
    }

    // Time-based rules: what is due now (and still valid).
    final dayStart = DateTime(now.year, now.month, now.day);
    for (final r in rules.where((r) => r.enabled)) {
      for (final p in _forDay(r, c, dayStart)) {
        want(p);
      }
    }
    // A medicine message whose doses are logged, or a time-based one whose
    // time is over and that is not important: no longer needed. 1.5.1: a
    // message of a rule that is now a greeting, or of a time-based rule that
    // was removed ("Take a break"), goes too.
    final byId = {for (final r in rules) r.id: r};
    for (final m in existing.values.where((m) => m.state.open)) {
      final rule = m.ruleId == null ? null : byId[m.ruleId];
      if (rule != null && isGreeting(rule)) {
        resolve[m.id] = 'Shown in the greeting';
        continue;
      }
      if (m.ruleId != null && rule == null && const {RuleKind.scheduled, RuleKind.breaks, RuleKind.tasks}.contains(m.kind) && !m.important) {
        resolve[m.id] = 'Rule removed';
        continue;
      }
      if (m.kind == RuleKind.medicine) {
        final slot = DoseSlot.values.where((s) => s.name == m.action['slot']).firstOrNull;
        final day = m.action['day'];
        if (slot != null && day is String && (day != c.today || c.pendingFor(slot, day: day).isEmpty)) {
          resolve[m.id] = day == c.today ? 'Logged' : 'Day over';
        }
      } else if (const {RuleKind.scheduled, RuleKind.breaks, RuleKind.event, RuleKind.tasks}.contains(m.kind) && !m.important) {
        if (now.difference(m.dueAt) > const Duration(hours: 3)) resolve[m.id] = 'Time over';
      }
    }

    // Contextual rules.
    for (final r in rules.where((r) => r.enabled)) {
      switch (r.kind) {
        case RuleKind.rain:
          _rain(r, c, existing, want, resolve);
        case RuleKind.serverOffline:
          _offline(r, c, existing, want, resolve);
        case RuleKind.homeDevice:
          _homeDevices(r, c, existing, want, resolve);
        case RuleKind.backup:
          for (final b in c.backups) {
            final key = 'backup:${b.jobId}:${(b.since ?? b.lastSuccess)?.millisecondsSinceEpoch ?? 0}';
            if (b.health == BackupHealth.failed || b.health == BackupHealth.overdue) {
              want(PlannedMessage(
                key: key,
                rule: r,
                dueAt: now,
                until: now.add(const Duration(days: 3)),
                title: b.health == BackupHealth.failed ? r.title : 'A backup did not run',
                body: '${b.name} on ${b.serverName}: ${b.detail}',
                action: {'open': 'backups', 'server': ?b.serverId},
              ));
            }
          }
          for (final m in existing.values.where((m) => m.state.open && m.kind == RuleKind.backup)) {
            final job = m.id.split(':').elementAtOrNull(1);
            final b = c.backups.where((x) => x.jobId == job).firstOrNull;
            if (b == null || b.health == BackupHealth.ok) resolve[m.id] = b == null ? 'No longer watched' : 'Backup OK again';
          }
        case RuleKind.disk:
          final full = r.param('full', 90);
          for (final d in c.drives) {
            final base = '${d.serverId}:${d.mount}:${_day.format(now)}';
            if (!d.connected) {
              want(PlannedMessage(key: 'disk:nc:$base', rule: r, dueAt: now, until: now.add(const Duration(hours: 20)), title: '${d.label} is not connected', body: '${d.label} on ${d.serverName} (${d.mount}) is not mounted.', action: {'server': d.serverId, 'mount': d.mount}));
            } else if ((d.percent ?? 0) >= full) {
              want(PlannedMessage(key: 'disk:full:$base', rule: r, dueAt: now, until: now.add(const Duration(hours: 20)), title: '${d.label} is ${d.percent!.round()} % full', body: '${d.label} on ${d.serverName} (${d.mount}).', action: {'server': d.serverId}));
            }
          }
          for (final m in existing.values.where((m) => m.state.open && m.kind == RuleKind.disk)) {
            final p = m.id.split(':');
            if (p.length < 5) continue;
            final d = c.drives.where((x) => x.serverId == p[2] && m.id.contains(':${x.mount}:')).firstOrNull;
            if (d == null) continue;
            if (p[1] == 'nc' && d.connected) resolve[m.id] = 'Connected again';
            if (p[1] == 'full' && (d.percent ?? 0) < full) resolve[m.id] = 'Below $full %';
          }
        default:
          break;
      }
    }

    // Snoozed messages whose time has come ring again.
    final wake = [
      for (final m in existing.values)
        if (m.state == MessageState.snoozed && m.snoozeUntil != null && !m.snoozeUntil!.isAfter(now) && !resolve.containsKey(m.id)) m,
    ];
    return CompanionDecision(create: create, resolve: resolve, wake: wake);
  }

  static void _rain(ReminderRule r, CompanionContext c, Map<String, AppMessage> existing, void Function(PlannedMessage) want, Map<String, String> resolve) {
    final f = c.forecast;
    final place = c.placeId;
    if (f == null || place == null || !c.rainAlerts) return;
    final placeNow = f.placeTime(c.now);
    final outlook = f.rainOutlook(placeNow, within: Duration(minutes: r.param('within', 60)), minChance: r.param('chance', 60));
    final open = existing.values.where((m) => m.state.open && m.kind == RuleKind.rain && m.id.startsWith('rain:$place:'));
    if (outlook == null || outlook.raining) {
      for (final m in open) {
        resolve[m.id] = outlook == null ? 'No rain expected now' : 'It is raining';
      }
      return;
    }
    // Once per rain spell: nothing new within 3 hours of the last one.
    final recent = existing.values.any((m) => m.kind == RuleKind.rain && m.id.startsWith('rain:$place:') && c.now.difference(m.createdAt) < const Duration(hours: 3));
    if (recent) return;
    final mm = outlook.amountMm >= 0.1 ? ', about ${outlook.amountMm.toStringAsFixed(1)} mm' : '';
    want(PlannedMessage(
      key: 'rain:$place:${DateFormat('yyyyMMddHH').format(outlook.start)}',
      rule: r,
      dueAt: c.now,
      until: c.now.add(const Duration(hours: 2)),
      title: r.title,
      body: '${c.placeName ?? 'Your place'}: ${outlook.chance} % from about ${_clock.format(outlook.start)}$mm',
      action: const {'open': 'weather'},
    ));
  }

  static void _offline(ReminderRule r, CompanionContext c, Map<String, AppMessage> existing, void Function(PlannedMessage) want, Map<String, String> resolve) {
    final after = Duration(minutes: math.max(1, r.param('after', 10)));
    final checked = c.servers.where((s) => s.online != null).toList();
    // Nothing checked yet (just started, or the background check, which
    // does not reach the servers): no news, open messages stay as they are.
    if (checked.isEmpty) return;
    final down = [for (final s in checked) if (s.online == false && (s.since == null || c.now.difference(s.since!) >= after)) s]
      ..sort((a, b) => a.id.compareTo(b.id));
    final open = existing.values.where((m) => m.state.open && m.kind == RuleKind.serverOffline).toList();
    // When no server answers at all, this device is probably offline (no
    // home Wi-Fi or Tailscale): no alarm.
    final allDown = checked.length > 1 && down.length == checked.length;
    if (down.isEmpty || allDown) {
      for (final m in open) {
        resolve[m.id] = down.isEmpty ? 'Back online' : 'No server reachable from this device';
      }
      return;
    }
    final since = down.map((s) => s.since ?? c.now).reduce((a, b) => a.isBefore(b) ? a : b);
    // Another device may have noticed it first (a little earlier or later):
    // its open message for the same servers is this one too.
    final prefix = 'offline:${down.map((s) => s.id).join(',')}:';
    final key = open.where((m) => m.id.startsWith(prefix)).firstOrNull?.id ?? '$prefix${since.millisecondsSinceEpoch ~/ 60000}';
    for (final m in open) {
      if (m.id != key) resolve[m.id] = 'Replaced by a newer message';
    }
    final names = down.map((s) => s.name).join(', ');
    want(PlannedMessage(
      key: key,
      rule: r,
      dueAt: c.now,
      until: c.now.add(const Duration(days: 7)),
      title: down.length == 1 ? '${down.single.name} is offline' : '${down.length} servers are offline',
      body: '$names · since ${_clock.format(since)}',
      action: {'servers': [for (final s in down) s.id], if (down.length == 1) 'server': down.single.id},
    ));
  }

  /// 1.8.0 (owner: "push notification for home assistant devices going
  /// offline must be introduced"): one message per device and time offline,
  /// once it has been unavailable for 'after' minutes (a short drop does
  /// not ring). Resolved when it is back; with 'back' also "... is back
  /// online". Devices in 'skip' are not watched.
  static void _homeDevices(ReminderRule r, CompanionContext c, Map<String, AppMessage> existing, void Function(PlannedMessage) want, Map<String, String> resolve) {
    // Home Assistant does not answer this device: whether the devices are
    // there is unknown; open messages stay as they are.
    if (!c.homeReachable) return;
    final after = Duration(minutes: math.max(1, r.param('after', 5)));
    final skip = {for (final x in (r.params['skip'] is List ? r.params['skip']! as List : const [])) '$x'};
    final back = r.param('back', 0) == 1;
    final byId = {for (final d in c.homeDevices) d.entityId: d};
    for (final d in c.homeDevices) {
      if (skip.contains(d.entityId) || d.available != false) continue;
      final since = d.since ?? c.now;
      if (c.now.difference(since) < after) continue;
      final day = since.year == c.now.year && since.month == c.now.month && since.day == c.now.day ? '' : ' on ${DateFormat('d MMM').format(since)}';
      want(PlannedMessage(
        // The same on every device: Home Assistant's time of the change.
        key: 'homedev:off:${d.entityId}:${since.millisecondsSinceEpoch ~/ 60000}',
        rule: r,
        dueAt: c.now,
        until: c.now.add(const Duration(days: 7)),
        title: '${d.name} is offline',
        body: 'Home Assistant has not reached it since ${_clock.format(since)}$day.',
        action: {'open': 'home', 'entity': d.entityId},
      ));
    }
    for (final m in existing.values.where((m) => m.state.open && m.kind == RuleKind.homeDevice && m.id.startsWith('homedev:off:'))) {
      // homedev:off:<entity id>:<minute> (entity ids have no colon).
      final id = m.id.split(':').elementAtOrNull(2);
      final d = id == null ? null : byId[id];
      if (d == null) {
        resolve[m.id] = 'No longer on the Home page';
      } else if (skip.contains(d.entityId)) {
        resolve[m.id] = 'No longer watched';
      } else if (d.available == true) {
        resolve[m.id] = 'Back online';
        if (back) {
          want(PlannedMessage(
            key: 'homedev:back:${d.entityId}:${c.now.millisecondsSinceEpoch ~/ 60000}',
            // News, not a reminder: never "important".
            rule: r.copyWith(important: false),
            dueAt: c.now,
            until: c.now.add(const Duration(hours: 6)),
            title: '${d.name} is back online',
            body: 'Since ${_clock.format(d.since ?? c.now)}.',
            action: {'open': 'home', 'entity': d.entityId},
          ));
        }
      }
    }
  }
}
