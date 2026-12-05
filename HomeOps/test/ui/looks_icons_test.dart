import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/app.dart';
import 'package:homeops/data/app_settings.dart';
import 'package:homeops/services/app_icon.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/screens/settings_screen.dart';
import 'package:homeops/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _settle(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// WCAG relative luminance and contrast.
double _lum(Color c) {
  double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

Future<AppServices> _settings(WidgetTester tester) async {
  tester.view.physicalSize = const Size(412, 3200);
  tester.view.devicePixelRatio = 1.0;
  final s = AppServices.forTesting();
  await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
  await _settle(tester);
  final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
  unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())));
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
  // 1.7.0 (owner): "Also make more UI look an appearances for the app".
  group('Looks', () {
    test('Neon is the theme of 1.0 to 1.6.0, unchanged', () {
      final d = buildTheme(Brightness.dark);
      final cs = d.colorScheme;
      expect(cs.primary, const Color(0xFF4C8DFF));
      expect(cs.onPrimary, Colors.white);
      expect(cs.secondary, const Color(0xFF22C3A6));
      expect(cs.tertiary, const Color(0xFFA78BFA));
      expect(d.scaffoldBackgroundColor, const Color(0xFF08090B));
      expect(cs.surface, const Color(0xFF0E1014));
      expect(cs.surfaceContainerLow, const Color(0xFF0F141E));
      expect(cs.surfaceContainer, const Color(0xFF0E1014));
      expect(cs.surfaceContainerHigh, const Color(0xFF15181D));
      expect(cs.surfaceContainerHighest, const Color(0xFF1C2027));
      expect(cs.outline, const Color(0xFF3A4558));
      expect(cs.outlineVariant, const Color(0xFF23272E));
      expect(cs.onSurface, const Color(0xFFE8EAEE));
      expect(cs.onSurfaceVariant, const Color(0xFF9AA1AC));
      expect((d.cardTheme.shape! as RoundedRectangleBorder).side.color, const Color(0xFF2A2F37));
      expect(d.inputDecorationTheme.fillColor, const Color(0xFF15181D));
      expect(d.extension<LookGlow>(), isNull, reason: 'no light behind the pages');
      // The roles that come from the seed colour stay the same too.
      expect(cs.primaryContainer, ColorScheme.fromSeed(seedColor: const Color(0xFF4C8DFF), brightness: Brightness.dark).primaryContainer);
      final l = buildTheme(Brightness.light);
      expect(l.colorScheme.primary, const Color(0xFF4C8DFF));
      expect(l.scaffoldBackgroundColor, const Color(0xFFF4F6FA));
      expect(l.colorScheme.onSurface, const Color(0xFF0F172A));
      expect(l.colorScheme.onSurfaceVariant, const Color(0xFF5B6476));
      expect(l.colorScheme.surfaceContainerHigh, const Color(0xFFF1F4F9));
      expect((l.cardTheme.shape! as RoundedRectangleBorder).side.color, const Color(0xFFDDE3EC));
      expect(l.inputDecorationTheme.fillColor, const Color(0xFFF8FAFC));
      // A saved look that no longer exists is Neon.
      expect(AppLook.byKey('nope'), AppLook.neon);
      expect(AppSettings.fromMap({'look': 'nope'}).look, 'neon');
      expect(const AppSettings().look, 'neon');
    });

    test('every look is readable in dark and in light, and only looks with a light get it', () {
      expect(AppLook.all.map((l) => l.key).toSet(), AppSettings.lookKeys);
      expect(AppLook.all.length, 9);
      for (final look in AppLook.all) {
        for (final b in Brightness.values) {
          final c = look.of(b);
          final why = '${look.key} ${b.name}';
          final t = buildTheme(b, look: look);
          expect(t.colorScheme.primary, c.primary, reason: why);
          expect(t.scaffoldBackgroundColor, c.bg, reason: why);
          expect(_contrast(c.text, c.bg), greaterThanOrEqualTo(7), reason: '$why text');
          expect(_contrast(c.text, c.surface), greaterThanOrEqualTo(7), reason: '$why text on cards');
          expect(_contrast(c.textMuted, c.bg), greaterThanOrEqualTo(4.5), reason: '$why grey text');
          expect(_contrast(c.textMuted, c.surface), greaterThanOrEqualTo(4.5), reason: '$why grey text on cards');
          // As Neon's own buttons (white on its blue: 3.2).
          expect(_contrast(c.onPrimary, c.primary), greaterThanOrEqualTo(3), reason: '$why buttons');
          expect(t.extension<LookGlow>() != null, look.glow != null, reason: why);
          expect(buildTheme(b, look: look, glow: false).extension<LookGlow>(), isNull, reason: why);
        }
      }
    });
  });

  testWidgets('Settings > Display: a look changes the whole app; its light behind the pages can be switched off', (tester) async {
    final s = await _settings(tester);
    Color primary() => Theme.of(tester.element(find.byType(SettingsScreen))).colorScheme.primary;
    // The light is painted when the theme has it (LookGlowBackground is
    // always there and paints nothing without it).
    bool glowing() => Theme.of(tester.element(find.byType(LookGlowBackground).first)).extension<LookGlow>() != null;
    expect(primary(), const Color(0xFF4C8DFF));
    expect(glowing(), isFalse);
    expect(find.text('Soft light behind the pages'), findsNothing, reason: 'Neon has none');

    await tester.tap(find.bySemanticsLabel(RegExp('^Look Sunset')));
    await _settle(tester);
    expect(s.settings.value.look, 'sunset');
    expect(primary(), const Color(0xFFFF7A59));
    expect(Theme.of(tester.element(find.byType(SettingsScreen))).scaffoldBackgroundColor, const Color(0xFF120A09));
    expect(glowing(), isTrue);
    expect(find.bySemanticsLabel(RegExp('^Look Sunset.*chosen')), findsOneWidget);

    await tester.tap(find.text('Soft light behind the pages'));
    await _settle(tester);
    expect(s.settings.value.pageGlow, isFalse);
    expect(glowing(), isFalse);

    await tester.tap(find.bySemanticsLabel(RegExp('^Look Neon')));
    await _settle(tester);
    expect(s.settings.value.look, 'neon');
    expect(primary(), const Color(0xFF4C8DFF));
    await _unmount(tester, s);
  });

  // 1.7.0, found on the emulator: picking a look with a light (from Neon,
  // which has none) or switching the light off rebuilt the page, and it
  // jumped back to its top.
  testWidgets('picking a look or switching its light keeps the page where it was', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    final s = AppServices.forTesting();
    await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
    await _settle(tester);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())));
    await _settle(tester);
    final list = find.descendant(of: find.byType(SettingsScreen), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)).first;
    double offset() => tester.state<ScrollableState>(list).position.pixels;

    final sunset = find.bySemanticsLabel(RegExp('^Look Sunset'));
    await tester.ensureVisible(sunset);
    await _settle(tester);
    final before = offset();
    expect(before, greaterThan(0), reason: 'scrolled down to the look');
    await tester.tap(sunset);
    await _settle(tester);
    expect(s.settings.value.look, 'sunset');
    expect(Theme.of(tester.element(find.byType(LookGlowBackground).first)).extension<LookGlow>(), isNotNull);
    expect(offset(), before, reason: 'the page stays where it was');

    final glow = find.text('Soft light behind the pages');
    await tester.ensureVisible(glow);
    await _settle(tester);
    final before2 = offset();
    await tester.tap(glow);
    await _settle(tester);
    expect(s.settings.value.pageGlow, isFalse);
    expect(offset(), before2, reason: 'the page stays where it was');
    await _unmount(tester, s);
  });

  // 1.7.0 (owner): "need customisable icons for the app, do it with 10 pre
  // defined icons ... make it a option inside settings".
  testWidgets('Settings > Display > App icon: ten icons; picking one asks the system and marks it', (tester) async {
    const channel = MethodChannel('homeops/icon');
    final calls = <MethodCall>[];
    var system = 'Classic';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      switch (c.method) {
        case 'current':
          return system;
        case 'set':
          system = (c.arguments as Map)['name'] as String;
          return true;
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    final s = await _settings(tester);
    expect(AppIconService.choices, hasLength(10));
    expect(AppIconService.choices.map((c) => c.key).toSet(), hasLength(10));
    expect(find.text('App icon'), findsOneWidget);
    for (final c in AppIconService.choices) {
      expect(find.bySemanticsLabel(RegExp('^App icon ${c.name}:')), findsOneWidget, reason: c.name);
    }
    expect(find.bySemanticsLabel(RegExp('^App icon Classic:.*chosen')), findsOneWidget);
    expect(calls.map((c) => c.method), contains('current'));

    await tester.tap(find.bySemanticsLabel(RegExp('^App icon Midnight:')));
    await _settle(tester);
    expect(calls.last.method, 'set');
    expect(calls.last.arguments, {'name': 'Midnight'});
    expect(system, 'Midnight');
    expect(s.appIcon.current.value, 'midnight');
    expect(find.bySemanticsLabel(RegExp('^App icon Midnight:.*chosen')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^App icon Classic:.*chosen')), findsNothing);

    // The system refuses: the message, the mark stays.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      if (c.method == 'set') throw PlatformException(code: 'icon', message: 'This iPhone does not allow other app icons.');
      return 'Midnight';
    });
    await tester.tap(find.bySemanticsLabel(RegExp('^App icon Gold:')));
    await _settle(tester);
    expect(find.text('This iPhone does not allow other app icons.'), findsOneWidget);
    expect(s.appIcon.current.value, 'midnight');
    await _unmount(tester, s);
  });

  test('the app icon cannot change where the system has no such thing (Windows, a browser)', () async {
    final icons = AppIconService(supported: false);
    expect(await icons.set('gold'), contains('cannot be changed'));
    expect(await icons.set('nope'), contains('no icon'));
    icons.dispose();
  });
}
