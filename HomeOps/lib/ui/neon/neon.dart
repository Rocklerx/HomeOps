import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// HomeOps "neon" look (inspired by phosphor task managers): near-black
/// panels tinted and bordered in the colour of their metric, glowing LED
/// segment meters and oscilloscope-style graphs.
///
/// Rule shared with the rest of the app: a value that was not measured is
/// never drawn as zero. Meters stay dark and graphs leave a gap.

/// Whole-app colour modes. Everything except [color] turns the rendered app
/// into one colour by brightness, like an old monochrome screen. [red] is the
/// night mode: red light keeps the eyes adapted to the dark.
enum Phosphor {
  color('Full colour'),
  green('Green'),
  amber('Amber'),
  blue('Blue'),
  mono('White'),
  red('Red (night)');

  const Phosphor(this.label);
  final String label;

  static Phosphor parse(String? v) => Phosphor.values.firstWhere((e) => e.name == v, orElse: () => Phosphor.color);

  /// Tint (r, g, b, gain) for the monochrome modes.
  (double, double, double, double)? get tint => switch (this) {
        Phosphor.color => null,
        Phosphor.green => (0.36, 1.0, 0.42, 1.15),
        Phosphor.amber => (1.0, 0.70, 0.18, 1.15),
        Phosphor.blue => (0.38, 0.66, 1.0, 1.15),
        Phosphor.mono => (1.0, 1.0, 1.0, 1.05),
        Phosphor.red => (1.0, 0.04, 0.02, 1.0),
      };

  /// Brightness (0..1) under which the dark theme stays black in a
  /// monochrome mode (pages, cards and bars are darker than this).
  static const darkFloor = 0.09;

  /// Colour matrix that maps each pixel's brightness onto the tint; null for
  /// full colour.
  ///
  /// 1.6.0 (owner: "if i apply red, not only the text appear red but also
  /// many area of the contents BG appear light red. which is unconfortable
  /// to look at"): only what stands out from its background takes the
  /// colour. Dark theme: the dark greys of pages, cards and bars stay black
  /// (below [darkFloor]), text and icons glow in the colour. Light theme: the
  /// white stays white, like paper, and the dark text becomes the colour,
  /// like ink (1.5.x turned the whole white page into the colour).
  ColorFilter? filterFor(Brightness brightness) {
    final m = matrixFor(brightness);
    return m == null ? null : ColorFilter.matrix(m);
  }

  /// The 4 x 5 colour matrix of [filterFor] (offsets in 0..255).
  List<double>? matrixFor(Brightness brightness) {
    final t = tint;
    if (t == null) return null;
    final (r, g, b, gain) = t;
    const lr = 0.2126, lg = 0.7152, lb = 0.0722;
    if (brightness == Brightness.dark) {
      final k = gain / (1 - darkFloor);
      List<double> row(double c) => [c * lr * k, c * lg * k, c * lb * k, 0, -c * k * darkFloor * 255];
      return <double>[...row(r), ...row(g), ...row(b), 0, 0, 0, 1, 0];
    }
    // The ink: the tint darkened to a readable strength on white.
    final l = r * lr + g * lg + b * lb;
    final f = (0.3 / l).clamp(0.15, 0.85);
    // out = ink + brightness * (1 - ink): white stays white, black is ink.
    List<double> row(double c) => [(1 - c * f) * lr, (1 - c * f) * lg, (1 - c * f) * lb, 0, c * f * 255];
    return <double>[...row(r), ...row(g), ...row(b), 0, 0, 0, 1, 0];
  }

  /// [c] through [matrixFor] (for tests): (r, g, b) in 0..255.
  (int, int, int) apply(Color c, Brightness brightness) {
    final m = matrixFor(brightness);
    final v = [c.r * 255, c.g * 255, c.b * 255, c.a * 255];
    if (m == null) return (v[0].round(), v[1].round(), v[2].round());
    int ch(int row) => (m[row * 5] * v[0] + m[row * 5 + 1] * v[1] + m[row * 5 + 2] * v[2] + m[row * 5 + 3] * v[3] + m[row * 5 + 4]).round().clamp(0, 255);
    return (ch(0), ch(1), ch(2));
  }
}

