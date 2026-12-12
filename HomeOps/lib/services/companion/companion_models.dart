import 'dart:convert';

import 'package:flutter/foundation.dart';

/// What a reminder rule watches.
enum RuleKind {
  /// A message at set times (Good morning, Have a nice day, Dinner, Good night).
  scheduled('Message at set times'),

  /// "Have you taken your scheduled tablets?" while the dose is not logged.
  medicine('Medicine reminder'),

  /// "Take a break" every few hours within a time window.
  breaks('Take a break'),

  /// "You have unfinished tasks" (Google Tasks due today or overdue).
  tasks('Unfinished tasks'),

  /// "Your next calendar event is approaching".
  event('Calendar event'),

  /// "Rain is expected soon" at the main place.
  rain('Rain soon'),

  /// "One of your servers is offline".
  serverOffline('Server offline'),

  /// 1.8.0: "`device` is offline" (a device of the Home page that Home
  /// Assistant reports as unavailable).
  homeDevice('Home device offline'),

  /// "Your backup failed" (or did not run).
  backup('Backup failed'),

  /// External drive not connected or nearly full.
  disk('External drive');

  const RuleKind(this.label);
  final String label;

  static RuleKind? parse(String? v) => RuleKind.values.where((e) => e.name == v).firstOrNull;
}

