import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/app_log.dart';
import '../../data/database.dart';
import '../../data/repositories.dart';
import '../companion/companion_engine.dart';
import '../sync/google_auth.dart';

/// What the Calendar and Tasks connection looks like on this device.
@immutable
class GoogleDataStatus {
  const GoogleDataStatus({
    this.available = false,
    this.signedIn = false,
    this.calendar = false,
    this.tasks = false,
    this.off = false,
    this.busy = false,
    this.lastRead,
    this.error,
  });

  /// This build has a Google client.
  final bool available;
  final bool signedIn;

  /// Google granted read access to Calendar events / Tasks.
  final bool calendar;
  final bool tasks;

  /// The user stopped using them on this device.
  final bool off;
  final bool busy;
  final DateTime? lastRead;
  final String? error;

  bool get connected => (calendar || tasks) && !off;

  GoogleDataStatus copyWith({bool? signedIn, bool? calendar, bool? tasks, bool? off, bool? busy, DateTime? lastRead, String? error, bool clearError = false}) =>
      GoogleDataStatus(
        available: available,
        signedIn: signedIn ?? this.signedIn,
        calendar: calendar ?? this.calendar,
        tasks: tasks ?? this.tasks,
        off: off ?? this.off,
        busy: busy ?? this.busy,
        lastRead: lastRead ?? this.lastRead,
        error: clearError ? null : (error ?? this.error),
      );
}

class GoogleDataException implements Exception {
  const GoogleDataException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads the next days of the primary Google Calendar and the open Google
/// Tasks, read only, for the Today card and the companion's event and task
/// reminders. The last answer is kept in `google_cache` on this device only
/// (never synced, never sent anywhere else).
class GoogleDataService {
  GoogleDataService({
    required AppDatabase db,
    required SettingsRepository settings,
    required GoogleAuth? auth,
    http.Client? client,
    DateTime Function()? clock,
    Uri? calendarBase,
    Uri? tasksBase,
  })  : _db = db,
        _settings = settings,
        _auth = auth,
        _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now,
        _calendarBase = calendarBase ?? Uri.parse('https://www.googleapis.com/calendar/v3/'),
        _tasksBase = tasksBase ?? Uri.parse('https://tasks.googleapis.com/tasks/v1/'),
        status = ValueNotifier(GoogleDataStatus(available: auth != null));

  final AppDatabase _db;
  final SettingsRepository _settings;
  final GoogleAuth? _auth;
  final http.Client _client;
  final DateTime Function() _clock;
  final Uri _calendarBase;
  final Uri _tasksBase;
  final ValueNotifier<GoogleDataStatus> status;

  static const offKey = 'google.calendarOff';
  static const _every = Duration(minutes: 15);

  /// How far ahead events are read.
  static const lookAhead = Duration(days: 3);

  Timer? _timer;
  Future<void>? _running;

  bool get calendarConnected => status.value.calendar && !status.value.off;
  bool get tasksConnected => status.value.tasks && !status.value.off;

  /// Reads the saved state; refreshes now and every 15 minutes.
  Future<void> start() async {
    await _loadState();
    _timer ??= Timer.periodic(_every, (_) => unawaited(refresh()));
    Timer(const Duration(seconds: 6), () => unawaited(refresh()));
  }

  Future<void> _loadState() async {
    final auth = _auth;
    final cached = _cachedAt();
    if (auth == null) {
      status.value = status.value.copyWith(lastRead: cached);
      return;
    }
    final scopes = await auth.grantedScopes();
    status.value = status.value.copyWith(
      signedIn: await auth.isSignedIn,
      calendar: scopes.contains(GoogleAuth.calendarScope),
      tasks: scopes.contains(GoogleAuth.tasksScope),
      off: _settings.all()[offKey] == '1',
      lastRead: cached,
    );
  }

  DateTime? _cachedAt() {
    final r = _db.db.select("SELECT MAX(fetched_at) AS t FROM google_cache WHERE key IN ('calendar', 'tasks')");
    final t = r.isEmpty ? null : r.first['t'];
    return t is int ? DateTime.fromMillisecondsSinceEpoch(t) : null;
  }