/// Metric colours of the neon look.
abstract final class Neon {
  static const cpu = Color(0xFF4DFF5C);
  static const memory = Color(0xFFC254FF);
  static const swap = Color(0xFFFF5CC8);
  static const disk = Color(0xFF2FE08A);
  static const network = Color(0xFF3F86FF);
  static const upload = Color(0xFF35D6FF);
  static const load = Color(0xFFFFD60A);
  static const thermal = Color(0xFFFF9F1C);
  static const danger = Color(0xFFFF4545);
  static const cyan = Color(0xFF38C8FF);
  static const panel = Color(0xFF0E1014);

  /// Green (low) -> yellow -> red (high), used for per-core graphs and
  /// usage strips.
  static const heat = [Color(0xFF4DFF5C), Color(0xFFFFE14D), Color(0xFFFF4545)];

  static Color heatAt(double t) {
    final v = t.clamp(0.0, 1.0);
    if (v < 0.6) return Color.lerp(heat[0], heat[1], v / 0.6)!;
    return Color.lerp(heat[1], heat[2], (v - 0.6) / 0.4)!;
  }

  /// Wide geometric "TMOG" face. Only for the titles of metric panels
  /// (summary, server metrics, usage graphs); everything else uses
  /// [heading].
  static TextStyle title(BuildContext context, {double size = 17, Color? color}) => TextStyle(
        fontFamily: 'Michroma',
        fontSize: size,
        height: 1.25,
        color: color ?? Theme.of(context).colorScheme.onSurface,
      );

  /// Interface face for headings (SF Pro on Apple systems, Inter elsewhere).
  static TextStyle heading(BuildContext context, {double size = 16, Color? color, FontWeight weight = FontWeight.w600}) =>
      TextStyle(
        fontFamily: uiFontFamily,
        fontSize: size,
        fontWeight: weight,
        height: 1.25,
        letterSpacing: uiTracking(size),
        color: color ?? Theme.of(context).colorScheme.onSurface,
      );

  static TextStyle value(BuildContext context, {double size = 18, Color? color, FontWeight weight = FontWeight.w700}) =>
      TextStyle(fontSize: size, fontWeight: weight, color: color, fontFeatures: tabularFigures, height: 1.2);

  static TextStyle muted(BuildContext context, {double size = 12}) =>
      TextStyle(fontSize: size, color: Theme.of(context).colorScheme.onSurfaceVariant, fontFeatures: tabularFigures);
}

// ---------------------------------------------------------------------------
// LED segment meters
// ---------------------------------------------------------------------------

/// A row or column of LED segments. [value] is 0..1 (null = not measured:
/// every segment stays dark). With several [colors] each segment takes the
/// colour at its position (green -> yellow -> red strips).
class LedMeter extends StatelessWidget {
  const LedMeter({
    super.key,
    required this.value,
    this.color = Neon.cpu,
    this.colors,
    this.segments = 20,
    this.vertical = false,
    this.thickness,
    this.length,
    this.semanticLabel,
  });

  final double? value;
  final Color color;
  final List<Color>? colors;
  final int segments;
  final bool vertical;

  /// Size across the segments (height of a horizontal strip).
  final double? thickness;

  /// Size along the segments; null = fill the available space.
  final double? length;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final painter = _LedPainter(
      value: value?.clamp(0.0, 1.0),
      color: color,
      colors: colors,
      segments: math.max(1, segments),
      vertical: vertical,
    );
    final t = thickness ?? (vertical ? 34.0 : 14.0);
    return Semantics(
      label: semanticLabel,
      value: value == null ? 'unknown' : '${(value! * 100).round()} percent',
      child: RepaintBoundary(
        child: SizedBox(
          width: vertical ? t : length,
          height: vertical ? length : t,
          child: CustomPaint(painter: painter, size: Size.infinite),
        ),
      ),
    );
  }
}

class _LedPainter extends CustomPainter {
  _LedPainter({required this.value, required this.color, required this.colors, required this.segments, required this.vertical});

