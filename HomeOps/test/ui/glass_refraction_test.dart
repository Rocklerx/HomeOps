import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/ui/neon/glass.dart';
import 'package:material_ui/material_ui.dart';

/// Checks the Liquid Glass program on real pixels. Shader filters only run
/// with Impeller, so this runs with `flutter test --enable-impeller` and is
/// skipped otherwise.
void main() {
  testWidgets('refraction bends the rim outward and leaves the middle clear', (tester) async {
    await tester.runAsync(LiquidGlass.precache);
    if (!LiquidGlass.refraction) {
      markTestSkipped('Shader filters need Impeller (flutter test --enable-impeller).');
      return;
    }
    tester.view.physicalSize = const Size(400, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    // A ramp: red on the left, blue on the right, so red encodes x.
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: Stack(
          children: [
            const Positioned.fill(
              child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFFFF0000), Color(0xFF0000FF)]))),
            ),
            Positioned(
              left: 100,
              top: 60,
              width: 200,
              height: 80,
              child: refractionOnlyForTesting(borderRadius: BorderRadius.circular(40), child: const SizedBox.expand()),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    final image = (await tester.runAsync(() => boundary.toImage()))!;
    final data = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    int red(int x, int y) => data.getUint8((y * image.width + x) * 4);
    // Background red at x falls from 255 (x=0) to 0 (x=400).
    double expectedRed(int x) => 255 * (1 - (x + 0.5) / 400);

    // Middle of the glass: unchanged.
    expect(red(200, 100), closeTo(expectedRed(200), 6));
    // Just inside the left rim (x = 102): the content comes from further
    // left (outside the glass), so it is redder than the background there.
    expect(red(102, 100), greaterThan(expectedRed(102) + 4));
    // Just inside the right rim: from further right, so less red.
    expect(red(297, 100), lessThan(expectedRed(297) - 4));
    image.dispose();
  });

  // Found by the owner on 1.3.0 (OpenGL ES phone): the tab bar at the bottom
  // showed a still, mirrored picture of the top of the screen. The test
  // above sits in the vertical middle, where a mirror looks the same.
  testWidgets('a bar near the bottom shows what is right behind it, not the top of the screen', (tester) async {
    await tester.runAsync(LiquidGlass.precache);
    if (!LiquidGlass.refraction) {
      markTestSkipped('Shader filters need Impeller (flutter test --enable-impeller).');
      return;
    }
    tester.view.physicalSize = const Size(400, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    // A vertical ramp: green at the top, black at the bottom, so green
    // encodes y.
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: Stack(
          children: [
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF00FF00), Color(0xFF000000)]),
                ),
              ),
            ),
            Positioned(
              left: 50,
              top: 320,
              width: 300,
              height: 60,
              child: refractionOnlyForTesting(borderRadius: BorderRadius.circular(30), child: const SizedBox.expand()),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    final image = (await tester.runAsync(() => boundary.toImage()))!;
    final data = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    int green(int x, int y) => data.getUint8((y * image.width + x) * 4 + 1);
    double expectedGreen(int y) => 255 * (1 - (y + 0.5) / 400);

    // Middle of the bar: exactly what is behind it (a mirror would show the
    // greener top, about 200).
    expect(green(200, 350), closeTo(expectedGreen(350), 6));
    // Just inside the top rim the content comes from a little higher up.
    expect(green(200, 321), greaterThan(expectedGreen(321) + 3));
    image.dispose();
  });

  // Owner, 1.4.0: on fully clear glass the tab labels were hard to read. A
  // small blur goes behind each tab's icon and label only; between the
  // tabs the page stays sharp.
  Future<(int Function(int x, int y), void Function())> tabBar(WidgetTester tester, {required Widget background, required double labelBlur, double labelTone = 0, TabLabels? tabLabels}) async {
    tester.view.physicalSize = const Size(400, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: Stack(
          children: [
            Positioned.fill(child: background),
            // Three tabs of 100 px: centres at x = 100, 200 and 300.
            Positioned(
              left: 50,
              top: 100,
              width: 300,
              height: 62,
              child: refractionOnlyForTesting(
                borderRadius: BorderRadius.circular(31),
                tabs: 3,
                labelBlur: labelBlur,
                labelTone: labelTone,
                tabLabels: tabLabels,
                child: const SizedBox.expand(),
              ),
            ),
          ],
        ),
      ),
    ));
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    final image = (await tester.runAsync(() => boundary.toImage()))!;
    final data = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    return ((int x, int y) => data.getUint8((y * image.width + x) * 4), image.dispose);
  }

  // Vertical black and white stripes, 2 px each.
  final stripes = CustomPaint(painter: _Stripes());

  int contrast(int Function(int x, int y) red, int from, int to, int y) {
    var lo = 255, hi = 0;
    for (var x = from; x <= to; x++) {
      final v = red(x, y);
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    return hi - lo;
  }

  testWidgets('tab bar on clear glass: the page is softened only behind the labels', (tester) async {
    await tester.runAsync(LiquidGlass.precache);
    if (!LiquidGlass.refraction) {
      markTestSkipped('Shader filters need Impeller (flutter test --enable-impeller).');
      return;
    }
    final (red, dispose) = await tabBar(tester, background: stripes, labelBlur: 2);
    // Behind the middle tab's label: the stripes are blurred to grey.
    expect(contrast(red, 196, 204, 131), lessThan(70));
    // Between two tabs (x = 150) the page is exactly as sharp as outside.
    expect(contrast(red, 146, 154, 131), greaterThan(200));
    // Outside the bar: untouched.
    expect(contrast(red, 196, 204, 40), greaterThan(200));
    dispose();
  });

  // 1.6.0, owner: "The focus ares is bit larger than icons, the blur must
  // apply only to the icons which are non-focused ... reduce the area of
  // blur".
  testWidgets('the softening hugs each icon and label, and leaves out the selected tab', (tester) async {
    await tester.runAsync(LiquidGlass.precache);
    if (!LiquidGlass.refraction) {
      markTestSkipped('Shader filters need Impeller (flutter test --enable-impeller).');
      return;
    }
    // Tabs of 100 px (glass from x = 50): icons at y = 120 (radius 12),
    // labels 30 px wide at y = 144; the first tab is selected.
    final (red, dispose) = await tabBar(
      tester,
      background: stripes,
      labelBlur: 2,
      tabLabels: const TabLabels(widths: [30, 30, 30], iconY: 20, iconRadius: 12, textY: 44, textHalfHeight: 8, skipX: 50, skipHalfWidth: 46),
    );
    // Behind the middle tab's icon and label: blurred.
    expect(contrast(red, 196, 204, 120), lessThan(70));
    expect(contrast(red, 196, 204, 144), lessThan(70));
    // Beside its icon, still inside its slot (the 1.5.x box covered this):
    // sharp.
    expect(contrast(red, 226, 232, 120), greaterThan(200));
    // The selected first tab (in its glass drop): not softened at all.
    expect(contrast(red, 96, 104, 120), greaterThan(200));
    expect(contrast(red, 96, 104, 144), greaterThan(200));
    dispose();
  });

  testWidgets('without the label blur the tab bar stays fully clear', (tester) async {
    await tester.runAsync(LiquidGlass.precache);
    if (!LiquidGlass.refraction) {
      markTestSkipped('Shader filters need Impeller (flutter test --enable-impeller).');
      return;
    }
    final (red, dispose) = await tabBar(tester, background: stripes, labelBlur: 0);
    expect(contrast(red, 196, 204, 131), greaterThan(200));
    dispose();
  });

  // 1.5.0: the 1.4.0 blur showed steps ("pixelated"); now dense and soft.
  testWidgets('the label blur is smooth: no faint copies of a sharp edge', (tester) async {
    await tester.runAsync(LiquidGlass.precache);
    if (!LiquidGlass.refraction) {
      markTestSkipped('Shader filters need Impeller (flutter test --enable-impeller).');
      return;
    }
    // A single black-to-white edge at x = 200, right behind the middle tab
    // (stretched: a ColoredBox without a child has no height of its own).
    final edge = Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: const [
      Expanded(child: ColoredBox(color: Color(0xFF000000))),
      Expanded(child: ColoredBox(color: Color(0xFFFFFFFF))),
    ]);
    // The ramp below must not pass on an empty picture.
    var sawWhite = false;
    final (red, dispose) = await tabBar(tester, background: edge, labelBlur: 1.2);
    // Across the edge the values only rise (a smooth ramp, no ripples).
    var last = -1;
    for (var x = 190; x <= 210; x++) {
      final v = red(x, 131);
      expect(v, greaterThanOrEqualTo(last - 2), reason: 'x=$x');
      if (v > 200) sawWhite = true;
      last = v;
    }
    expect(sawWhite, isTrue);
    // Light: a few pixels from the edge the page is as it was, and the ramp
    // is centred on the edge (the blurred part is not shifted).
    expect(red(194, 131), lessThan(12));
    expect(red(206, 131), greaterThan(243));
    expect(red(200, 131), inInclusiveRange(60, 200));
    dispose();
  });

  testWidgets('the status bar is softened behind its whole text line, not outside', (tester) async {
    await tester.runAsync(LiquidGlass.precache);
    if (!LiquidGlass.refraction) {
      markTestSkipped('Shader filters need Impeller (flutter test --enable-impeller).');
      return;
    }
    tester.view.physicalSize = const Size(400, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: Stack(children: [
          Positioned.fill(child: stripes),
          Positioned(
            left: 20,
            top: 100,
            width: 360,
            height: 44,
            child: refractionOnlyForTesting(borderRadius: BorderRadius.circular(16), tabs: 1, labelFull: true, labelBlur: 1.2, child: const SizedBox.expand()),
          ),
        ]),
      ),
    ));
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    final image = (await tester.runAsync(() => boundary.toImage()))!;
    final data = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    int red(int x, int y) => data.getUint8((y * image.width + x) * 4);
    // Softened across the line (left part, middle, right part) ...
    for (final x in [70, 200, 330]) {
      expect(contrast(red, x - 4, x + 4, 122), lessThan(110), reason: 'x=$x');
    }
    // ... and untouched above the bar.
    expect(contrast(red, 196, 204, 60), greaterThan(200));
    image.dispose();
  });

  testWidgets('the slight darkening behind the labels is small', (tester) async {
    await tester.runAsync(LiquidGlass.precache);
    if (!LiquidGlass.refraction) {
      markTestSkipped('Shader filters need Impeller (flutter test --enable-impeller).');
      return;
    }
    final (red, dispose) = await tabBar(
      tester,
      background: const ColoredBox(color: Color(0xFFC8C8C8)),
      labelBlur: 2,
      labelTone: -0.10,
    );
    // 200 behind the label becomes about 180 (10 % darker); between the
    // tabs it stays 200.
    expect(red(200, 131), inInclusiveRange(172, 188));
    expect(red(150, 131), closeTo(200, 3));
    dispose();
  });
}

class _Stripes extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF000000));
    final white = Paint()..color = const Color(0xFFFFFFFF);
    for (var x = 0.0; x < size.width; x += 4) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 2, size.height), white);
    }
  }

  @override
  bool shouldRepaint(_Stripes oldDelegate) => false;
}