  /// Back in the foreground: read again when the last answer is old.
  void onResume() {
    final last = status.value.lastRead;
    if (last == null || _clock().difference(last) > const Duration(minutes: 5)) unawaited(refresh());
  }

  /// Opens the browser to allow reading Calendar and Tasks (same Google
  /// account as sync), then reads them.
  Future<void> connect() async {
    final auth = _auth;
    if (auth == null) return;
    status.value = status.value.copyWith(busy: true, clearError: true);
    try {
      final current = await auth.isSignedIn ? await auth.email : null;
      await auth.signIn(calendar: true, expectEmail: current);
      _settings.remove(offKey);
      await _loadState();
      final s = status.value;
      if (!s.calendar && !s.tasks) {
        status.value = s.copyWith(busy: false, error: 'Google did not allow reading Calendar or Tasks. Connect again and tick both boxes.');
        return;
      }
      status.value = s.copyWith(busy: false);
      await refresh(force: true);
    } on GoogleAuthException catch (e) {
      status.value = status.value.copyWith(busy: false, error: e.message);
    } catch (e) {
      status.value = status.value.copyWith(busy: false, error: '$e');
    }
  }

  /// Stops reading Calendar and Tasks on this device and forgets what was
  /// read (the Google permission itself is removed with "Sign out").
  void stop() {
    _settings.set(offKey, '1');
    _db.db.execute("DELETE FROM google_cache WHERE key IN ('calendar', 'tasks')");
    _db.notifyChanged('google_cache');
    status.value = status.value.copyWith(off: true, clearError: true);
  }

  /// Reads Calendar and Tasks (at most every 15 minutes unless [force]).
  Future<void> refresh({bool force = false}) {
    final r = _running;
    if (r != null) return r;
    final f = _refresh(force: force);
    _running = f;
    return f.whenComplete(() => _running = null);
  }

  Future<void> _refresh({required bool force}) async {
    final auth = _auth;
    if (auth == null) return;
    await _loadState();
    final s = status.value;
    if (!s.connected || !s.signedIn) return;
    final last = s.lastRead;
    if (!force && last != null && _clock().difference(last) < const Duration(minutes: 14)) return;
    status.value = s.copyWith(busy: true);
    final errors = <String>[];
    if (s.calendar) {
      try {
        final events = await _readEvents(auth);
        _save('calendar', {'events': [for (final e in events) _eventJson(e)]});
      } catch (e) {
        errors.add(_message(e, 'Calendar'));
      }
    }
    if (s.tasks) {
      try {
        final tasks = await _readTasks(auth);
        _save('tasks', {'tasks': [for (final t in tasks) _taskJson(t)]});
      } catch (e) {
        errors.add(_message(e, 'Tasks'));
      }
    }
    status.value = status.value.copyWith(busy: false, lastRead: _cachedAt(), error: errors.isEmpty ? null : errors.join(' '), clearError: errors.isEmpty);
    if (errors.isNotEmpty) log.w('google', errors.join(' '));
  }

  String _message(Object e, String what) => e is GoogleDataException || e is GoogleAuthException ? '$e' : '$what could not be read: $e';

  void _save(String key, Map<String, Object?> data) {
    _db.db.execute('INSERT OR REPLACE INTO google_cache (key, fetched_at, data) VALUES (?, ?, ?)', [key, _clock().millisecondsSinceEpoch, jsonEncode(data)]);
    _db.notifyChanged('google_cache');
  }

  Map<String, Object?>? _load(String key) {
    final r = _db.db.select('SELECT data FROM google_cache WHERE key = ?', [key]);
    if (r.isEmpty) return null;
    try {
      return (jsonDecode(r.first['data'] as String) as Map).cast<String, Object?>();
    } catch (_) {
      return null;
    }
  }

