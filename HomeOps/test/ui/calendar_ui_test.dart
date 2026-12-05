import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/google/google_data.dart';
import 'package:homeops/services/sync/google_auth.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/screens/calendar_screen.dart';
import 'package:homeops/ui/theme.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'app_widgets_test.dart' show settle;

/// 1.5.0: "The calendar does not show events ... a notification dot ... and
/// when clicked the date it should show what's the event details"; "make
/// calendar a fully functional one like google calendar, like adding new
/// events". A stand-in Calendar API with made-up events.
void main() {
  testWidgets('dots on days with events, the day\'s events, details, add and edit', (tester) async {
    final now = DateTime.now();
    final month = DateTime(now.year, now.month);
    String iso(DateTime t) => t.toUtc().toIso8601String();
    final store = <String, Map<String, Object?>>{
      'e1': {'id': 'e1', 'summary': 'Dentist', 'location': 'Clinic', 'start': {'dateTime': iso(DateTime(month.year, month.month, 5, 10))}, 'end': {'dateTime': iso(DateTime(month.year, month.month, 5, 11))}},
      'e2': {'id': 'e2', 'summary': 'Call', 'start': {'dateTime': iso(DateTime(month.year, month.month, 5, 15))}, 'end': {'dateTime': iso(DateTime(month.year, month.month, 5, 15, 30))}},
      'e3': {'id': 'e3', 'summary': 'Trip', 'start': {'date': '${month.year}-${month.month.toString().padLeft(2, '0')}-20'}, 'end': {'date': '${month.year}-${month.month.toString().padLeft(2, '0')}-22'}},
    };
    final requests = <http.Request>[];
    var n = 0;
    final client = MockClient((r) async {
      requests.add(r);
      if (r.url.host == 'oauth2.googleapis.com') return http.Response(jsonEncode({'access_token': 'at', 'expires_in': 3600}), 200);
      if (r.url.path.endsWith('/calendars/primary/events')) {
        if (r.method == 'POST') {
          final id = 'new${n++}';
          store[id] = {...(jsonDecode(r.body) as Map).cast<String, Object?>(), 'id': id};
          return http.Response(jsonEncode(store[id]), 200);
        }
        return http.Response(jsonEncode({'items': store.values.toList()}), 200);
      }
      final m = RegExp(r'/events/(.+)$').firstMatch(r.url.path);
      if (m != null && r.method == 'PATCH') {
        final id = Uri.decodeComponent(m[1]!);
        store[id] = {...store[id]!, ...(jsonDecode(r.body) as Map).cast<String, Object?>()};
        (store[id]!['start']! as Map).removeWhere((_, v) => v == null);
        (store[id]!['end']! as Map).removeWhere((_, v) => v == null);
        return http.Response(jsonEncode(store[id]), 200);
      }
      if (r.url.path.endsWith('/users/@me/lists')) return http.Response(jsonEncode({'items': []}), 200);
      return http.Response('{}', 404);
    });
    final secrets = MemorySecretStore();
    final s = AppServices.forTesting(secrets: secrets, googleConfig: GoogleOAuthConfig(clientId: 'id', clientSecret: 's'), googleClient: client);
    await tester.runAsync(() async {
      await secrets.write(GoogleAuth.refreshKey, 'rt');
      await secrets.write(GoogleAuth.emailKey, 'owner@example.com');
      await secrets.write(GoogleAuth.scopesKey, 'openid email ${GoogleAuth.driveScope} ${GoogleAuth.calendarWriteScope} ${GoogleAuth.tasksScope}');
      await s.google.refresh(force: true);
    });
    expect(s.google.calendarWritable, isTrue);

    tester.view.physicalSize = const Size(420, 1500);
    tester.view.devicePixelRatio = 1.0;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(s)],
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: CalendarScreen(initialDay: DateTime(month.year, month.month, 1))),
    ));
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 100 && !ok(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    String dayName(int d) => '${_weekday(DateTime(month.year, month.month, d))} $d ${_month(month.month)}';
    await until(() => find.bySemanticsLabel(RegExp('^${dayName(5)}, 2 events')).evaluate().isNotEmpty);
    // A dot (here: its count) on the days with events, none elsewhere.
    expect(find.bySemanticsLabel(RegExp('^${dayName(5)}, 2 events')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^${dayName(21)}, 1 event')), findsOneWidget, reason: 'all-day trip, 20 to 21');
    expect(find.bySemanticsLabel(RegExp('^${dayName(22)}(, today)?\$')), findsOneWidget, reason: 'the trip ends before the 22nd');

    // The day's events, then the details.
    await tester.tap(find.bySemanticsLabel(RegExp('^${dayName(5)}, 2 events')));
    await settle(tester);
    expect(find.text('Dentist'), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
    await tester.tap(find.text('Dentist'));
    await settle(tester);
    expect(find.text('Clinic'), findsOneWidget);
    await tester.tap(find.text('Edit'));
    await settle(tester);
    expect(find.text('Edit event'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Dentist'), 'Dentist (check-up)');
    await tester.tap(find.text('Save'));
    await until(() => store['e1']!['summary'] == 'Dentist (check-up)' && find.byType(AlertDialog).evaluate().isEmpty);
    await settle(tester);
    expect(requests.where((r) => r.method == 'PATCH'), hasLength(1));
    final patch = jsonDecode(requests.firstWhere((r) => r.method == 'PATCH').body) as Map;
    expect(patch.keys.toSet(), {'summary', 'location', 'description', 'start', 'end'}, reason: 'nothing else is touched');
    await until(() => find.text('Dentist (check-up)').evaluate().isNotEmpty);
    expect(find.text('Dentist (check-up)'), findsOneWidget);

    // A new event on the chosen day.
    await tester.tap(find.text('Event'));
    await settle(tester);
    expect(find.text('New event'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Pay the bill');
    await tester.tap(find.text('Save'));
    await until(() => store.values.any((e) => e['summary'] == 'Pay the bill') && find.byType(AlertDialog).evaluate().isEmpty);
    await settle(tester);
    final post = jsonDecode(requests.firstWhere((r) => r.method == 'POST' && r.url.path.endsWith('/events')).body) as Map;
    expect(post['summary'], 'Pay the bill');
    expect(DateTime.parse((post['start']! as Map)['dateTime']! as String).toLocal().day, 5);
    await until(() => find.text('Pay the bill').evaluate().isNotEmpty);
    expect(find.text('Pay the bill'), findsOneWidget);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async => s.dispose());
    tester.view.reset();
  });

  testWidgets('without Google Calendar the page says what to do', (tester) async {
    final s = AppServices.forTesting();
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(s)],
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: const CalendarScreen()),
    ));
    await settle(tester);
    expect(find.textContaining('built without the Google sign-in'), findsOneWidget);
    expect(find.byType(MonthGrid), findsOneWidget, reason: 'the month still shows');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async => s.dispose());
  });

  test('a draft from an event: timed and all-day', () {
    final e = GoogleDataService.parseEvent({'id': 'x', 'summary': 'Trip', 'start': {'date': '2026-12-20'}, 'end': {'date': '2026-12-22'}})!;
    final d = EventDraft.of(e);
    expect(d.allDay, isTrue);
    expect(d.lastDay, DateTime(2026, 12, 21));
    expect(eventWhen(e), 'All day · Sun 20 Dec – Mon 21 Dec');
  });

  // 1.7.0, found by the release run at 23:04: after 23:00 "the next full
  // hour" was tomorrow, and the new event landed on the next day.
  test('a new event starts the next full hour today, 9:00 on another day, and stays on its day after 23:00', () {
    final day = DateTime(2026, 12, 5);
    expect(newEventStart(day, DateTime(2026, 12, 5, 14, 20)), DateTime(2026, 12, 5, 15));
    expect(newEventStart(day, DateTime(2026, 12, 5, 0, 10)), DateTime(2026, 12, 5, 1));
    expect(newEventStart(day, DateTime(2026, 12, 5, 23, 40)), DateTime(2026, 12, 5, 23));
    expect(newEventStart(DateTime(2026, 12, 9), DateTime(2026, 12, 5, 23, 40)), DateTime(2026, 12, 9, 9));
  });
}

String _weekday(DateTime d) => const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][d.weekday - 1];
String _month(int m) => const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][m - 1];
