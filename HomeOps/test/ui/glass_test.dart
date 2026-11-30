import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/app.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/neon/glass.dart';
import 'package:homeops/ui/neon/neon.dart';
import 'package:homeops/ui/theme.dart';
import 'package:homeops/ui/widgets/page.dart';
import 'package:material_ui/material_ui.dart';

const _items = [
  GlassTabItem(icon: Icons.dashboard_outlined, selectedIcon: Icons.dashboard, label: 'Overview'),
  GlassTabItem(icon: Icons.dns_outlined, selectedIcon: Icons.dns, label: 'Servers'),
  GlassTabItem(icon: Icons.apps_outlined, selectedIcon: Icons.apps, label: 'More'),
];

void main() {
  group('fonts', () {
    test('Inter on Windows and Android, the Apple system font (SF Pro) on iOS and macOS', () {
      try {
        for (final (platform, family) in [
          (TargetPlatform.android, 'Inter'),
          (TargetPlatform.windows, 'Inter'),
          (TargetPlatform.linux, 'Inter'),
          (TargetPlatform.iOS, null),
          (TargetPlatform.macOS, null),
        ]) {
          debugDefaultTargetPlatformOverride = platform;
          expect(uiFontFamily, family, reason: platform.name);
          final theme = buildTheme(Brightness.dark);
          final body = theme.textTheme.bodyMedium!.fontFamily;
          if (family != null) {
            expect(body, family, reason: platform.name);
          } else {
            // Apple systems keep their own system font: nothing bundled is forced.
            expect(['Inter', 'Michroma', 'Roboto'], isNot(contains(body)), reason: platform.name);
          }
          // Page titles no longer use the wide metric face.
          expect(theme.textTheme.titleLarge!.fontFamily, isNot('Michroma'));
          expect(theme.appBarTheme.titleTextStyle!.fontFamily, isNot('Michroma'));
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    test('letter spacing is tight at large sizes and about neutral at small ones', () {
      expect(uiTracking(11).abs(), lessThan(0.1));
      expect(uiTracking(14), closeTo(-0.087, 0.005));
      expect(uiTracking(20), lessThan(-0.3));
      expect(uiTracking(28), lessThan(uiTracking(20)));
      final theme = buildTheme(Brightness.dark);
      expect(theme.textTheme.bodyMedium!.letterSpacing, closeTo(uiTracking(14), 1e-9));
    });

    testWidgets('only metric panels use the wide "TMOG" face', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: const Scaffold(
          body: Column(
            children: [
              NeonCard(title: 'CPU Overview', metric: true, child: SizedBox(height: 10)),
              NeonCard(title: 'Medicine log', child: SizedBox(height: 10)),
            ],
          ),
        ),
      ));
      String? family(String text) => tester.widget<Text>(find.text(text)).style?.fontFamily;
      expect(family('CPU Overview'), 'Michroma');
      expect(family('Medicine log'), uiFontFamily);
    });
  });

  group('glass look (transparency slider)', () {
    test('clear glass is lighter and sharper than tinted glass; reduce transparency is solid', () {
      for (final refraction in [true, false]) {
        final clear = GlassLook.forTint(0, dark: true, reduce: false, refractionAvailable: refraction);
        final tinted = GlassLook.forTint(1, dark: true, reduce: false, refractionAvailable: refraction);
        expect(clear.tintAlpha, lessThan(tinted.tintAlpha), reason: 'refraction $refraction');
        expect(clear.blur, lessThan(tinted.blur));
        expect(clear.refraction, refraction);
        expect(clear.solid, isFalse);
      }
      // With refraction the clear end barely blurs, like iOS clear glass.
      expect(GlassLook.forTint(0, dark: true, reduce: false, refractionAvailable: true).blur, lessThan(1.5));
      // Clear glass is not blurred at all where the device can bend the page.
      expect(GlassLook.forTint(0, dark: true, reduce: false, refractionAvailable: true).blur, 0);
      final solid = GlassLook.forTint(0, dark: true, reduce: true, refractionAvailable: true);
      expect(solid.solid, isTrue);
      expect(solid.refraction, isFalse);
      expect(solid.tintAlpha, 1.0, reason: 'reduce transparency means opaque');
      // Out-of-range values are clamped.
      expect(GlassLook.forTint(5, dark: false, reduce: false, refractionAvailable: false).tintAlpha,
          GlassLook.forTint(1, dark: false, reduce: false, refractionAvailable: false).tintAlpha);
    });

    // 1.4.0: on fully clear glass the tab labels were hard to read.
    test('clear glass softens the page a little behind tab labels only, fading out with frost', () {
      final clear = GlassLook.forTint(0, dark: true, reduce: false, refractionAvailable: true);
      expect(clear.blur, 0, reason: 'the bar itself stays clear');
      // 1.5.0: softer and lighter than 1.4.0's 2 px / 10 %.
      expect(clear.labelBlur, 1.2);
      expect(clear.labelTone, closeTo(-0.06, 1e-9), reason: 'a slight darkening behind light labels');
      expect(GlassLook.forTint(0, dark: false, reduce: false, refractionAvailable: true).labelTone, greaterThan(0), reason: 'lighter behind dark labels');
      expect(GlassLook.forTint(0.25, dark: true, reduce: false, refractionAvailable: true).labelBlur, closeTo(0.6, 1e-9));
      expect(GlassLook.forTint(0.5, dark: true, reduce: false, refractionAvailable: true).labelBlur, 0);
      expect(GlassLook.forTint(0, dark: true, reduce: true, refractionAvailable: true).labelBlur, 0);
      // Without refraction the whole bar is blurred already.
      expect(GlassLook.forTint(0, dark: true, reduce: false, refractionAvailable: false).labelBlur, 0);
    });

    testWidgets('the slider and "Reduce transparency" are saved', (tester) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1.0;
      final s = AppServices.forTesting();
      await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.tap(find.text('Settings').first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Liquid Glass'), findsOneWidget);
      final slider = find.byType(Slider).first;
      await tester.ensureVisible(slider);
      await tester.pump();
      // Drag to the clear end.
      await tester.drag(slider, const Offset(-1000, 0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(s.settings.value.glassTint, 0);
      final reduce = find.widgetWithText(SwitchListTile, 'Reduce transparency');
      await tester.ensureVisible(reduce);
      await tester.tap(reduce);
      await tester.pump(const Duration(milliseconds: 300));
      expect(s.settings.value.reduceTransparency, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      s.dispose();
      tester.view.reset();
    });
  });

  // Found by the owner on 1.3.0: with "Reduce transparency" the bar was
  // still about half see-through.
  testWidgets('"Reduce transparency" draws an opaque bar with no glass effect', (tester) async {
    for (final dark in [true, false]) {
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(dark ? Brightness.dark : Brightness.light),
        home: const GlassStyle(
          tint: 0,
          reduce: true,
          child: Scaffold(body: Center(child: SizedBox(width: 240, height: 62, child: GlassSurface(child: SizedBox.expand())))),
        ),
      ));
      final glass = find.byType(GlassSurface);
      final decorations = tester
          .widgetList<DecoratedBox>(find.descendant(of: glass, matching: find.byType(DecoratedBox)))
          .map((b) => b.decoration)
          .whereType<BoxDecoration>()
          .toList();
      expect(decorations, isNotEmpty);
      expect(decorations.first.gradient, isNull, reason: 'dark $dark');
      expect(decorations.first.color!.a, 1.0, reason: 'dark $dark');
      expect(find.descendant(of: glass, matching: find.byType(BackdropFilter)), findsNothing);
    }
  });

  group('glass tab bar', () {
    Future<List<int>> pumpBar(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final calls = <int>[];
      var selected = 0;
      await tester.pumpWidget(StatefulBuilder(
        builder: (context, setState) => MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: Scaffold(
            extendBody: true,
            body: const SizedBox.expand(),
            bottomNavigationBar: GlassTabBar(
              items: _items,
              selectedIndex: selected,
              onSelected: (i) => setState(() {
                calls.add(i);
                selected = i;
              }),
            ),
          ),
        ),
      ));
      return calls;
    }

    testWidgets('sliding along the bar opens the item where the finger is lifted', (tester) async {
      final calls = await pumpBar(tester);
      final from = tester.getCenter(find.text('Overview'));
      final to = tester.getCenter(find.text('More'));
      final g = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 30));
      for (var k = 1; k <= 12; k++) {
        await g.moveTo(Offset.lerp(from, to, k / 12)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(calls, isEmpty, reason: 'nothing opens while the finger is still down');
      await g.up();
      await tester.pumpAndSettle();
      expect(calls, [2]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('touch and hold, then slide (also a little up or down): opens the item under the finger', (tester) async {
      final calls = await pumpBar(tester);
      final from = tester.getCenter(find.text('Overview'));
      final to = tester.getCenter(find.text('Servers'));
      final g = await tester.startGesture(from);
      // Held still longer than the hold time: then any direction works.
      await tester.pump(GlassTabBar.holdToSlide + const Duration(milliseconds: 120));
      await g.moveTo(from + const Offset(0, -14));
      await tester.pump(const Duration(milliseconds: 16));
      await g.moveTo(to + const Offset(0, -10));
      await tester.pump(const Duration(milliseconds: 16));
      expect(calls, isEmpty);
      await g.up();
      await tester.pumpAndSettle();
      expect(calls, [1]);
    });

    testWidgets('a slide that returns to its start opens that item, like a tap', (tester) async {
      final calls = await pumpBar(tester);
      final from = tester.getCenter(find.text('Servers'));
      final g = await tester.startGesture(from);
      await g.moveTo(tester.getCenter(find.text('More')));
      await tester.pump(const Duration(milliseconds: 16));
      await g.moveTo(from);
      await tester.pump(const Duration(milliseconds: 16));
      await g.up();
      await tester.pumpAndSettle();
      expect(calls, [1]);
    });

    testWidgets('one button per item; a tap selects it', (tester) async {
      final handle = tester.ensureSemantics();
      var selected = 0;
      await tester.pumpWidget(StatefulBuilder(
        builder: (context, setState) => MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: Scaffold(
            extendBody: true,
            body: const SizedBox.expand(),
            bottomNavigationBar: GlassTabBar(items: _items, selectedIndex: selected, onSelected: (i) => setState(() => selected = i)),
          ),
        ),
      ));
      expect(tester.getSemantics(find.bySemanticsLabel('Overview')), isSemantics(label: 'Overview', isButton: true, isSelected: true, hasTapAction: true));
      expect(tester.getSemantics(find.bySemanticsLabel('Servers')), isSemantics(label: 'Servers', isButton: true, isSelected: false, hasTapAction: true));

      await tester.tap(find.text('Servers'));
      await tester.pumpAndSettle();
      expect(selected, 1);
      expect(tester.getSemantics(find.bySemanticsLabel('Servers')), isSemantics(isSelected: true));
      expect(tester.getSemantics(find.bySemanticsLabel('Overview')), isSemantics(isSelected: false));
      expect(tester.takeException(), isNull);
      handle.dispose();
    });

    testWidgets('pages run on under the bar and their padding clears it', (tester) async {
      tester.view.physicalSize = const Size(400, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      late double inset;
      late EdgeInsets padding;
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: Scaffold(
          extendBody: true,
          body: Builder(builder: (context) {
            inset = MediaQuery.paddingOf(context).bottom;
            padding = pagePadding(context);
            return const SizedBox.expand(key: ValueKey('page'));
          }),
          bottomNavigationBar: GlassTabBar(items: _items, selectedIndex: 0, onSelected: (_) {}),
        ),
      ));
      final bar = tester.getRect(find.byType(GlassTabBar));
      expect(bar.height, greaterThan(GlassTabBar.barHeight));
      expect(tester.getRect(find.byKey(const ValueKey('page'))).bottom, 860, reason: 'the page runs to the bottom edge, under the bar');
      expect(inset, closeTo(bar.height, 0.01));
      expect(padding.bottom, closeTo(24 + bar.height, 0.01));
    });
  });

  testWidgets('phone start page: the status line floats in glass above the tab bar', (tester) async {
    for (final (size, floating) in [(const Size(400, 860), true), (const Size(1400, 900), false)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      final s = AppServices.forTesting();
      s.saveServer(s.newServer(name: 'homeserver', host: '192.168.1.10', username: 'admin', authMethod: AuthMethod.password), isNew: true);
      await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final status = find.textContaining('1 server · 0 online');
      expect(status, findsOneWidget, reason: '$size');
      expect(find.ancestor(of: status, matching: find.byType(GlassSurface)), floating ? findsOneWidget : findsNothing, reason: '$size');
      expect(find.byType(GlassTabBar), floating ? findsOneWidget : findsNothing, reason: '$size');
      if (floating) {
        // It sits above the tab bar's capsule, not under it.
        expect(tester.getRect(status).bottom, lessThan(tester.getRect(find.byType(GlassTabBar)).top + 8 + 0.01));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      s.dispose();
    }
    tester.view.reset();
  });
}