  final double? value;
  final Color color;
  final List<Color>? colors;
  final int segments;
  final bool vertical;

  Color _colorAt(int i) {
    final c = colors;
    if (c == null || c.isEmpty) return color;
    if (c.length == 1) return c.first;
    final t = segments == 1 ? 0.0 : i / (segments - 1);
    if (identical(c, Neon.heat) || c.length == 3) {
      if (t < 0.6) return Color.lerp(c[0], c[1], t / 0.6)!;
      return Color.lerp(c[1], c[2], (t - 0.6) / 0.4)!;
    }
    final pos = t * (c.length - 1);
    final idx = pos.floor().clamp(0, c.length - 2);
    return Color.lerp(c[idx], c[idx + 1], pos - idx)!;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final along = vertical ? size.height : size.width;
    final across = vertical ? size.width : size.height;
    if (along <= 0 || across <= 0) return;
    final pad = math.min(3.0, across * 0.12);
    final gap = math.max(1.5, math.min(3.5, along / segments * 0.22));
    final seg = (along - gap * (segments - 1)) / segments;
    if (seg <= 0.5) return;
    final lit = value == null ? 0 : (value! * segments + 0.0001).floor().clamp(0, segments);
    // A non-zero value always lights at least one segment.
    final litCount = value != null && value! > 0 && lit == 0 ? 1 : lit;
    final radius = Radius.circular(math.min(3, seg * 0.25));
    final glow = Paint()..maskFilter = MaskFilter.blur(BlurStyle.normal, math.max(2.5, across * 0.16));
    final fill = Paint();
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var i = 0; i < segments; i++) {
      final start = i * (seg + gap);
      final rect = vertical
          ? Rect.fromLTWH(pad, size.height - start - seg, across - pad * 2, seg)
          : Rect.fromLTWH(start, pad, seg, across - pad * 2);
      final rr = RRect.fromRectAndRadius(rect, radius);
      final c = _colorAt(i);
      if (i < litCount) {
        glow.color = c.withValues(alpha: 0.55);
        canvas.drawRRect(rr.inflate(1.5), glow);
        fill.shader = LinearGradient(
          begin: vertical ? Alignment.centerLeft : Alignment.topCenter,
          end: vertical ? Alignment.centerRight : Alignment.bottomCenter,
          colors: [Color.lerp(c, Colors.white, 0.35)!, c, Color.lerp(c, Colors.black, 0.15)!],
          stops: const [0, 0.45, 1],
        ).createShader(rect);
        canvas.drawRRect(rr, fill);
        fill.shader = null;
        edge.color = Color.lerp(c, Colors.white, 0.5)!.withValues(alpha: 0.7);
        canvas.drawRRect(rr, edge);
      } else {
        fill.color = c.withValues(alpha: 0.13);
        canvas.drawRRect(rr, fill);
        edge.color = c.withValues(alpha: 0.10);
        canvas.drawRRect(rr, edge);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LedPainter old) =>
      old.value != value || old.color != color || old.segments != segments || old.vertical != vertical || old.colors != colors;
}

/// Vertical LED column with a coloured caption above and the value below
/// (the "CPU / Temp / GPU" columns of a summary panel).
class LedColumn extends StatelessWidget {
  const LedColumn({
    super.key,
    required this.label,
    required this.value,
    required this.text,
    this.color = Neon.cpu,
    this.colors,
    this.segments = 18,
    this.width = 34,
  });

  final String label;
  final double? value;
  final String text;
  final Color color;
  final List<Color>? colors;
  final int segments;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color), maxLines: 1),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: LedMeter(value: value, color: color, colors: colors, segments: segments, vertical: true, thickness: width, semanticLabel: label),
        ),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(text, style: Neon.value(context, size: 12, color: color, weight: FontWeight.w600), maxLines: 1),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Oscilloscope graphs
// ---------------------------------------------------------------------------

/// One line of a [ScopeGraph]. Either [values] (evenly spaced, oldest first)
/// or [points] (time, value). Null values leave a gap.
class ScopeSeries {
  const ScopeSeries({
    required this.color,
    this.values,
    this.points,
    this.label,
    this.fill = false,
    this.strokeWidth = 1.7,
    this.heatColored = false,
    this.max,
    this.min = 0,
  });

