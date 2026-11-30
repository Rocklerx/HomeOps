import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/google/google_data.dart';
import 'package:homeops/services/sync/google_auth.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Recorded-style answers of the Calendar and Tasks APIs (made-up events).
void main() {
  final now = DateTime(2026, 11, 28, 9, 0);

  group('parsing', () {
    test('events: timed, all-day, cancelled', () {
      final e = GoogleDataService.parseEvents({
        'items': [
          {'id': 'a', 'summary': 'Dentist', 'start': {'dateTime': '2026-11-28T10:00:00+05:30'}, 'end': {'dateTime': '2026-11-28T10:30:00+05:30'}},
          {'id': 'b', 'summary': 'Holiday', 'start': {'date': '2026-11-29'}, 'end': {'date': '2026-11-30'}},
          {'id': 'c', 'summary': 'Gone', 'status': 'cancelled', 'start': {'dateTime': '2026-11-28T11:00:00Z'}},
          {'id': 'd', 'start': {'dateTime': '2026-11-28T08:00:00Z'}},
        ],
      });
      expect(e.map((x) => x.id), ['a', 'd', 'b']);
      expect(e[0].start, DateTime.parse('2026-11-28T04:30:00Z').toLocal());
      expect(e[0].allDay, isFalse);
      expect(e[2].allDay, isTrue);
      expect(e[2].start, DateTime(2026, 11, 29));
      expect(e[1].title, '(no title)');
    });

    test('tasks: completed and empty ones left out, due date is a day', () {
      final t = GoogleDataService.parseTasks({
        'items': [
          {'id': '1', 'title': 'Pay the bill', 'due': '2026-11-28T00:00:00.000Z', 'status': 'needsAction'},
          {'id': '2', 'title': 'Done thing', 'status': 'completed'},
          {'id': '3', 'title': '   '},
          {'id': '4', 'title': 'Someday'},
        ],
      });
      expect(t.map((x) => x.id), ['1', '4']);
      expect(t[0].due, DateTime(2026, 11, 28));
      expect(t[1].due, isNull);
    });

    test('API errors in plain words', () {
      expect(
        GoogleDataService.explain('Calendar', 403, {
          'error': {
            'message': 'Google Calendar API has not been used in project 1 before or it is disabled.',
            'errors': [{'reason': 'accessNotConfigured'}],
          },
        }),
        contains('Google Calendar API is not turned on'),
      );
      expect(
        GoogleDataService.explain('Tasks', 403, {
          'error': {'message': 'Request had insufficient authentication scopes.', 'details': [{'reason': 'ACCESS_TOKEN_SCOPE_INSUFFICIENT'}]},
        }),
        contains('tick the box for Tasks'),
      );
      expect(GoogleDataService.explain('Tasks', 500, const {}), 'Tasks: Google answered 500.');
    });
  });

  group('reading', () {
    late AppDatabase db;
    late MemorySecretStore secrets;
    late List<http.Request> requests;
    late GoogleDataService g;
    var calendarStatus = 200;

    setUp(() async {
      db = AppDatabase.inMemory();
      secrets = MemorySecretStore();
      requests = [];
      calendarStatus = 200;
      await secrets.write(GoogleAuth.refreshKey, 'rt');
      await secrets.write(GoogleAuth.emailKey, 'owner@example.com');
      await secrets.write(GoogleAuth.scopesKey, 'openid email ${GoogleAuth.driveScope} ${GoogleAuth.calendarScope} ${GoogleAuth.tasksScope}');
      final client = MockClient((r) async {
        requests.add(r);
        if (r.url.host == 'oauth2.googleapis.com') return http.Response(jsonEncode({'access_token': 'at', 'expires_in': 3600}), 200);
        expect(r.headers['Authorization'], 'Bearer at');
        if (r.url.path.endsWith('/calendars/primary/events')) {
          if (calendarStatus != 200) return http.Response(jsonEncode({'error': {'message': 'boom'}}), calendarStatus);
          return http.Response(jsonEncode({
            'items': [
              {'id': 'e1', 'summary': 'Call', 'start': {'dateTime': '2026-11-28T09:45:00Z'}, 'end': {'dateTime': '2026-11-28T10:00:00Z'}},
            ],
          }), 200);
        }
        if (r.url.path.endsWith('/users/@me/lists')) return http.Response(jsonEncode({'items': [{'id': 'L1', 'title': 'My Tasks'}]}), 200);
        if (r.url.path.endsWith('/lists/L1/tasks')) return http.Response(jsonEncode({'items': [{'id': 't1', 'title': 'Buy milk', 'due': '2026-11-28T00:00:00.000Z'}]}), 200);
        return http.Response('{}', 404);
      });
      final auth = GoogleAuth(config: GoogleOAuthConfig(clientId: 'id', clientSecret: 's'), secrets: secrets, client: client);
      g = GoogleDataService(db: db, settings: SettingsRepository(db), auth: auth, client: client, clock: () => now);
    });

    tearDown(() {
      g.dispose();
      db.close();
    });

    test('reads the primary calendar and the open tasks into the device cache', () async {
      await g.refresh(force: true);
      expect(g.status.value.error, isNull);
      expect(g.calendarConnected, isTrue);
      expect(g.events().single.title, 'Call');
      expect(g.openTasks().single.title, 'Buy milk');
      final ev = requests.firstWhere((r) => r.url.path.endsWith('/events'));
      expect(ev.url.queryParameters['singleEvents'], 'true');
      expect(ev.method, 'GET');
      expect(requests.every((r) => r.method == 'GET' || r.url.host == 'oauth2.googleapis.com'), isTrue, reason: 'read only');
      expect(db.db.select('SELECT key FROM google_cache').map((r) => r['key']).toSet(), {'calendar', 'tasks'});
    });

    test('does not read again within 15 minutes unless forced', () async {
      await g.refresh(force: true);
      final n = requests.length;
      await g.refresh();
      expect(requests.length, n);
    });

    test('one failing API does not stop the other', () async {
      calendarStatus = 500;
      await g.refresh(force: true);
      expect(g.status.value.error, contains('Calendar'));
      expect(g.openTasks(), hasLength(1));
    });

    test('without the scopes nothing is read', () async {
      await secrets.write(GoogleAuth.scopesKey, 'openid email ${GoogleAuth.driveScope}');
      await g.refresh(force: true);
      expect(requests, isEmpty);
      expect(g.events(), isEmpty);
    });

    test('"Stop using" forgets what was read', () async {
      await g.refresh(force: true);
      g.stop();
      expect(g.events(), isEmpty);
      expect(g.openTasks(), isEmpty);
      expect(db.db.select('SELECT * FROM google_cache'), isEmpty);
      final n = requests.length;
      await g.refresh(force: true);
      expect(requests.length, n);
    });
  });
}
