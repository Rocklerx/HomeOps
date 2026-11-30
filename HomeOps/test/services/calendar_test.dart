import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/companion/companion_engine.dart';
import 'package:homeops/services/google/google_data.dart';
import 'package:homeops/services/sync/google_auth.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 1.5.0: the Calendar page reads a month at a time and adds, changes and
/// deletes events in Google Calendar (a stand-in Calendar API here).
void main() {
  final now = DateTime(2026, 12, 1, 9, 0);

  group('events', () {
    test('which days an event is on', () {
      final timed = CalendarEvent(id: 'a', title: 'Call', start: DateTime(2026, 12, 1, 23), end: DateTime(2026, 12, 2, 1));
      expect(timed.onDay(DateTime(2026, 12, 1)), isTrue);
      expect(timed.onDay(DateTime(2026, 12, 2)), isTrue);
      expect(timed.onDay(DateTime(2026, 12, 3)), isFalse);
      // All day 1-3 December: Google's end is the 4th.
      final trip = CalendarEvent(id: 'b', title: 'Trip', start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 4), allDay: true);
      expect([for (var d = 30; d <= 35; d++) trip.onDay(DateTime(2026, 11, d))], [false, true, true, true, false, false]);
      final untilMidnight = CalendarEvent(id: 'c', title: 'Late', start: DateTime(2026, 12, 1, 22), end: DateTime(2026, 12, 2));
      expect(untilMidnight.onDay(DateTime(2026, 12, 2)), isFalse);
      final point = CalendarEvent(id: 'd', title: 'Reminder', start: DateTime(2026, 12, 2));
      expect(point.onDay(DateTime(2026, 12, 2)), isTrue);
      expect(point.onDay(DateTime(2026, 12, 1)), isFalse);
    });

    test('the API body: timed in UTC, all-day with the day after as end, PATCH clears the other form', () {
      final timed = GoogleDataService.eventBody(EventDraft(title: ' Dentist ', start: DateTime(2026, 12, 3, 10), end: DateTime(2026, 12, 3, 10, 30), location: 'Clinic'));
      expect(timed['summary'], 'Dentist');
      expect(timed['location'], 'Clinic');
      expect((timed['start']! as Map)['dateTime'], DateTime(2026, 12, 3, 10).toUtc().toIso8601String());
      expect((timed['start']! as Map).containsKey('date'), isFalse);
      final allDay = GoogleDataService.eventBody(EventDraft(title: 'Holiday', start: DateTime(2026, 12, 24), end: DateTime(2026, 12, 26), allDay: true), patch: true);
      expect(allDay['start'], {'date': '2026-12-24', 'dateTime': null, 'timeZone': null});
      expect(allDay['end'], {'date': '2026-12-27', 'dateTime': null, 'timeZone': null});
      // The editor shows an all-day event's last day.
      final back = EventDraft.of(CalendarEvent(id: 'x', title: 'Holiday', start: DateTime(2026, 12, 24), end: DateTime(2026, 12, 27), allDay: true));
      expect(back.lastDay, DateTime(2026, 12, 26));
      expect(EventDraft(title: '  ', start: _t0, end: _t1).problem, isNotNull);
      expect(EventDraft(title: 'x', start: _t1, end: _t0).problem, contains('end'));
      expect(EventDraft(title: 'x', start: _t0, end: _t1).problem, isNull);
    });

    test('a change Google refuses is explained', () {
      final scope = {'error': {'message': 'Request had insufficient authentication scopes.', 'details': [{'reason': 'ACCESS_TOKEN_SCOPE_INSUFFICIENT'}]}};
      expect(GoogleDataService.explain('Calendar', 403, scope, write: true), GoogleDataService.writeHint);
      expect(GoogleDataService.explain('Calendar', 404, const {}, write: true), contains('no longer in your calendar'));
    });
  });

  group('with the Calendar API', () {
    late AppDatabase db;
    late MemorySecretStore secrets;
    late List<http.Request> requests;
    late Map<String, Map<String, Object?>> store;
    late GoogleDataService g;
    var nextId = 0;

    setUp(() async {
      db = AppDatabase.inMemory();
      secrets = MemorySecretStore();
      requests = [];
      nextId = 0;
      store = {
        'e1': {'id': 'e1', 'summary': 'Call', 'start': {'dateTime': '2026-12-01T09:45:00Z'}, 'end': {'dateTime': '2026-12-01T10:00:00Z'}},
        'e2': {'id': 'e2', 'summary': 'Trip', 'start': {'date': '2026-12-20'}, 'end': {'date': '2026-12-23'}, 'location': 'Goa'},
        'e3': {'id': 'e3_20261205', 'summary': 'Yoga', 'recurringEventId': 'e3', 'start': {'dateTime': '2026-12-05T01:30:00Z'}, 'end': {'dateTime': '2026-12-05T02:30:00Z'}},
      };
      await secrets.write(GoogleAuth.refreshKey, 'rt');
      await secrets.write(GoogleAuth.emailKey, 'owner@example.com');
      await secrets.write(GoogleAuth.scopesKey, 'openid email ${GoogleAuth.driveScope} ${GoogleAuth.calendarWriteScope} ${GoogleAuth.tasksScope}');
      final client = MockClient((r) async {
        requests.add(r);
        if (r.url.host == 'oauth2.googleapis.com') return http.Response(jsonEncode({'access_token': 'at', 'expires_in': 3600}), 200);
        expect(r.headers['Authorization'], 'Bearer at');
        final path = r.url.path;
        if (path.endsWith('/calendars/primary/events')) {
          if (r.method == 'POST') {
            final body = (jsonDecode(r.body) as Map).cast<String, Object?>();
            final id = 'new${nextId++}';
            store[id] = {...body, 'id': id};
            return http.Response(jsonEncode(store[id]), 200);
          }
          final from = DateTime.parse(r.url.queryParameters['timeMin']!);
          final to = DateTime.parse(r.url.queryParameters['timeMax']!);
          final items = [
            for (final e in store.values)
              if (GoogleDataService.parseEvent(e) case final ev? when ev.start.isBefore(to) && (ev.end ?? ev.start).isAfter(from)) e,
          ];
          return http.Response(jsonEncode({'items': items}), 200);
        }
        final m = RegExp(r'/calendars/primary/events/(.+)$').firstMatch(path);
        if (m != null) {
          final id = Uri.decodeComponent(m[1]!);
          final key = store.keys.where((k) => store[k]!['id'] == id).firstOrNull;
          if (key == null) return http.Response(jsonEncode({'error': {'message': 'Not Found'}}), r.method == 'DELETE' ? 410 : 404);
          if (r.method == 'DELETE') {
            store.remove(key);
            return http.Response('', 204);
          }
          if (r.method == 'PATCH') {
            final body = (jsonDecode(r.body) as Map).cast<String, Object?>();
            final cur = {...store[key]!};
            for (final e in body.entries) {
              if (e.value is Map) {
                final merged = {...?(cur[e.key] as Map?)?.cast<String, Object?>(), ...(e.value! as Map).cast<String, Object?>()}..removeWhere((_, v) => v == null);
                cur[e.key] = merged;
              } else {
                cur[e.key] = e.value;
              }
            }
            store[key] = cur;
            return http.Response(jsonEncode(cur), 200);
          }
        }
        if (path.endsWith('/users/@me/lists')) return http.Response(jsonEncode({'items': []}), 200);
        return http.Response('{}', 404);
      });
      final auth = GoogleAuth(config: GoogleOAuthConfig(clientId: 'id', clientSecret: 's'), secrets: secrets, client: client);
      g = GoogleDataService(db: db, settings: SettingsRepository(db), auth: auth, client: client, clock: () => now);
      await g.refresh(force: true);
    });

    tearDown(() {
      g.dispose();
      db.close();
    });

    test('a month is read once (with the days around it) and kept on the device', () async {
      expect(g.calendarWritable, isTrue);
      final dec = DateTime(2026, 12);
      expect(g.cachedMonth(dec), isEmpty);
      final list = await g.loadMonth(dec);
      expect(list.map((e) => e.title), ['Call', 'Yoga', 'Trip']);
      final read = requests.lastWhere((r) => r.url.path.endsWith('/events'));
      expect(read.url.queryParameters['timeMin'], DateTime(2026, 11, 24).toUtc().toIso8601String());
      expect(read.url.queryParameters['timeMax'], DateTime(2027, 1, 8).toUtc().toIso8601String());
      expect(g.cachedMonth(dec).firstWhere((e) => e.title == 'Trip').location, 'Goa');
      expect(g.cachedMonth(dec).firstWhere((e) => e.title == 'Yoga').recurring, isTrue);
      final n = requests.length;
      await g.loadMonth(dec);
      expect(requests.length, n, reason: 'read again only after 5 minutes');
      // "Stop using" forgets the month pages too.
      g.stop();
      expect(db.db.select("SELECT key FROM google_cache WHERE key LIKE 'calendar:%'"), isEmpty);
    });

    test('add, change and delete go to Google and the kept month is read again', () async {
      final dec = DateTime(2026, 12);
      await g.loadMonth(dec);
      final made = await g.createEvent(EventDraft(title: 'Dentist', start: DateTime(2026, 12, 10, 10), end: DateTime(2026, 12, 10, 11), description: 'Bring the card'));
      final post = requests.firstWhere((r) => r.method == 'POST' && r.url.path.endsWith('/events'));
      final body = jsonDecode(post.body) as Map;
      expect(body['summary'], 'Dentist');
      expect(body['description'], 'Bring the card');
      expect(made.title, 'Dentist');
      expect(g.cachedMonth(dec).map((e) => e.title), contains('Dentist'), reason: 'the month page was read again');

      // All day now: PATCH sends only the shown fields and clears dateTime.
      final changed = await g.updateEvent(made, EventDraft(title: 'Dentist', start: DateTime(2026, 12, 11), end: DateTime(2026, 12, 11), allDay: true));
      final patch = requests.lastWhere((r) => r.method == 'PATCH');
      expect((jsonDecode(patch.body) as Map)['start'], {'date': '2026-12-11', 'dateTime': null, 'timeZone': null});
      expect(changed.allDay, isTrue);
      expect(changed.start, DateTime(2026, 12, 11));

      await g.deleteEvent(changed);
      expect(requests.where((r) => r.method == 'DELETE'), hasLength(1));
      expect(g.cachedMonth(dec).map((e) => e.title), isNot(contains('Dentist')));
      // Deleting it again (already gone: 410) is not an error.
      await g.deleteEvent(changed);
      expect(requests.where((r) => r.method == 'DELETE'), hasLength(2));
    });

    test('an older read-only sign-in may read but not change', () async {
      await secrets.write(GoogleAuth.scopesKey, 'openid email ${GoogleAuth.driveScope} ${GoogleAuth.calendarScope}');
      await g.refresh(force: true);
      expect(g.calendarConnected, isTrue);
      expect(g.calendarWritable, isFalse);
      await expectLater(g.createEvent(EventDraft(title: 'x', start: _t0, end: _t1)), throwsA(isA<GoogleDataException>().having((e) => e.message, 'message', GoogleDataService.writeHint)));
      expect(requests.where((r) => r.method != 'GET' && r.url.host != 'oauth2.googleapis.com'), isEmpty);
    });
  });
}

final _t0 = DateTime(2026, 12, 3, 10);
final _t1 = DateTime(2026, 12, 3, 11);