  final Color color;
  final List<double?>? values;
  final List<(DateTime, double?)>? points;
  final String? label;
  final bool fill;
  final double strokeWidth;

  /// Line colour follows its height: green low, yellow, red high.
  final bool heatColored;

  /// Own scale (e.g. temperature on the right axis); null = the graph's.
  final double? max;
  final double min;
}

/// Neon graph: dark grid, glowing line, soft fill, a marker at the right
/// edge at the newest value, gaps where nothing was measured.
class ScopeGraph extends StatelessWidget {
  const ScopeGraph({
    super.key,
    required this.series,
    this.maxY,
    this.minY = 0,
    this.color = Neon.cpu,
    this.from,
    this.to,
    this.capacity,
    this.height,
    this.gridDivisions = 4,
    this.leftLabels,
    this.rightLabels,
    this.marker = true,
    this.cursorX,
    this.cursorText,
    this.border = true,
  });

  final List<ScopeSeries> series;
  final double? maxY;
  final double minY;

  /// Grid and border colour.
  final Color color;
  final DateTime? from;
  final DateTime? to;

  /// For [ScopeSeries.values]: number of samples the width stands for (the
  /// newest sample is at the right edge); null = the longest series.
  final int? capacity;
  final double? height;
  final int gridDivisions;

  /// Labels top -> bottom drawn inside the left / right edge.
  final List<String>? leftLabels;
  final List<String>? rightLabels;
  final bool marker;

  /// 0..1 position of a read-out cursor, with its text.
  final double? cursorX;
  final List<(String, Color)>? cursorText;
  final bool border;

  @override
  Widget build(BuildContext context) {
    final painter = _ScopePainter(
      series: series,
      maxY: maxY,
      minY: minY,
      color: color,
      from: from,
      to: to,
      capacity: capacity,
      divisions: gridDivisions,
      leftLabels: leftLabels,
      rightLabels: rightLabels,
      marker: marker,
      cursorX: cursorX,
      cursorText: cursorText,
      border: border,
      textScale: MediaQuery.textScalerOf(context).scale(1),
      fontFamily: DefaultTextStyle.of(context).style.fontFamily,
    );
    return RepaintBoundary(
      child: SizedBox(height: height, child: CustomPaint(painter: painter, size: Size.infinite)),
    );
  }
}

class _ScopePainter extends CustomPainter {
  _ScopePainter({
    required this.series,
    required this.maxY,
    required this.minY,
    required this.color,
    required this.from,
    required this.to,
    required this.capacity,
    required this.divisions,
    required this.leftLabels,
    required this.rightLabels,
    required this.marker,
    required this.cursorX,
    required this.cursorText,
    required this.border,
    required this.textScale,
    required this.fontFamily,
  });

  final List<ScopeSeries> series;
  final double? maxY;
  final double minY;
  final Color color;
  final DateTime? from;
  final DateTime? to;
  final int? capacity;
  final int divisions;
  final List<String>? leftLabels;
  final List<String>? rightLabels;
  final bool marker;
  final double? cursorX;
  final List<(String, Color)>? cursorText;
  final bool border;
  final double textScale;

  /// Interface font for the labels (painters do not inherit text styles).
  final String? fontFamily;

  double _top() {
    if (maxY != null) return maxY!;
    var m = 0.0;
    for (final s in series) {
      if (s.max != null) continue;
      for (final v in s.values ?? const <double?>[]) {
        if (v != null && v > m) m = v;
      }
      for (final p in s.points ?? const <(DateTime, double?)>[]) {
        if (p.$2 != null && p.$2! > m) m = p.$2!;
      }
    }
    return m <= minY ? minY + 1 : minY + (m - minY) * 1.15;
  }