  /// Events from the last read (empty when not connected).
  List<CalendarEvent> events() {
    if (!calendarConnected) return const [];
    final j = _load('calendar');
    final list = j?['events'];
    if (list is! List) return const [];
    return [
      for (final e in list.whereType<Map>())
        if (e['id'] is String && e['start'] is int)
          CalendarEvent(
            id: e['id']! as String,
            title: '${e['title'] ?? ''}',
            start: DateTime.fromMillisecondsSinceEpoch(e['start']! as int),
            end: e['end'] is int ? DateTime.fromMillisecondsSinceEpoch(e['end']! as int) : null,
            allDay: e['allDay'] == true,
          ),
    ];
  }

  /// Open tasks from the last read (empty when not connected).
  List<TaskItem> openTasks() {
    if (!tasksConnected) return const [];
    final j = _load('tasks');
    final list = j?['tasks'];
    if (list is! List) return const [];
    return [
      for (final t in list.whereType<Map>())
        if (t['id'] is String) TaskItem(id: t['id']! as String, title: '${t['title'] ?? ''}', due: t['due'] is int ? DateTime.fromMillisecondsSinceEpoch(t['due']! as int) : null),
    ];
  }

  /// The next event that has not started yet (or is going on now).
  CalendarEvent? nextEvent() {
    final now = _clock();
    final list = events().where((e) => !e.allDay && (e.end ?? e.start).isAfter(now)).toList()..sort((a, b) => a.start.compareTo(b.start));
    return list.firstOrNull;
  }

  static Map<String, Object?> _eventJson(CalendarEvent e) => {
        'id': e.id,
        'title': e.title,
        'start': e.start.millisecondsSinceEpoch,
        if (e.end != null) 'end': e.end!.millisecondsSinceEpoch,
        if (e.allDay) 'allDay': true,
      };

  static Map<String, Object?> _taskJson(TaskItem t) => {'id': t.id, 'title': t.title, if (t.due != null) 'due': t.due!.millisecondsSinceEpoch};

