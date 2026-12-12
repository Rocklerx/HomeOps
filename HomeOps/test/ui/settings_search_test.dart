import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/app.dart';
import 'package:homeops/data/users.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/screens/messages_screen.dart';
import 'package:homeops/ui/screens/settings_screen.dart';
import 'package:homeops/ui/screens/settings_search.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _settle(WidgetTester tester, {int frames = 10}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

List<String> _titles(String q, {bool admin = true, Set<Perm>? not}) =>
    [for (final e in searchSettings(q, admin: admin, can: (p) => !(not ?? const {}).contains(p))) e.title];

void main() {
  // 1.8.0 (owner): "search settings - there should be a search in settings
  // to easy access".
  group('searchSettings', () {
    test('every word must start a word of the entry; title words count most', () {
      expect(_titles(''), isEmpty);
      expect(_titles('   '), isEmpty);
      expect(_titles('xyzzy'), isEmpty);
      expect(_titles('timeout'), ['Connect timeout', 'Command timeout']);
      expect(_titles('connect time').first, 'Connect timeout', reason: 'both words in its title');
      expect(_titles('colo').first, 'Colour mode', reason: 'the title starts with it');
      expect(_titles('color'), containsAll(['Colour mode', 'Look']), reason: 'the other spelling');
      expect(_titles('24'), ['24-hour clock']);
      expect(_titles('font'), ['Terminal font size']);
      expect(_titles('our'), isNot(contains('24-hour clock')), reason: 'only the start of a word, not inside "hour"');
    });

    test('pages outside Settings, and what the user may not open is left out', () {
      expect(_titles('quiet'), ['Quiet hours']);
      expect(_titles('notification'), contains('Notifications on this device'));
      expect(_titles('notification', not: {Perm.messages}), isNot(contains('Notifications on this device')));
      expect(_titles('password'), contains('Admin sign-in and password'));
      expect(_titles('password', admin: false), isNot(contains('Admin sign-in and password')));
      expect(_titles('pass', admin: false), contains('Sync (Google Drive)'), reason: 'the sync passphrase');
      expect(_titles('web', admin: false), isNot(contains('HomeOps Web')));
      expect(_titles('navidrome'), ['Music server (Navidrome)']);
      expect(_titles('navidrome', not: {Perm.music}), isEmpty);
    });

    test('each entry leads somewhere: a tab and a part, or a page', () {
      for (final e in settingsIndex) {
        expect((e.tab != null && e.anchor != null) || e.place != null, isTrue, reason: e.title);
      }
    });
  });

  testWidgets('Settings: type, tap a result, and its tab opens with that part at the top', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    final s = AppServices.forTesting();
    await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
    await _settle(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())));
    await _settle(tester);

    final box = find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Search settings');
    expect(box, findsOneWidget);
    TabController tabs() => tester.widget<TabBar>(find.byType(TabBar)).controller!;
    expect(tabs().index, SettingsTab.display.index);

    // Nothing found.
    await tester.enterText(box, 'zzz');
    await _settle(tester, frames: 2);
    expect(find.text('Nothing in Settings matches "zzz".'), findsOneWidget);

    // Discovery is the last part of the Servers tab, below the screen's end.
    await tester.enterText(box, 'discovery');
    await _settle(tester, frames: 2);
    final hit = find.widgetWithText(ListTile, 'Discovery');
    expect(hit, findsOneWidget);
    expect(find.text('Servers'), findsWidgets);
    await tester.tap(hit);
    await _settle(tester);
    expect(tabs().index, SettingsTab.servers.index);
    expect(tester.widget<TextField>(box).controller!.text, isEmpty, reason: 'the search ends');
    final header = find.text('Discovery').hitTestable();
    expect(header, findsOneWidget, reason: 'the part is on the screen');
    final r = tester.getRect(header);
    expect(r.bottom, lessThanOrEqualTo(900));
    expect(r.left, greaterThanOrEqualTo(0));
    expect(r.right, lessThanOrEqualTo(412), reason: 'the tab is not shifted sideways');
    final list = find.descendant(of: find.byType(TabBarView), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down));
    final pos = tester.state<ScrollableState>(list.hitTestable().first).position;
    expect(pos.pixels, greaterThan(0), reason: 'the page was scrolled');

    // A part in the middle of a tab comes to the top of the page.
    await tester.enterText(box, 'command timeout');
    await _settle(tester, frames: 2);
    await tester.tap(find.widgetWithText(ListTile, 'Command timeout'));
    await _settle(tester);
    final c = tester.getRect(find.text('Connections').hitTestable());
    expect(c.top, lessThan(400), reason: 'at the top, not only just in view (${c.top})');

    // Enter opens the first result; a part on another tab.
    await tester.enterText(box, 'host keys');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    expect(tabs().index, SettingsTab.security.index);
    expect(find.text('Approved host keys').hitTestable(), findsOneWidget);

    // A result on another page.
    await tester.enterText(box, 'quiet');
    await _settle(tester, frames: 2);
    await tester.tap(find.widgetWithText(ListTile, 'Quiet hours'));
    await _settle(tester);
    expect(find.byType(MessageRulesScreen), findsOneWidget);
    nav.pop();
    await _settle(tester);

    // A tab ends a search too.
    await tester.enterText(box, 'look');
    await _settle(tester, frames: 2);
    await tester.tap(find.descendant(of: find.byType(TabBar), matching: find.text('About')));
    await _settle(tester);
    expect(tabs().index, SettingsTab.about.index);
    expect(tester.widget<TextField>(box).controller!.text, isEmpty);

    nav.pop();
    await _settle(tester, frames: 20);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    s.dispose();
    tester.view.reset();
  });
}