  (DateTime, DateTime)? _timeRange() {
    DateTime? a = from, b = to;
    if (a != null && b != null) return (a, b);
    for (final s in series) {
      for (final p in s.points ?? const <(DateTime, double?)>[]) {
        if (a == null || p.$1.isBefore(a)) a = p.$1;
        if (b == null || p.$1.isAfter(b)) b = p.$1;
      }
    }
    if (a == null || b == null) return null;
    if (!b.isAfter(a)) b = a.add(const Duration(seconds: 1));
    return (a, b);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 4 || size.height <= 4) return;
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(6));

    // Panel and grid.
    canvas.drawRRect(rr, Paint()..color = Color.alphaBlend(color.withValues(alpha: 0.045), const Color(0xFF07080A)));
    canvas.save();
    canvas.clipRRect(rr);
    final minor = Paint()
      ..color = color.withValues(alpha: 0.055)
      ..strokeWidth = 1;
    const cell = 12.0;
    for (var x = cell; x < size.width; x += cell) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), minor);
    }
    for (var y = size.height - cell; y > 0; y -= cell) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), minor);
    }
    final major = Paint()
      ..color = color.withValues(alpha: 0.13)
      ..strokeWidth = 1;
    for (var i = 1; i < divisions; i++) {
      final y = size.height * i / divisions;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), major);
    }

    final top = _top();
    final range = _timeRange();
    final markers = <(double, Color)>[];
    for (final s in series) {
      final sTop = s.max ?? top;
      final sMin = s.max != null ? s.min : minY;
      double yOf(double v) {
        final t = ((v - sMin) / (sTop - sMin)).clamp(0.0, 1.0);
        return size.height - 1.5 - t * (size.height - 3);
      }

      // Build runs of consecutive points (gaps split them).
      final runs = <List<Offset>>[];
      var run = <Offset>[];
      Offset? last;
      if (s.values != null) {
        final vals = s.values!;
        final cap = math.max(2, capacity ?? vals.length);
        final dx = size.width / (cap - 1);
        final offset = cap - vals.length;
        for (var i = 0; i < vals.length; i++) {
          final v = vals[i];
          if (v == null || v.isNaN) {
            if (run.isNotEmpty) runs.add(run);
            run = <Offset>[];
            continue;
          }
          final p = Offset((offset + i) * dx, yOf(v));
          run.add(p);
          last = p;
        }
      } else if (s.points != null && range != null) {
        final (a, b) = range;
        final span = b.difference(a).inMilliseconds.toDouble();
        final gapMs = math.max(span / 20, 180000);
        DateTime? prev;
        for (final pt in s.points!) {
          if (prev != null && pt.$1.difference(prev).inMilliseconds > gapMs) {
            if (run.isNotEmpty) runs.add(run);
            run = <Offset>[];
          }
          prev = pt.$1;
          final v = pt.$2;
          if (v == null || v.isNaN) {
            if (run.isNotEmpty) runs.add(run);
            run = <Offset>[];
            continue;
          }
          final x = (pt.$1.difference(a).inMilliseconds / span).clamp(0.0, 1.0) * size.width;
          final p = Offset(x, yOf(v));
          run.add(p);
          last = p;
        }
      }
      if (run.isNotEmpty) runs.add(run);

      final shader = s.heatColored
          ? LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: Neon.heat,
              stops: const [0, 0.6, 1],
            ).createShader(rect)
          : null;
      for (final r in runs) {
        if (r.isEmpty) continue;
        final path = Path()..moveTo(r.first.dx, r.first.dy);
        for (final p in r.skip(1)) {
          path.lineTo(p.dx, p.dy);
        }
        if (r.length == 1) path.lineTo(r.first.dx + 1, r.first.dy);
        if (s.fill) {
          final area = Path.from(path)
            ..lineTo(r.last.dx, size.height)
            ..lineTo(r.first.dx, size.height)
            ..close();
          canvas.drawPath(
            area,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [s.color.withValues(alpha: 0.34), s.color.withValues(alpha: 0.03)],
              ).createShader(rect),
          );
        }
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = s.strokeWidth * 3.2
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..color = s.color.withValues(alpha: 0.30)
            ..shader = shader
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5),
        );
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = s.strokeWidth
            ..strokeJoin = StrokeJoin.round
            ..strokeCap = StrokeCap.round
            ..color = Color.lerp(s.color, Colors.white, 0.18)!
            ..shader = shader,
        );
      }
      if (last != null && marker) markers.add((last.dy, s.heatColored ? Neon.heatAt(1 - last.dy / size.height) : s.color));
    }

    // Read-out cursor.
    if (cursorX != null) {
      final x = cursorX!.clamp(0.0, 1.0) * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()..color = Colors.white.withValues(alpha: 0.45));
      final lines = cursorText ?? const <(String, Color)>[];
      if (lines.isNotEmpty) {
        final painters = [
          for (final l in lines)
            TextPainter(
              text: TextSpan(text: l.$1, style: TextStyle(fontFamily: fontFamily, color: l.$2, fontSize: 11, fontWeight: FontWeight.w600)),
              textDirection: TextDirection.ltr,
              textScaler: TextScaler.linear(textScale),
            )..layout(maxWidth: 220),
        ];
        final w = painters.map((p) => p.width).reduce(math.max) + 12;
        final h = painters.fold<double>(0, (a, p) => a + p.height) + 8;
        var bx = x + 8;
        if (bx + w > size.width) bx = x - 8 - w;
        bx = bx.clamp(2.0, math.max(2.0, size.width - w - 2));
        final box = RRect.fromRectAndRadius(Rect.fromLTWH(bx, 4, w, h), const Radius.circular(5));
        canvas.drawRRect(box, Paint()..color = const Color(0xE6111318));
        canvas.drawRRect(
          box,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = color.withValues(alpha: 0.5),
        );
        var y = 8.0;
        for (final p in painters) {
          p.paint(canvas, Offset(bx + 6, y));
          y += p.height;
        }
      }
    }
    canvas.restore();

    if (border) {
      canvas.drawRRect(
        rr.deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = color.withValues(alpha: 0.55),
      );
    }

    // Markers: small white triangles at the right edge pointing at the newest value.
    for (final m in markers) {
      final y = m.$1.clamp(4.0, size.height - 4);
      final tri = Path()
        ..moveTo(size.width - 1, y - 5)
        ..lineTo(size.width - 8, y)
        ..lineTo(size.width - 1, y + 5)
        ..close();
      canvas.drawPath(tri, Paint()..color = Colors.white);
      canvas.drawPath(
        tri,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = m.$2.withValues(alpha: 0.9),
      );
    }

    // Axis labels.
    void labels(List<String>? texts, bool left) {
      if (texts == null || texts.isEmpty) return;
      for (var i = 0; i < texts.length; i++) {
        final tp = TextPainter(
          text: TextSpan(
            text: texts[i],
            style: TextStyle(fontFamily: fontFamily, fontSize: 10, color: color.withValues(alpha: 0.9), fontFeatures: tabularFigures),
          ),
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.linear(textScale),
        )..layout();
        final frac = texts.length == 1 ? 0.0 : i / (texts.length - 1);
        var y = frac * size.height - tp.height / 2;
        y = y.clamp(3.0, size.height - tp.height - 3);
        final x = left ? 6.0 : size.width - tp.width - 12;
        tp.paint(canvas, Offset(x, y));
      }
    }

    labels(leftLabels, true);
    labels(rightLabels, false);
  }

  @override
  bool shouldRepaint(covariant _ScopePainter old) => true;
}

