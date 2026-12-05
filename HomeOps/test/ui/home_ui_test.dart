import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/core/formatters.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/companion/companion_models.dart';
import 'package:homeops/services/home/home_models.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/screens/home_screen.dart';
import 'package:homeops/ui/screens/scene_sheet.dart';
import 'package:homeops/ui/screens/scene_triggers.dart';
import 'package:homeops/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_ha.dart';
import 'app_widgets_test.dart' show pumpApp, settle, unmount;

/// Screen-reader names of the 1.3 screens (found on the emulator: the device
/// tiles were one merged text block, the bell said only "1", the narrow
/// sidebar had no names).
void main() {
  testWidgets('every device tile is one button with its name and real state', (tester) async {
    late FakeHomeAssistant ha;
    final s = AppServices.forTesting();
    await tester.runAsync(() async {
      ha = FakeHomeAssistant()..addHome();
      await ha.start();
      var i = 0;
      for (final e in ['light.bulb', 'switch.socket_1', 'switch.socket_2']) {
        s.homeRepo.saveDevice(HomeDevice(entityId: e, kind: e.startsWith('light') ? DeviceKind.light : DeviceKind.socket, sortOrder: i++, essential: e == 'switch.socket_1'));
      }
      await s.home.configure(home: '', tailscale: ha.base.toString(), token: 'test-token');
      for (var n = 0; n < 200 && !s.home.status.value.connected; n++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(s.home.status.value.connected, isTrue);
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(s)],
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: const HomeScreen()),
    ));
    await settle(tester);

    expect(find.bySemanticsLabel('Bulb, ON · 80 %'), findsOneWidget);
    expect(find.bySemanticsLabel('Socket 1, ON, essential'), findsOneWidget);
    expect(find.bySemanticsLabel('Socket 2, OFF'), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('Socket 2, OFF')), isSemantics(isButton: true, hasTapAction: true));
    // The bulb's brightness button stays its own button (named by its tooltip).
    expect(find.byTooltip('Brightness and colour'), findsOneWidget);
    // The bell says what it means.
    expect(find.bySemanticsLabel('Messages'), findsOneWidget);

    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      s.dispose();
      await ha.stop();
    });
    tester.view.reset();
  });

  // Found on the emulator: after Undo ("everything is back as before") the
  // Good night scene still opened the night clock when its sheet closed.
  testWidgets('a scene page opens when the run sheet closes, but not after Undo', (tester) async {
    final s = AppServices.forTesting();
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox.shrink();
    })));
    final opened = <String>[];
    void open(BuildContext _, String page) => opened.add(page);

    final undone = UiSceneHost(s, ctx, open: open)..showPage('night_clock');
    undone.sheetClosed(undone: true);
    expect(opened, isEmpty);

    final kept = UiSceneHost(s, ctx, open: open)..showPage('night_clock');
    expect(opened, isEmpty, reason: 'not while the run sheet is open');
    kept.sheetClosed(undone: false);
    expect(opened, ['night_clock']);
    // A page the scene asks for after its sheet was hidden opens straight away.
    kept.showPage('morning');
    expect(opened, ['night_clock', 'morning']);

    await unmount(tester, s);
  });

  // 1.4.0: an on/off button for the Apple TV, and more colours for the bulb
  // (whites, colours, and colours of your own).
  testWidgets('Apple TV power button and the bulb colours', (tester) async {
    late FakeHomeAssistant ha;
    final s = AppServices.forTesting();
    await tester.runAsync(() async {
      ha = FakeHomeAssistant()..addHome();
      await ha.start();
      s.homeRepo.saveDevice(const HomeDevice(entityId: 'light.bulb', kind: DeviceKind.light, sortOrder: 0));
      s.homeRepo.saveDevice(const HomeDevice(entityId: 'media_player.apple_tv', kind: DeviceKind.appletv, sortOrder: 1));
      await s.home.configure(home: '', tailscale: ha.base.toString(), token: 'test-token');
      for (var n = 0; n < 200 && !s.home.status.value.connected; n++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(s.home.status.value.connected, isTrue);
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(s)],
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: const HomeScreen()),
    ));
    await settle(tester);
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 60 && !ok(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
    }

    // Asleep (standby), even when it still reports the last app: the card
    // says "asleep", and the button turns it on; it shows as on only after
    // the Apple TV reported it.
    await tester.runAsync(() async {
      ha.put('media_player.apple_tv', 'standby', {'app_id': 'com.neptune', 'app_name': 'Neptune'});
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(find.text('Available · asleep'), findsOneWidget);
    expect(find.textContaining('Neptune is open'), findsNothing);
    expect(find.byTooltip('Turn on the Apple TV'), findsOneWidget);
    await tester.tap(find.byTooltip('Turn on the Apple TV'));
    await until(() => s.home.entity('media_player.apple_tv')!.state == 'idle' && find.byTooltip('Turn off the Apple TV').evaluate().isNotEmpty);
    expect(find.byTooltip('Turn off the Apple TV'), findsOneWidget);
    expect(ha.calls.last['service'], 'turn_on');

    // The bulb: whites within its range, colours, and "My colours".
    await tester.tap(find.byTooltip('Brightness and colour'));
    await settle(tester);
    expect(find.text('Whites'), findsOneWidget);
    expect(find.text('Colours'), findsOneWidget);
    expect(find.text('My colours'), findsOneWidget);
    expect(find.byTooltip('Candle'), findsOneWidget);
    await tester.tap(find.byTooltip('Purple'));
    await until(() => (ha.calls.last['service_data'] as Map?)?['rgb_color'] != null);
    expect((ha.calls.last['service_data']! as Map)['rgb_color'], [187, 0, 255]);
    // A colour of your own: saved for all devices and sent to the bulb.
    await tester.tap(find.byTooltip('Add a colour'));
    await settle(tester);
    expect(find.text('New colour'), findsOneWidget);
    await tester.tap(find.text('Use this colour'));
    await settle(tester);
    expect(s.home.customColors, ['rgb:ff8000']);
    await until(() => ((ha.calls.last['service_data'] as Map?)?['rgb_color'] as List?)?.first == 255 && ((ha.calls.last['service_data'] as Map?)?['rgb_color'] as List?)?[1] == 128);
    expect((ha.calls.last['service_data']! as Map)['rgb_color'], [255, 128, 0]);
    expect(find.byTooltip('#FF8000'), findsOneWidget);

    // Let the "confirmed" notes expire (8 s) before the end.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      s.dispose();
      await ha.stop();
    });
    tester.view.reset();
  });

  // 1.5.0: now playing on the Apple TV, its remote, and recording the way to
  // the Bluetooth settings.
  testWidgets('Apple TV: now playing, the remote, and recording the Bluetooth way', (tester) async {
    late FakeHomeAssistant ha;
    final s = AppServices.forTesting();
    await tester.runAsync(() async {
      ha = FakeHomeAssistant()..addHome();
      ha.put('media_player.apple_tv', 'playing', {
        'app_name': 'Neptune',
        'media_title': 'The Second Episode',
        'media_series_title': 'A Show',
        'media_season': 2,
        'media_episode': 5,
        'media_duration': 2700,
        'media_position': 600,
        'media_position_updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      await ha.start();
      s.homeRepo.saveDevice(const HomeDevice(entityId: 'media_player.apple_tv', kind: DeviceKind.appletv, sortOrder: 0));
      await s.home.configure(home: '', tailscale: ha.base.toString(), token: 'test-token');
      for (var n = 0; n < 200 && !s.home.status.value.connected; n++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(s)],
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: const HomeScreen()),
    ));
    await settle(tester);
    // Real time for Home Assistant's answers, and the test clock for the
    // app's own pauses (the Apple TV needs a moment after Settings opens).
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 200 && !ok(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    expect(find.text('The Second Episode'), findsOneWidget);
    expect(find.text('A Show · S2E5 · Neptune'), findsOneWidget);
    expect(find.text('45:00'), findsOneWidget);
    expect(find.byTooltip('Volume up'), findsOneWidget);
    expect(find.byTooltip('Bluetooth settings on the Apple TV'), findsNothing, reason: 'no way recorded yet');

    await tester.tap(find.text('Remote'));
    await settle(tester);
    await tester.tap(find.byTooltip('Up'));
    await until(() => ha.remoteKeys.contains('up'));
    expect(ha.remoteKeys, contains('up'));

    // Record the way: HomeOps opens Settings at its top first.
    await tester.ensureVisible(find.text('Record the way'));
    await tester.tap(find.text('Record the way'));
    await until(() => find.textContaining('Recording.').evaluate().isNotEmpty);
    expect(find.textContaining('Recording.'), findsOneWidget);
    await tester.tap(find.byTooltip('Down'));
    await tester.pump();
    await tester.tap(find.text('OK'));
    await tester.pump();
    // 1.7.0: TV / Home is recorded too.
    await tester.ensureVisible(find.byTooltip('TV / Home'));
    await tester.tap(find.byTooltip('TV / Home'));
    await tester.pump();
    expect(find.text('Steps: ↓ OK Home'), findsOneWidget);
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(s.home.tvBluetoothPath('media_player.apple_tv'), ['down', 'select', 'home']);
    expect(find.text('Open Bluetooth settings'), findsOneWidget);
    // 1.7.0: Reset deletes the way (after asking).
    await tester.ensureVisible(find.text('Reset'));
    await tester.tap(find.text('Reset'));
    await settle(tester);
    expect(find.text('Delete the recorded way?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await settle(tester);
    expect(s.home.tvBluetoothPath('media_player.apple_tv'), isEmpty);
    expect(find.text('Record the way'), findsOneWidget);

    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      s.dispose();
      await ha.stop();
    });
    tester.view.reset();
  });

  // 1.4.0: scene times, shown as plain sentences in the scene editor.
  test('scene times read as plain sentences', () {
    final t = DateTime(2026, 11, 30);
    ReminderRule r(Map<String, Object?> p, {List<String> times = const [], List<int> days = const [1, 2, 3, 4, 5, 6, 7]}) =>
        ReminderRule(id: 'x', kind: RuleKind.scheduled, title: 'S', times: times, days: days, params: p, createdAt: t, updatedAt: t);
    const scene = Scene(id: 's', name: 'Movie time');
    // 1.5.0: on the 12-hour clock (the default), or 24-hour when set.
    expect(sceneTriggerWhen(r(const {'scene': 's'}, times: ['22:30'])), 'At 10:30 PM, every day');
    expect(sceneTriggerWhen(r(const {'scene': 's', 'sun': 'sunset', 'offset': -15}, days: [1, 2, 3, 4, 5])), '15 min before sunset, weekdays');
    expect(sceneTriggerWhen(r(const {'scene': 's', 'sun': 'sunrise'}, days: [6, 7])), 'At sunrise, weekends');
    expect(sceneTriggerWhen(r(const {'scene': 's'}, times: ['07:00'], days: [1, 3, 5])), 'At 7:00 AM, Mon Wed Fri');
    Fmt.use24h = true;
    expect(sceneTriggerWhen(r(const {'scene': 's'}, times: ['22:30'])), 'At 22:30, every day');
    Fmt.use24h = false;
    expect(sceneTriggerDoes(r(const {'scene': 's', 'auto': true}), scene), startsWith('Runs by itself'));
    // A scene that asks first is never run by itself.
    expect(sceneTriggerDoes(r(const {'scene': 's', 'auto': true}), const Scene(id: 's', name: 'Away', confirm: true)), startsWith('Reminds you'));
    expect(isSceneTrigger(r(const {'scene': 's'}), 's'), isTrue);
    expect(isSceneTrigger(r(const {'scene': 'other'}), 's'), isFalse);
  });

  testWidgets('the narrow sidebar names every section and marks the selected one', (tester) async {
    final semantics = tester.ensureSemantics();
    final s = await pumpApp(tester, const Size(900, 800));
    for (final label in ['Overview', 'Home', 'Servers', 'Files', 'Services', 'Settings']) {
      expect(find.bySemanticsLabel(label), findsWidgets, reason: label);
    }
    expect(tester.getSemantics(find.bySemanticsLabel('Overview').first), isSemantics(isButton: true, isSelected: true));
    expect(tester.getSemantics(find.bySemanticsLabel('Files').first), isSemantics(isButton: true, isSelected: false));
    // 1.5.0: Weather is opened from "Today" only; the bell is the way to
    // Messages (its label stays "Messages").
    expect(find.bySemanticsLabel('Weather'), findsNothing);
    expect(find.bySemanticsLabel('Messages'), findsOneWidget);

    // The bell opens Messages, with a way back to the page it came from;
    // the Overview item stays marked meanwhile.
    await tester.tap(find.byTooltip('Messages'));
    await settle(tester);
    expect(find.text('All clear: nothing needs you right now.'), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('Overview').first), isSemantics(isButton: true, isSelected: true));
    await tester.tap(find.byTooltip('Back to Overview'));
    await settle(tester);
    expect(find.text('All clear: nothing needs you right now.'), findsNothing);
    semantics.dispose();
    await unmount(tester, s);
  });
}
