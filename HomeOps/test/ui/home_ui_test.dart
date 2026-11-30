import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/home/home_models.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/screens/home_screen.dart';
import 'package:homeops/ui/screens/scene_sheet.dart';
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

  testWidgets('the narrow sidebar names every section and marks the selected one', (tester) async {
    final semantics = tester.ensureSemantics();
    final s = await pumpApp(tester, const Size(900, 800));
    for (final label in ['Overview', 'Home', 'Weather', 'Messages', 'Servers', 'Settings']) {
      expect(find.bySemanticsLabel(label), findsWidgets, reason: label);
    }
    expect(tester.getSemantics(find.bySemanticsLabel('Overview').first), isSemantics(isButton: true, isSelected: true));
    expect(tester.getSemantics(find.bySemanticsLabel('Weather').first), isSemantics(isButton: true, isSelected: false));
    semantics.dispose();
    await unmount(tester, s);
  });
}