// ---------------------------------------------------------------------------
// Panels
// ---------------------------------------------------------------------------

/// Dark panel tinted and bordered in [color], with a title, an optional big
/// value at the top right and a muted subtitle.
class NeonCard extends StatelessWidget {
  const NeonCard({
    super.key,
    required this.child,
    this.title,
    this.icon,
    this.color = Neon.cyan,
    this.value,
    this.valueColor,
    this.subtitle,
    this.onTap,
    this.padding = const EdgeInsets.fromLTRB(14, 12, 14, 12),
    this.titleSize = 16,
    this.actions = const [],
    this.tint = 0.07,
    this.metric = false,
  });

  final Widget child;

  /// True for metric panels (usage meters and graphs): their title uses the
  /// wide "TMOG" face. Other cards use the interface font.
  final bool metric;
  final String? title;
  final IconData? icon;
  final Color color;
  final String? value;
  final Color? valueColor;
  final String? subtitle;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double titleSize;
  final List<Widget> actions;

  /// Strength of the background tint (0 = plain panel).
  final double tint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final base = dark ? Neon.panel : theme.colorScheme.surfaceContainer;
    final header = title == null && value == null
        ? null
        : Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (icon != null) ...[Icon(icon, size: 18, color: color), const SizedBox(width: 9)],
              if (title != null)
                Expanded(
                  child: Text(
                    title!,
                    style: metric ? Neon.title(context, size: titleSize) : Neon.heading(context, size: titleSize),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else
                const Spacer(),
              ...actions,
              if (value != null) ...[
                const SizedBox(width: 8),
                Text(value!, style: Neon.value(context, size: titleSize + 1, color: valueColor ?? color)),
              ],
            ],
          );
    final body = Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ?header,
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(subtitle!, style: Neon.muted(context), maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
          if (header != null || subtitle != null) const SizedBox(height: 10),
          child,
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        // 1.6.0 (owner: "light with full color have most white look so this
        // mode can have few more colors"): light cards carry more of their
        // colour, as a soft wash from the top left, and a faint coloured
        // shadow. Dark is unchanged ("its perfect").
        color: dark ? Color.alphaBlend(color.withValues(alpha: tint), base) : null,
        gradient: dark
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.alphaBlend(color.withValues(alpha: tint * 2.2), base), Color.alphaBlend(color.withValues(alpha: tint * 0.9), base)],
              ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: dark ? 0.42 : 0.55)),
        boxShadow: dark
            ? [BoxShadow(color: color.withValues(alpha: 0.10), blurRadius: 14, spreadRadius: -2)]
            : [BoxShadow(color: color.withValues(alpha: 0.14), blurRadius: 12, spreadRadius: -4, offset: const Offset(0, 3))],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: onTap == null
            ? body
            : InkWell(borderRadius: BorderRadius.circular(10), onTap: onTap, child: body),
      ),
    );
  }
}