  Future<Map<String, Object?>> _get(GoogleAuth auth, Uri url, String what) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = await auth.accessToken(forceRefresh: attempt > 0);
      http.Response r;
      try {
        r = await _client.get(url, headers: {'Authorization': 'Bearer $token', 'Accept': 'application/json'}).timeout(const Duration(seconds: 25));
      } on TimeoutException {
        throw GoogleDataException('$what: Google did not answer in time.');
      } catch (e) {
        throw GoogleDataException('$what: Google could not be reached ($e).');
      }
      if (r.statusCode == 401 && attempt == 0) continue;
      Map<String, Object?> j;
      try {
        j = (jsonDecode(r.body) as Map).cast<String, Object?>();
      } catch (_) {
        throw GoogleDataException('$what: unexpected answer from Google (${r.statusCode}).');
      }
      if (r.statusCode == 200) return j;
      throw GoogleDataException(explain(what, r.statusCode, j));
    }
    throw GoogleDataException('$what: Google refused the sign-in. Connect again.');
  }

  /// A plain-language reason for a Google API error answer.
  @visibleForTesting
  static String explain(String what, int status, Map<String, Object?> body) {
    final err = body['error'];
    final reasons = <String>[];
    var message = '';
    if (err is Map) {
      message = '${err['message'] ?? ''}';
      final details = err['errors'];
      if (details is List) {
        for (final d in details.whereType<Map>()) {
          reasons.add('${d['reason'] ?? ''}');
        }
      }
      final det2 = err['details'];
      if (det2 is List) {
        for (final d in det2.whereType<Map>()) {
          if (d['reason'] != null) reasons.add('${d['reason']}');
        }
      }
    }
    final api = what == 'Calendar' ? 'Google Calendar API' : 'Google Tasks API';
    if (reasons.any((r) => r == 'accessNotConfigured' || r == 'SERVICE_DISABLED') || message.contains('has not been used') || message.contains('is disabled')) {
      return '$what: the $api is not turned on in your Google Cloud project. Turn it on (see the setup guide), wait a few minutes and try again.';
    }
    if (status == 403 && (reasons.contains('insufficientPermissions') || reasons.contains('ACCESS_TOKEN_SCOPE_INSUFFICIENT') || message.contains('insufficient'))) {
      return '$what: HomeOps may not read it. Press "Connect" again and tick the box for $what.';
    }
    if (status == 429 || reasons.contains('rateLimitExceeded')) return '$what: Google asks to wait (too many requests). HomeOps tries again later.';
    return '$what: Google answered $status${message.isEmpty ? '' : ' ($message)'}.';
  }

  Future<List<CalendarEvent>> _readEvents(GoogleAuth auth) async {
    final now = _clock();
    final url = _calendarBase.resolve('calendars/primary/events').replace(queryParameters: {
      'timeMin': now.subtract(const Duration(hours: 1)).toUtc().toIso8601String(),
      'timeMax': now.add(lookAhead).toUtc().toIso8601String(),
      'singleEvents': 'true',
      'orderBy': 'startTime',
      'maxResults': '100',
      'fields': 'items(id,summary,start,end,status)',
    });
    return parseEvents(await _get(auth, url, 'Calendar'));
  }

  /// Events of a Calendar API answer (cancelled ones left out).
  @visibleForTesting
  static List<CalendarEvent> parseEvents(Map<String, Object?> j) {
    final items = j['items'];
    if (items is! List) return const [];
    final out = <CalendarEvent>[];
    for (final i in items.whereType<Map>()) {
      if (i['status'] == 'cancelled') continue;
      final id = i['id'];
      final start = _when(i['start']);
      if (id is! String || start == null) continue;
      final end = _when(i['end']);
      out.add(CalendarEvent(
        id: id,
        title: '${i['summary'] ?? '(no title)'}',
        start: start.$1,
        end: end?.$1,
        allDay: start.$2,
      ));
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// (time, all-day) of a Calendar `start` / `end` object.
  static (DateTime, bool)? _when(Object? o) {
    if (o is! Map) return null;
    final dt = o['dateTime'];
    if (dt is String) {
      final t = DateTime.tryParse(dt);
      return t == null ? null : (t.toLocal(), false);
    }
    final d = o['date'];
    if (d is String) {
      final t = DateTime.tryParse(d);
      return t == null ? null : (DateTime(t.year, t.month, t.day), true);
    }
    return null;
  }

  Future<List<TaskItem>> _readTasks(GoogleAuth auth) async {
    final lists = await _get(auth, _tasksBase.resolve('users/@me/lists').replace(queryParameters: {'maxResults': '20', 'fields': 'items(id,title)'}), 'Tasks');
    final out = <TaskItem>[];
    final items = lists['items'];
    if (items is! List) return out;
    for (final l in items.whereType<Map>().take(20)) {
      final id = l['id'];
      if (id is! String) continue;
      final url = _tasksBase.resolve('lists/${Uri.encodeComponent(id)}/tasks').replace(queryParameters: {
        'showCompleted': 'false',
        'showHidden': 'false',
        'maxResults': '100',
        'fields': 'items(id,title,due,status)',
      });
      out.addAll(parseTasks(await _get(auth, url, 'Tasks')));
    }
    return out;
  }

  /// Open tasks of a Tasks API answer. Google keeps only the day of a due
  /// date (the time part is always midnight UTC), so it becomes a local day.
  @visibleForTesting
  static List<TaskItem> parseTasks(Map<String, Object?> j) {
    final items = j['items'];
    if (items is! List) return const [];
    return [
      for (final t in items.whereType<Map>())
        if (t['id'] is String && t['status'] != 'completed' && '${t['title'] ?? ''}'.trim().isNotEmpty)
          TaskItem(id: t['id']! as String, title: '${t['title']}'.trim(), due: _day(t['due'])),
    ];
  }

  static DateTime? _day(Object? o) {
    if (o is! String || o.length < 10) return null;
    final t = DateTime.tryParse(o.substring(0, 10));
    return t == null ? null : DateTime(t.year, t.month, t.day);
  }

  void dispose() {
    _timer?.cancel();
    status.dispose();
  }
}
