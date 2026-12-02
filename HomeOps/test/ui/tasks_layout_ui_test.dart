import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/app.dart';
import 'package:homeops/data/layout_prefs.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/screens/calendar_screen.dart';
import 'package:homeops/ui/screens/home_screen.dart';
import 'package:homeops/ui/screens/overview_screen.dart';
import 'package:homeops/ui/screens/settings_screen.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _settle(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<AppServices> _pump(WidgetTester tester, {Size size = const Size(412, 900), void Function(AppServices s)? seed}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  final s = AppServices.forTesting();
  seed?.call(s);
  await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
  await _settle(tester);
  return s;
}

Future<void> _unmount(WidgetTester tester, AppServices s) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
  s.dispose();
  tester.view.reset();
}

void main() {
  // 1.6.0 (owner): "where is google tasks? whenever i receive there is a
  // pending task and i click on that google calendar opens and it do not
  // show the task".
  testWidgets('opening the tasks shows them first on the Calendar page, in groups', (tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 12);
    final s = await _pump(tester, seed: (s) {
      s.google.status.value = s.google.status.value.copyWith(signedIn: true, tasks: true);
      s.db.db.execute('INSERT OR REPLACE INTO google_cache (key, fetched_at, data) VALUES (?, ?, ?)', [
        'tasks',
        now.millisecondsSinceEpoch,
        jsonEncode({
          'tasks': [
            {'id': 't1', 'title': 'Task A', 'due': today.subtract(const Duration(days: 2)).millisecondsSinceEpoch},
            {'id': 't2', 'title': 'Task B', 'due': today.millisecondsSinceEpoch},
            {'id': 't3', 'title': 'Task C', 'due': today.add(const Duration(days: 4)).millisecondsSinceEpoch},
            {'id': 't4', 'title': 'Task D'},
          ],
        }),
      ]);
    });
    openTasks(tester.element(find.byType(OverviewScreen)));
    await _settle(tester);
    for (final g in ['Overdue · 1', 'Today · 1', 'Later · 1', 'No date · 1']) {
      expect(find.text(g), findsOneWidget, reason: g);
    }
    for (final t in ['Task A', 'Task B', 'Task C', 'Task D']) {
      expect(find.text(t), findsWidgets, reason: t);
    }
    expect(find.text('Google Tasks'), findsOneWidget, reason: 'the link to tick them off');
    await _unmount(tester, s);
  });

  // 1.6.0 (owner): "provide a option to arrange the order of contents inside
  // each page to my likings".
  testWidgets('Settings → Layout: the arrows change the order and it is saved (synced setting)', (tester) async {
    final s = await _pump(tester, size: const Size(412, 2600));
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen(initialTab: SettingsTab.layout))));
    await _settle(tester);
    List<String> home() => LayoutPrefs.decode(s.shared.get(LayoutPrefs.key)).order('home', homeParts.keys.toList());
    expect(home().last, 'appletv');
    final up = find.byTooltip('Move ${homeParts['appletv']} up');
    expect(up, findsOneWidget);
    await tester.tap(up);
    await _settle(tester);
    expect(home().indexOf('appletv'), home().indexOf('echo') - 1, reason: 'Apple TV now above Echo');
    await tester.tap(find.byTooltip('One less in the tab bar'));
    await _settle(tester);
    expect(LayoutPrefs.decode(s.shared.get(LayoutPrefs.key)).tabCount, const LayoutPrefs().tabCount - 1);
    await tester.tap(find.text('Back to the standard order'));
    await _settle(tester);
    expect(home(), homeParts.keys.toList());
    nav.pop();
    await _settle(tester);
    await _unmount(tester, s);
  });
}