/// Muted label above a bold value ("Uptime / 5:14:51").
class NeonStat extends StatelessWidget {
  const NeonStat({super.key, required this.label, required this.value, this.color});
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: Neon.muted(context, size: 11.5), maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
        Text(value, style: Neon.value(context, size: 16, color: color), maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
    );
  }
}

/// Coloured legend entry ("— Utilization").
class NeonLegend extends StatelessWidget {
  const NeonLegend({super.key, required this.items});
  final List<(String, Color)> items;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 14,
      runSpacing: 4,
      children: [
        for (final i in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 12,
                height: 3,
                decoration: BoxDecoration(
                  color: i.$2,
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: [BoxShadow(color: i.$2.withValues(alpha: 0.7), blurRadius: 4)],
                ),
              ),
              const SizedBox(width: 6),
              Text(i.$1, style: TextStyle(fontSize: 11.5, color: i.$2, fontWeight: FontWeight.w600)),
            ],
          ),
      ],
    );
  }
}

/// Thin bar at the bottom of a page: a status dot and short facts.
class NeonStatusBar extends StatelessWidget {
  const NeonStatusBar({super.key, required this.ok, required this.text, this.trailing, this.floating = false});
  final bool ok;
  final String text;
  final String? trailing;

  /// True inside a floating glass panel: no background or top line.
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = ok ? Neon.cpu : Neon.thermal;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: floating
          ? null
          : BoxDecoration(
              color: theme.brightness == Brightness.dark ? const Color(0xFF0A0B0E) : theme.colorScheme.surfaceContainerHigh,
              border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant)),
            ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: c.withValues(alpha: 0.8), blurRadius: 6)],
            ),
          ),
          const SizedBox(width: 8),
          Icon(ok ? Icons.check : Icons.warning_amber_rounded, size: 13, color: c),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: Neon.muted(context, size: 12), maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (trailing != null)
            Text(trailing!, style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12, color: Neon.cyan.withValues(alpha: 0.85))),
        ],
      ),
    );
  }
}
