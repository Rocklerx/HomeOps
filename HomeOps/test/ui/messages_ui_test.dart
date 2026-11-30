import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/companion/companion_models.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/screens/messages_screen.dart';
import 'package:homeops/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'app_widgets_test.dart' show settle;

/// 1.5.0: a calmer Messages page (the owner: "decluttering messages page
/// with hideable history and upcoming with a dropdown ..., swipe to dismiss
/// notifications are needed").
void main() {
  AppMessage msg(String id, String title, {bool important = false, MessageState state = MessageState.active, RuleKind kind = RuleKind.scheduled, DateTime? at}) {
    final t = at ?? DateTime.now().subtract(const Duration(minutes: 5));
    return AppMessage(id: id, kind: kind, title: title, important: important, dueAt: t, state: state, stateAt: state == MessageState.active ? null : t, createdAt: t, updatedAt: t);
  }

  Future<AppServices> pump(WidgetTester tester, void Function(AppServices s) seed) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    final s = AppServices.forTesting();
    seed(s);
    s.companion.open.value = s.companionRepo.open();
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(s)],
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: const MessagesScreen()),
    ));
    await settle(tester);
    return s;
  }

  Future<void> done(WidgetTester tester, AppServices s) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async => s.dispose());
    tester.view.reset();
  }

  testWidgets('upcoming and history are folded away; history has drop-downs and day headings', (tester) async {
    final now = DateTime.now();
    final s = await pump(tester, (s) {
      s.companionRepo.upsertMessage(msg('a', 'Have a nice day'));
      // Early today (not "an hour ago": just after midnight that is yesterday).
      s.companionRepo.upsertMessage(msg('old1', 'Remember to eat dinner', state: MessageState.done, at: DateTime(now.year, now.month, now.day, 0, 0, 1)));
      s.companionRepo.upsertMessage(msg('old2', 'Rain is expected soon', state: MessageState.dismissed, kind: RuleKind.rain, at: DateTime(now.year, now.month, now.day - 2, 9)));
    });
    // What waits is on top; the rest is folded.
    expect(find.text('Have a nice day'), findsOneWidget);
    expect(find.textContaining('Swipe a message sideways'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Remember to eat dinner'), findsNothing);
    expect(find.byType(DropdownButton<RuleKind?>), findsNothing);

    // Open the history: the last 7 days, grouped by day, with the filters.
    await tester.tap(find.text('History'));
    await settle(tester);
    expect(find.text('Remember to eat dinner'), findsOneWidget);
    expect(find.text('Rain is expected soon'), findsOneWidget);
    expect(find.text('Today'), findsWidgets);
    expect(find.byType(DropdownButton<RuleKind?>), findsOneWidget);
    expect(find.byType(DropdownButton<int>), findsOneWidget);

    // Only rain messages.
    await tester.tap(find.byType(DropdownButton<RuleKind?>));
    await settle(tester);
    await tester.tap(find.text(RuleKind.rain.label).last);
    await settle(tester);
    expect(find.text('Rain is expected soon'), findsOneWidget);
    expect(find.text('Remember to eat dinner'), findsNothing);

    // Only today: the rain of two days ago goes too.
    await tester.tap(find.byType(DropdownButton<int>));
    await settle(tester);
    await tester.tap(find.text('Today').last);
    await settle(tester);
    expect(find.text('Rain is expected soon'), findsNothing);
    expect(find.text('No messages in this time.'), findsOneWidget);

    // Folded again.
    await tester.tap(find.text('History'));
    await settle(tester);
    expect(find.byType(DropdownButton<RuleKind?>), findsNothing);
    await done(tester, s);
  });

  testWidgets('a swipe dismisses a message (skips an important one), with Undo', (tester) async {
    final s = await pump(tester, (s) {
      s.companionRepo.upsertMessage(msg('n1', 'Take a break'));
      s.companionRepo.upsertMessage(msg('i1', 'One of your servers is offline', important: true, kind: RuleKind.serverOffline));
    });
    expect(find.text('Take a break'), findsOneWidget);

    await tester.drag(find.text('Take a break'), const Offset(-500, 0));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester, frames: 20);
    expect(find.text('Take a break'), findsNothing);
    expect(s.companionRepo.message('n1')!.state, MessageState.dismissed);
    expect(find.text('Dismissed: Take a break'), findsOneWidget);

    // Undo brings it back as it was.
    await tester.tap(find.text('Undo'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await settle(tester, frames: 20);
    expect(s.companionRepo.message('n1')!.state, MessageState.active);
    expect(find.text('Take a break'), findsOneWidget);

    // An important one is skipped (its own answer), not just hidden.
    await tester.drag(find.text('One of your servers is offline'), const Offset(500, 0));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await settle(tester, frames: 20);
    expect(s.companionRepo.message('i1')!.state, MessageState.skipped);
    expect(find.text('Skipped: One of your servers is offline'), findsOneWidget);
    await done(tester, s);
  });

  test('the drive of a "not connected" message, also from a 1.4 message key', () {
    final t = DateTime(2026, 11, 30);
    AppMessage disk(String id, Map<String, Object?> action) =>
        AppMessage(id: id, kind: RuleKind.disk, title: 'External HDD is not connected', dueAt: t, state: MessageState.active, action: action, createdAt: t, updatedAt: t);
    expect(driveOf(disk('disk:nc:srv1:/mnt/hdd:20261130', const {'server': 'srv1', 'mount': '/mnt/hdd'})), ('srv1', '/mnt/hdd'));
    expect(driveOf(disk('disk:nc:srv1:/mnt/hdd:20261130', const {'server': 'srv1'})), ('srv1', '/mnt/hdd'));
    expect(driveOf(disk('disk:full:srv1:/mnt/hdd:20261130', const {'server': 'srv1'})), isNull, reason: 'full, not missing');
    expect(driveOf(disk('disk:nc:srv1:/:20261130', const {'server': 'srv1', 'mount': '/'})), isNull, reason: 'never the system disk');
  });
}
