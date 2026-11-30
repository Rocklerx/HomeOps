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
    this.calendarWrite = false,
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

  /// Google also allowed adding and changing events (1.5.0 sign-ins).
  final bool calendarWrite;

  /// The user stopped using them on this device.
  final bool off;
  final bool busy;
  final DateTime? lastRead;
  final String? error;

  bool get connected => (calendar || tasks) && !off;

  GoogleDataStatus copyWith({bool? signedIn, bool? calendar, bool? calendarWrite, bool? tasks, bool? off, bool? busy, DateTime? lastRead, String? error, bool clearError = false}) =>
      GoogleDataStatus(
        available: available,
        signedIn: signedIn ?? this.signedIn,
        calendar: calendar ?? this.calendar,
        calendarWrite: calendarWrite ?? this.calendarWrite,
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

/// A new or changed event as the Calendar page's editor makes it (1.5.0).
@immutable
class EventDraft {
  const EventDraft({required this.title, required this.start, required this.end, this.allDay = false, this.location = '', this.description = ''});

  /// The editor's form of [e]: all-day events show their last day as the end.
  factory EventDraft.of(CalendarEvent e) {
    final end = e.end;
    return EventDraft(
      title: e.title,
      start: e.start,
      end: e.allDay
          ? (end == null ? e.start : DateTime(end.year, end.month, end.day - 1))
          : (end ?? e.start.add(const Duration(hours: 1))),
      allDay: e.allDay,
      location: e.location,
      description: e.description,
    );
  }

  final String title;
  final DateTime start;

  /// Timed: when it ends. All-day: the last day (see [lastDay]).
  final DateTime end;
  final bool allDay;
  final String location;
  final String description;

  /// All-day: the last day, never before the first.
  DateTime get lastDay {
    final first = DateTime(start.year, start.month, start.day);
    final last = DateTime(end.year, end.month, end.day);
    return last.isBefore(first) ? first : last;
  }

  /// Why it cannot be saved, in plain words (null: it can).
  String? get problem {
    if (title.trim().isEmpty) return 'Give the event a title.';
    if (title.length > 500) return 'The title is too long.';
    if (!allDay && !end.isAfter(start)) return 'The end must be after the start.';
    return null;
  }

  EventDraft copyWith({String? title, DateTime? start, DateTime? end, bool? allDay, String? location, String? description}) => EventDraft(
        title: title ?? this.title,
        start: start ?? this.start,
        end: end ?? this.end,
        allDay: allDay ?? this.allDay,
        location: location ?? this.location,
        description: description ?? this.description,
      );
}

/// Reads the next days of the primary Google Calendar and the open Google
/// Tasks for the Today card and the companion's event and task reminders,
/// and (1.5.0) a month at a time for the Calendar page, where events can be
/// added, changed and deleted (straight in Google Calendar, so every device
/// and Google's own apps see them). What was read is kept in `google_cache`
/// on this device only (never synced, never sent anywhere else).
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

  /// Events can be added and changed from HomeOps (1.5.0 sign-in).
  bool get calendarWritable => status.value.calendarWrite && calendarConnected;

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
    final write = scopes.contains(GoogleAuth.calendarWriteScope);
    status.value = status.value.copyWith(
      signedIn: await auth.isSignedIn,
      calendar: write || scopes.contains(GoogleAuth.calendarScope),
      calendarWrite: write,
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
    _db.db.execute("DELETE FROM google_cache WHERE key IN ('calendar', 'tasks') OR key LIKE 'calendar:%'");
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
    return _eventsOf(_load('calendar'));
  }

  static List<CalendarEvent> _eventsOf(Map<String, Object?>? j) {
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
            location: '${e['location'] ?? ''}',
            description: '${e['description'] ?? ''}',
            recurring: e['recurring'] == true,
          ),
    ];
  }

  // ---- The Calendar page (1.5.0): a month at a time, and changes ----

  /// The days a month page shows: from a week before the 1st to a week
  /// after the last day (the grid's days of the months around it).
  static (DateTime, DateTime) monthRange(DateTime month) =>
      (DateTime(month.year, month.month, 1 - 7), DateTime(month.year, month.month + 1, 1 + 7));

  static String _monthKey(DateTime month) => 'calendar:${month.year}-${month.month.toString().padLeft(2, '0')}';

  /// The events of [month]'s page from the last read on this device.
  List<CalendarEvent> cachedMonth(DateTime month) => calendarConnected ? _eventsOf(_load(_monthKey(month))) : const [];

  /// When [month] was last read (null: never on this device).
  DateTime? monthReadAt(DateTime month) {
    final r = _db.db.select('SELECT fetched_at FROM google_cache WHERE key = ?', [_monthKey(month)]);
    final t = r.isEmpty ? null : r.first['fetched_at'];
    return t is int ? DateTime.fromMillisecondsSinceEpoch(t) : null;
  }

  /// Reads [month]'s page from Google (unless read in the last 5 minutes
  /// and not [force]) and keeps it on this device. Throws
  /// [GoogleDataException] / [GoogleAuthException] with a plain reason.
  Future<List<CalendarEvent>> loadMonth(DateTime month, {bool force = false}) async {
    final auth = _auth;
    if (auth == null || !calendarConnected) return const [];
    final last = monthReadAt(month);
    if (!force && last != null && _clock().difference(last) < const Duration(minutes: 5)) return cachedMonth(month);
    final (from, to) = monthRange(month);
    final events = await _readRange(auth, from, to);
    final now = _clock();
    _db.db.execute("DELETE FROM google_cache WHERE key LIKE 'calendar:%' AND fetched_at < ?", [now.subtract(const Duration(days: 30)).millisecondsSinceEpoch]);
    _save(_monthKey(month), {'events': [for (final e in events) _eventJson(e)]});
    return events;
  }

  Future<List<CalendarEvent>> _readRange(GoogleAuth auth, DateTime from, DateTime to) async {
    final out = <CalendarEvent>[];
    String? page;
    for (var n = 0; n < 5; n++) {
      final url = _calendarBase.resolve('calendars/primary/events').replace(queryParameters: {
        'timeMin': from.toUtc().toIso8601String(),
        'timeMax': to.toUtc().toIso8601String(),
        'singleEvents': 'true',
        'orderBy': 'startTime',
        'maxResults': '250',
        'fields': 'items($_eventFields),nextPageToken',
        'pageToken': ?page,
      });
      final j = await _get(auth, url, 'Calendar');
      out.addAll(parseEvents(j));
      page = j['nextPageToken'] is String ? j['nextPageToken']! as String : null;
      if (page == null) break;
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  static const _eventFields = 'id,summary,description,location,start,end,status,recurringEventId';

  /// Adds an event to the primary calendar; returns it as Google saved it.
  Future<CalendarEvent> createEvent(EventDraft d) async {
    final auth = _writer();
    final j = await _send(auth, 'POST', _calendarBase.resolve('calendars/primary/events').replace(queryParameters: {'fields': _eventFields}), 'Calendar', body: eventBody(d), write: true);
    final e = parseEvent(j) ?? (throw const GoogleDataException('Calendar: unexpected answer from Google.'));
    await _afterChange([d.start]);
    return e;
  }

  /// Changes [old] (for a repeating event: this occurrence only). Only the
  /// fields HomeOps shows are sent; guests, reminders, colours and the
  /// rest stay as they are.
  Future<CalendarEvent> updateEvent(CalendarEvent old, EventDraft d) async {
    final auth = _writer();
    final j = await _send(auth, 'PATCH', _eventUrl(old.id).replace(queryParameters: {'fields': _eventFields}), 'Calendar', body: eventBody(d, patch: true), write: true);
    final e = parseEvent(j) ?? (throw const GoogleDataException('Calendar: unexpected answer from Google.'));
    await _afterChange([old.start, d.start]);
    return e;
  }

  /// Deletes [e] (for a repeating event: this occurrence only).
  Future<void> deleteEvent(CalendarEvent e) async {
    final auth = _writer();
    await _send(auth, 'DELETE', _eventUrl(e.id), 'Calendar', write: true);
    await _afterChange([e.start]);
  }

  Uri _eventUrl(String id) => _calendarBase.resolve('calendars/primary/events/${Uri.encodeComponent(id)}');

  GoogleAuth _writer() {
    final auth = _auth;
    if (auth == null || !calendarConnected) throw const GoogleDataException('Calendar: connect Google Calendar first (Settings → Accounts).');
    if (!calendarWritable) throw const GoogleDataException(writeHint);
    return auth;
  }

  /// Why a change was refused when the sign-in may only read.
  static const writeHint = 'Calendar: HomeOps may only read your calendar so far. Press "Allow changes" and tick the Calendar box.';

  /// After a change: reads again every kept month page that shows one of
  /// [days], and the next days for "Today" and the reminders.
  Future<void> _afterChange(List<DateTime> days) async {
    final keys = _db.db.select("SELECT key FROM google_cache WHERE key LIKE 'calendar:%'").map((r) => r['key'] as String).toList();
    for (final k in keys) {
      final p = k.substring('calendar:'.length).split('-');
      final y = int.tryParse(p.first);
      final m = p.length > 1 ? int.tryParse(p[1]) : null;
      if (y == null || m == null) continue;
      final month = DateTime(y, m);
      final (from, to) = monthRange(month);
      if (!days.any((d) => !d.isBefore(from) && d.isBefore(to))) continue;
      try {
        await loadMonth(month, force: true);
      } catch (e) {
        log.w('google', 'Calendar page not read again: $e');
      }
    }
    await refresh(force: true);
  }

  /// The JSON of a change (Calendar API v3). With [patch], an event that
  /// changes between all-day and timed clears the other form.
  @visibleForTesting
  static Map<String, Object?> eventBody(EventDraft d, {bool patch = false}) {
    String day(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
    Map<String, Object?> when(DateTime t, {required bool end}) {
      if (d.allDay) {
        // Google's all-day end is the day after the last day.
        final last = DateTime(t.year, t.month, t.day + (end ? 1 : 0));
        return {'date': day(last), if (patch) 'dateTime': null, if (patch) 'timeZone': null};
      }
      return {'dateTime': t.toUtc().toIso8601String(), if (patch) 'date': null};
    }

    return {
      'summary': d.title.trim(),
      'location': d.location.trim(),
      'description': d.description.trim(),
      'start': when(d.start, end: false),
      'end': when(d.allDay ? d.lastDay : d.end, end: true),
    };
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
        if (e.location.isNotEmpty) 'location': e.location,
        if (e.description.isNotEmpty) 'description': e.description,
        if (e.recurring) 'recurring': true,
      };

  static Map<String, Object?> _taskJson(TaskItem t) => {'id': t.id, 'title': t.title, if (t.due != null) 'due': t.due!.millisecondsSinceEpoch};

  Future<Map<String, Object?>> _get(GoogleAuth auth, Uri url, String what) => _send(auth, 'GET', url, what);

  /// One Calendar / Tasks API call with the sign-in's access token (once
  /// more with a fresh token when Google says it expired).
  Future<Map<String, Object?>> _send(GoogleAuth auth, String method, Uri url, String what, {Map<String, Object?>? body, bool write = false}) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = await auth.accessToken(forceRefresh: attempt > 0);
      final req = http.Request(method, url)..headers.addAll({'Authorization': 'Bearer $token', 'Accept': 'application/json'});
      if (body != null) {
        req.headers['Content-Type'] = 'application/json; charset=utf-8';
        req.body = jsonEncode(body);
      }
      http.Response r;
      try {
        r = await _client.send(req).then(http.Response.fromStream).timeout(const Duration(seconds: 25));
      } on TimeoutException {
        throw GoogleDataException('$what: Google did not answer in time.');
      } catch (e) {
        throw GoogleDataException('$what: Google could not be reached ($e).');
      }
      if (r.statusCode == 401 && attempt == 0) continue;
      // Deleted (or already gone).
      if (method == 'DELETE' && (r.statusCode == 204 || r.statusCode == 200 || r.statusCode == 410)) return const {};
      Map<String, Object?> j;
      try {
        j = (jsonDecode(r.body) as Map).cast<String, Object?>();
      } catch (_) {
        throw GoogleDataException('$what: unexpected answer from Google (${r.statusCode}).');
      }
      if (r.statusCode == 200) return j;
      throw GoogleDataException(explain(what, r.statusCode, j, write: write));
    }
    throw GoogleDataException('$what: Google refused the sign-in. Connect again.');
  }

  /// A plain-language reason for a Google API error answer ([write]: when
  /// adding, changing or deleting).
  @visibleForTesting
  static String explain(String what, int status, Map<String, Object?> body, {bool write = false}) {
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
      return write ? writeHint : '$what: HomeOps may not read it. Press "Connect" again and tick the box for $what.';
    }
    if (write && status == 404) return '$what: this event is no longer in your calendar.';
    if (write && status == 400) return '$what: Google did not accept the event${message.isEmpty ? '' : ' ($message)'}.';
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
      'fields': 'items($_eventFields)',
    });
    return parseEvents(await _get(auth, url, 'Calendar'));
  }

  /// Events of a Calendar API answer (cancelled ones left out).
  @visibleForTesting
  static List<CalendarEvent> parseEvents(Map<String, Object?> j) {
    final items = j['items'];
    if (items is! List) return const [];
    final out = [
      for (final i in items.whereType<Map>())
        if (i['status'] != 'cancelled') ?parseEvent(i.cast<String, Object?>()),
    ]..sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// One event of the Calendar API (null when it has no id or start).
  @visibleForTesting
  static CalendarEvent? parseEvent(Map<String, Object?> i) {
    final id = i['id'];
    final start = _when(i['start']);
    if (id is! String || start == null) return null;
    final end = _when(i['end']);
    return CalendarEvent(
      id: id,
      title: '${i['summary'] ?? '(no title)'}',
      start: start.$1,
      end: end?.$1,
      allDay: start.$2,
      location: '${i['location'] ?? ''}',
      description: '${i['description'] ?? ''}',
      recurring: i['recurringEventId'] is String,
    );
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