/// A configurable rule of the personal companion.
@immutable
class ReminderRule {
  const ReminderRule({
    required this.id,
    required this.kind,
    required this.title,
    this.body = '',
    this.enabled = true,
    this.important = false,
    this.times = const [],
    this.days = const [1, 2, 3, 4, 5, 6, 7],
    this.params = const {},
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final RuleKind kind;
  final String title;
  final String body;
  final bool enabled;

  /// Important messages stay until Done or Skip and repeat.
  final bool important;

  /// Times of day "HH:mm".
  final List<String> times;

  /// Days of the week, Monday = 1 .. Sunday = 7.
  final List<int> days;

  /// Rule-specific settings (see [RuleParams]).
  final Map<String, Object?> params;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool onDay(DateTime d) => days.contains(d.weekday);

  int param(String k, int def) => params[k] is num ? (params[k]! as num).toInt() : def;
  String paramText(String k, String def) => params[k] is String ? params[k]! as String : def;
  bool paramFlag(String k, bool def) => params[k] is bool ? params[k]! as bool : def;

  ReminderRule copyWith({String? title, String? body, bool? enabled, bool? important, List<String>? times, List<int>? days, Map<String, Object?>? params}) =>
      ReminderRule(
        id: id,
        kind: kind,
        title: title ?? this.title,
        body: body ?? this.body,
        enabled: enabled ?? this.enabled,
        important: important ?? this.important,
        times: times ?? this.times,
        days: days ?? this.days,
        params: params ?? this.params,
        sortOrder: sortOrder,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'kind': kind.name,
        'title': title,
        'body': body,
        'enabled': enabled ? 1 : 0,
        'important': important ? 1 : 0,
        'times': jsonEncode(times),
        'days': jsonEncode(days),
        'params': jsonEncode(params),
        'sort_order': sortOrder,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  static ReminderRule? fromRow(Map<String, Object?> r) {
    final kind = RuleKind.parse(r['kind'] as String?);
    if (kind == null) return null;
    List<Object?> list(Object? v) {
      try {
        final j = jsonDecode(v is String ? v : '[]');
        return j is List ? j : const [];
      } catch (_) {
        return const [];
      }
    }

    Map<String, Object?> map(Object? v) {
      try {
        final j = jsonDecode(v is String ? v : '{}');
        return j is Map ? j.cast<String, Object?>() : const {};
      } catch (_) {
        return const {};
      }
    }

    return ReminderRule(
      id: r['id']! as String,
      kind: kind,
      title: r['title']! as String,
      body: (r['body'] as String?) ?? '',
      enabled: (r['enabled'] as int? ?? 1) == 1,
      important: (r['important'] as int? ?? 0) == 1,
      times: [for (final t in list(r['times'])) if (t is String && isTime(t)) t],
      days: [for (final d in list(r['days'])) if (d is int && d >= 1 && d <= 7) d],
      params: map(r['params']),
      sortOrder: (r['sort_order'] as int?) ?? 0,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
    );
  }

  static bool isTime(String t) {
    final m = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(t);
    return m != null && int.parse(m[1]!) < 24 && int.parse(m[2]!) < 60;
  }

  /// [t] ("HH:mm") on the day of [day].
  static DateTime at(DateTime day, String t) {
    final p = t.split(':');
    return DateTime(day.year, day.month, day.day, int.parse(p[0]), int.parse(p[1]));
  }
}

/// What happened to a message.
enum MessageState {
  /// Shown and waiting for the user (important ones repeat).
  active,

  /// Snoozed until [AppMessage.snoozeUntil].
  snoozed,
  done,
  skipped,

  /// Closed (not important) or seen.
  dismissed,

  /// The reason went away by itself (dose logged, server back online, rain
  /// passed) or the time is over.
  resolved;

  static MessageState parse(String? v) => MessageState.values.firstWhere((e) => e.name == v, orElse: () => MessageState.dismissed);

  bool get open => this == active || this == snoozed;
}

/// One message of the companion. [id] is its key, so the same message is
/// never created twice.
@immutable
class AppMessage {
  const AppMessage({
    required this.id,
    this.ruleId,
    required this.kind,
    required this.title,
    this.body = '',
    this.important = false,
    required this.dueAt,
    required this.state,
    this.stateAt,
    this.snoozeUntil,
    this.action = const {},
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String? ruleId;
  final RuleKind kind;
  final String title;
  final String body;
  final bool important;
  final DateTime dueAt;
  final MessageState state;
  final DateTime? stateAt;
  final DateTime? snoozeUntil;

  /// What a tap opens or runs: `{"open": "weather"}`, `{"scene": "good-night"}`,
  /// `{"server": id}`, plus bookkeeping such as `{"servers": [...]}`.
  final Map<String, Object?> action;
  final DateTime createdAt;
  final DateTime updatedAt;

  AppMessage copyWith({String? title, String? body, MessageState? state, DateTime? stateAt, DateTime? snoozeUntil, bool clearSnooze = false, Map<String, Object?>? action}) =>
      AppMessage(
        id: id,
        ruleId: ruleId,
        kind: kind,
        title: title ?? this.title,
        body: body ?? this.body,
        important: important,
        dueAt: dueAt,
        state: state ?? this.state,
        stateAt: stateAt ?? this.stateAt,
        snoozeUntil: clearSnooze ? null : (snoozeUntil ?? this.snoozeUntil),
        action: action ?? this.action,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'rule_id': ruleId,
        'kind': kind.name,
        'title': title,
        'body': body,
        'important': important ? 1 : 0,
        'due_at': dueAt.millisecondsSinceEpoch,
        'state': state.name,
        'state_at': stateAt?.millisecondsSinceEpoch,
        'snooze_until': snoozeUntil?.millisecondsSinceEpoch,
        'action': action.isEmpty ? null : jsonEncode(action),
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  static AppMessage? fromRow(Map<String, Object?> r) {
    final kind = RuleKind.parse(r['kind'] as String?);
    if (kind == null) return null;
    DateTime? t(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
    Map<String, Object?> action = const {};
    try {
      final j = r['action'] is String ? jsonDecode(r['action']! as String) : null;
      if (j is Map) action = j.cast<String, Object?>();
    } catch (_) {}
    return AppMessage(
      id: r['id']! as String,
      ruleId: r['rule_id'] as String?,
      kind: kind,
      title: r['title']! as String,
      body: (r['body'] as String?) ?? '',
      important: (r['important'] as int? ?? 0) == 1,
      dueAt: t(r['due_at'])!,
      state: MessageState.parse(r['state'] as String?),
      stateAt: t(r['state_at']),
      snoozeUntil: t(r['snooze_until']),
      action: action,
      createdAt: t(r['created_at'])!,
      updatedAt: t(r['updated_at'])!,
    );
  }

  /// Stable 31-bit number for the system notification of this message.
  int get notificationId => notificationIdFor(id);

  static int notificationIdFor(String key) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(key)) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return (h & 0x7fffffff) | 1;
  }
}

/// Quiet hours: ordinary messages wait until the end.
@immutable
class QuietHours {
  const QuietHours({this.enabled = true, this.start = '23:00', this.end = '07:00'});
  final bool enabled;
  final String start;
  final String end;

  bool contains(DateTime t) {
    if (!enabled) return false;
    final m = t.hour * 60 + t.minute;
    int mins(String s) => int.parse(s.substring(0, 2)) * 60 + int.parse(s.substring(3, 5));
    final a = mins(start), b = mins(end);
    if (a == b) return false;
    return a < b ? (m >= a && m < b) : (m >= a || m < b);
  }

  /// The first moment at or after [t] outside the quiet hours.
  DateTime endAfter(DateTime t) {
    if (!contains(t)) return t;
    var e = ReminderRule.at(t, end);
    if (!e.isAfter(t)) e = e.add(const Duration(days: 1));
    return e;
  }
}
