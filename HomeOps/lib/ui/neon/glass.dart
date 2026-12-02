import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_log.dart';
import '../theme.dart';
import 'neon.dart';

/// "Liquid Glass": the floating, see-through bars of Apple's current design,
/// drawn by the app itself (no package).
///
/// Where the device runs Flutter's Impeller renderer (Android 10 and newer,
/// Windows) a small GPU program (shaders/liquid_glass.frag) shows the page
/// behind the glass clear in the middle and bends it like a lens along the
/// rounded edge, as iOS 27 does. Elsewhere (for example Android 9 on the
/// Fire HD 10 Plus) the page is blurred instead. A transparency slider
/// ([GlassStyle.tint], like iOS 27's) goes from clear to fully tinted.

/// Loads the refraction program once at start.
abstract final class LiquidGlass {
  static ui.FragmentProgram? _program;

  /// Whether refraction is used on this device.
  static bool get refraction => _program != null && ui.ImageFilter.isShaderFilterSupported;

  static Future<void> precache() async {
    if (_program != null) return;
    try {
      if (!ui.ImageFilter.isShaderFilterSupported) {
        log.i('glass', 'Shader filters not supported here: blurred glass');
        return;
      }
      _program = await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
      log.i('glass', 'Liquid Glass refraction ready');
    } catch (e) {
      log.w('glass', 'Refraction unavailable, using blur', e);
    }
  }
}

/// The user's glass settings, provided at the root of the app.
class GlassStyle extends InheritedWidget {
  const GlassStyle({super.key, required this.tint, required this.reduce, required super.child});

  /// 0 = clear glass, 1 = fully tinted.
  final double tint;

  /// Solid bars instead of glass.
  final bool reduce;

  static const fallback = (tint: 0.25, reduce: false);

  static ({double tint, bool reduce}) of(BuildContext context) {
    final s = context.dependOnInheritedWidgetOfExactType<GlassStyle>();
    final reduce = (s?.reduce ?? false) || MediaQuery.maybeHighContrastOf(context) == true;
    return (tint: s?.tint ?? fallback.tint, reduce: reduce);
  }

  @override
  bool updateShouldNotify(GlassStyle oldWidget) => oldWidget.tint != tint || oldWidget.reduce != reduce;
}

/// How a glass panel is drawn for a slider position.
@immutable
class GlassLook {
  const GlassLook({
    required this.tintAlpha,
    required this.blur,
    required this.refraction,
    required this.saturation,
    required this.solid,
    this.labelBlur = 0,
    this.labelTone = 0,
  });

  /// Opacity of the tint layer.
  final double tintAlpha;

  /// Blur of the page behind (logical pixels).
  final double blur;

  /// Bend the page at the rim.
  final bool refraction;
  final double saturation;
  final bool solid;

  /// Tab bars only: a small blur (Gaussian sigma, logical pixels) of the
  /// page right behind each icon and label, so they stay readable on clear
  /// glass. 0 = none.
  final double labelBlur;

  /// Tab bars only: lightens (> 0) or darkens (< 0) the page a little in the
  /// same area (0.1 = 10 %).
  final double labelTone;

  /// The look for slider position [tint] (0 clear .. 1 tinted).
  static GlassLook forTint(double tint, {required bool dark, required bool reduce, required bool refractionAvailable}) {
    final t = tint.clamp(0.0, 1.0);
    // Solid means opaque: nothing behind the bar shows through.
    if (reduce) return const GlassLook(tintAlpha: 1, blur: 0, refraction: false, saturation: 1, solid: true);
    if (refractionAvailable) {
      // Clear glass is not blurred at all (the page behind is seen exactly,
      // bent only at the rim, like iOS); the slider adds frost and tint.
      // Only right behind a tab bar's icons and labels the page is softened
      // a little (owner, 1.4.0: on fully clear glass they were hard to
      // read); this fades out as the slider adds frost.
      // 1.5.0: softer and lighter (owner: 1.4.0's was "pixelated and much
      // more blurred" than he liked).
      final clear = (1 - t * 2).clamp(0.0, 1.0);
      return GlassLook(
        tintAlpha: (dark ? 0.08 : 0.14) + t * (dark ? 0.62 : 0.58),
        blur: t * 9.8,
        refraction: true,
        saturation: 1.55 - 0.35 * t,
        solid: false,
        labelBlur: 1.2 * clear,
        labelTone: (dark ? -0.06 : 0.07) * clear,
      );
    }
    return GlassLook(
      tintAlpha: (dark ? 0.2 : 0.3) + t * (dark ? 0.55 : 0.5),
      blur: 6 + t * 14,
      refraction: false,
      saturation: 1.8 - 0.5 * t,
      solid: false,
    );
  }
}

/// Marks the pages under the phone layout's floating glass tab bar. The
/// space the bar covers is in `MediaQuery.paddingOf(context).bottom`.
class GlassBarScope extends InheritedWidget {
  const GlassBarScope({super.key, required super.child});

  /// True when a floating glass bar covers the bottom of the page.
  static bool present(BuildContext context) => context.dependOnInheritedWidgetOfExactType<GlassBarScope>() != null;

  @override
  bool updateShouldNotify(GlassBarScope oldWidget) => false;
}

/// Colour matrix that changes saturation (1 = unchanged).
ColorFilter _saturation(double s) {
  const r = 0.2126, g = 0.7152, b = 0.0722;
  final ir = (1 - s) * r, ig = (1 - s) * g, ib = (1 - s) * b;
  return ColorFilter.matrix(<double>[
    ir + s, ig, ib, 0, 0, //
    ir, ig + s, ib, 0, 0,
    ir, ig, ib + s, 0, 0,
    0, 0, 0, 1, 0,
  ]);
}

/// Where a glass tab bar's icons and labels are (1.6.0), so that the page
/// is softened only right behind them (owner: "The focus ares is bit larger
/// than icons ... reduce the area of blur"), and which tab to leave out (the
/// selected one sits in its own glass drop). Logical pixels, from the top
/// left of the glass.
@immutable
class TabLabels {
  const TabLabels({
    required this.widths,
    required this.iconY,
    required this.iconRadius,
    required this.textY,
    required this.textHalfHeight,
    this.skipX,
    this.skipHalfWidth = 0,
  });

  /// Label width of each tab (at most 6 tabs).
  final List<double> widths;
  final double iconY;
  final double iconRadius;
  final double textY;
  final double textHalfHeight;

  /// Centre and half width of the selected drop (null = none).
  final double? skipX;
  final double skipHalfWidth;

  /// Margin around a label's text.
  static const textPad = 4.0;

  double halfWidth(int i) => i < widths.length ? widths[i] / 2 + textPad : 0;

  String get key => '${widths.map((w) => w.toStringAsFixed(1)).join(',')}|$iconY|$iconRadius|$textY|$textHalfHeight|$skipX|$skipHalfWidth';
}

/// A glass panel over whatever is behind it.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(26)),
    this.live = true,
    this.shadow = true,
    this.tabs = 0,
    this.legible = false,
    this.tabLabels,
  });

  /// For a tab bar (1.6.0): soften only right behind each icon and label,
  /// leaving out the selected tab. Null: one area per tab.
  final TabLabels? tabLabels;

  final Widget child;
  final BorderRadius borderRadius;

  /// Whether something can be behind the glass (a page scrolling under it).
  /// False only tints, which looks the same over a still background.
  final bool live;
  final bool shadow;

  /// For a tab bar: the number of equally wide tabs (icon above label,
  /// centred), whose backgrounds get [GlassLook.labelBlur]. 0 = not a tab bar.
  final int tabs;

  /// The same softening behind the whole content (a bar with one line of
  /// text, like the start page's status line).
  final bool legible;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final style = GlassStyle.of(context);
    final look = GlassLook.forTint(style.tint, dark: dark, reduce: style.reduce, refractionAvailable: LiquidGlass.refraction);
    final tint = dark ? const Color(0xFF181C24) : Colors.white;
    Widget body = DecoratedBox(
      decoration: look.solid
          // Reduce transparency: one opaque colour, nothing shows through
          // (1.3.0 kept a see-through gradient here).
          ? BoxDecoration(color: dark ? const Color(0xFF181C24) : const Color(0xFFF4F5F7))
          : BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [tint.withValues(alpha: look.tintAlpha * 0.8), tint.withValues(alpha: look.tintAlpha)],
              ),
            ),
      child: CustomPaint(painter: look.solid ? null : _GlassSheenPainter(borderRadius, dark), child: child),
    );
    if (live && !look.solid) {
      if (look.refraction) {
        body = _RefractingGlass(
          borderRadius: borderRadius,
          blur: look.blur,
          saturation: look.saturation,
          tabs: legible ? 1 : tabs,
          labelFull: legible,
          labelBlur: tabs > 0 || legible ? look.labelBlur : 0,
          labelTone: tabs > 0 || legible ? look.labelTone : 0,
          hug: legible ? null : tabLabels,
          child: body,
        );
      } else {
        body = ClipRRect(
          borderRadius: borderRadius,
          child: BackdropFilter(
            filter: ui.ImageFilter.compose(
              outer: ui.ImageFilter.blur(sigmaX: look.blur, sigmaY: look.blur, tileMode: TileMode.mirror),
              inner: _saturation(look.saturation),
            ),
            child: body,
          ),
        );
      }
    } else {
      body = ClipRRect(borderRadius: borderRadius, child: body);
    }
    return CustomPaint(
      painter: shadow ? _GlassShadowPainter(borderRadius, dark) : null,
      foregroundPainter: _GlassRimPainter(borderRadius, dark, look.solid),
      child: body,
    );
  }
}

/// Clips to the glass shape and runs the refraction program on the page
/// behind it.
class _RefractingGlass extends SingleChildRenderObjectWidget {
  const _RefractingGlass({
    required this.borderRadius,
    required this.blur,
    required this.saturation,
    this.tabs = 0,
    this.labelFull = false,
    this.labelBlur = 0,
    this.labelTone = 0,
    this.hug,
    super.child,
  });
  final BorderRadius borderRadius;
  final double blur;
  final double saturation;
  final int tabs;
  final bool labelFull;
  final double labelBlur;
  final double labelTone;
  final TabLabels? hug;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderRefractingGlass(
        borderRadius: borderRadius,
        blur: blur,
        saturation: saturation,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      )
        .._tabs = tabs
        .._labelFull = labelFull
        .._labelBlur = labelBlur
        .._labelTone = labelTone
        .._hug = hug;

  @override
  void updateRenderObject(BuildContext context, _RenderRefractingGlass renderObject) {
    renderObject
      ..borderRadius = borderRadius
      ..blur = blur
      ..saturation = saturation
      ..devicePixelRatio = MediaQuery.devicePixelRatioOf(context)
      ..labels(tabs, labelBlur, labelTone, full: labelFull, hug: hug);
  }
}

class _RenderRefractingGlass extends RenderProxyBox {
  _RenderRefractingGlass({required BorderRadius borderRadius, required double blur, required double saturation, required double devicePixelRatio})
      : _borderRadius = borderRadius,
        _blur = blur,
        _saturation = saturation,
        _dpr = devicePixelRatio;

  int _tabs = 0;
  bool _labelFull = false;
  double _labelBlur = 0;
  double _labelTone = 0;
  TabLabels? _hug;
  void labels(int tabs, double blur, double tone, {bool full = false, TabLabels? hug}) {
    if (tabs == _tabs && blur == _labelBlur && tone == _labelTone && full == _labelFull && hug?.key == _hug?.key) return;
    _tabs = tabs;
    _labelFull = full;
    _labelBlur = blur;
    _labelTone = tone;
    _hug = hug;
    markNeedsPaint();
  }

  BorderRadius _borderRadius;
  set borderRadius(BorderRadius v) {
    if (v == _borderRadius) return;
    _borderRadius = v;
    markNeedsPaint();
  }

  double _blur;
  set blur(double v) {
    if (v == _blur) return;
    _blur = v;
    markNeedsPaint();
  }

  double _saturation;
  set saturation(double v) {
    if (v == _saturation) return;
    _saturation = v;
    markNeedsPaint();
  }

  double _dpr;
  set devicePixelRatio(double v) {
    if (v == _dpr) return;
    _dpr = v;
    markNeedsPaint();
  }

  ui.FragmentShader? _shader;
  ui.ImageFilter? _filter;
  String? _key;
  final LayerHandle<BackdropFilterLayer> _backdrop = LayerHandle<BackdropFilterLayer>();

  @override
  bool get alwaysNeedsCompositing => child != null;

  /// Builds the filter for the current position and size; reused while
  /// nothing changes (uniforms are copied when a filter is created).
  ui.ImageFilter _filterFor(Offset origin) {
    final radius = math.min(_borderRadius.topLeft.x, math.min(size.width, size.height) / 2);
    final band = math.min(22.0, math.min(size.width, size.height) * 0.42);
    const amount = 16.0;
    final key = '${origin.dx.round()}|${origin.dy.round()}|${size.width}|${size.height}|$radius|$_blur|$_saturation|$_dpr'
        '|$_tabs|$_labelFull|$_labelBlur|$_labelTone|${_hug?.key}';
    if (key == _key && _filter != null) return _filter!;
    final s = LiquidGlass._program!.fragmentShader();
    var i = 0;
    void f(double v) => s.setFloat(i++, v);
    f(0); // uSize, set by the engine
    f(0);
    f(origin.dx * _dpr);
    f(origin.dy * _dpr);
    f(size.width * _dpr);
    f(size.height * _dpr);
    f(radius * _dpr);
    f(band * _dpr);
    f(amount * _dpr);
    f(0.08); // uDispersion
    f(_saturation);
    // Behind the icon + label of each tab (an icon above a short label,
    // centred in equal slots): a soft-edged area that ends well before the
    // next tab.
    final tabs = _labelBlur > 0 ? _tabs : 0;
    final slot = tabs > 0 ? size.width / tabs : 0.0;
    // 1.6.0: hugging the icons and labels, with a narrower soft edge.
    final hug = !_labelFull && tabs > 0 ? _hug : null;
    final feather = hug != null ? 5.0 : 8.0;
    f(tabs.toDouble()); // uTabs
    if (_labelFull) {
      // The whole content area, with the soft edge inside the glass.
      f(math.max(10.0, size.width / 2 - feather - 4) * _dpr); // uLabel
      f(math.max(4.0, size.height / 2 - feather / 2 - 3) * _dpr);
    } else {
      f((slot / 2 - feather - 1).clamp(10.0, 30.0) * _dpr); // uLabel
      f(math.min(19.0, size.height / 2 - 4) * _dpr);
    }
    f(feather * _dpr); // uFeather
    f(tabs > 0 ? _labelBlur * _dpr : 0); // uLegible
    f(tabs > 0 ? _labelTone : 0); // uTone
    f(hug != null ? 1 : 0); // uShape
    f((hug?.iconY ?? 0) * _dpr); // uIconText
    f((hug?.iconRadius ?? 0) * _dpr);
    f((hug?.textY ?? 0) * _dpr);
    f((hug?.textHalfHeight ?? 0) * _dpr);
    for (var t = 0; t < 6; t++) {
      f((hug?.halfWidth(t) ?? 0) * _dpr); // uTextW0 (tabs 0-3), uTextW1 (4-5)
    }
    f((hug?.skipX ?? 0) * _dpr); // uSkip
    f(hug?.skipX == null ? 0 : hug!.skipHalfWidth * _dpr);
    final shaderFilter = ui.ImageFilter.shader(s);
    final filter = _blur > 0.05
        ? ui.ImageFilter.compose(outer: ui.ImageFilter.blur(sigmaX: _blur, sigmaY: _blur, tileMode: TileMode.mirror), inner: shaderFilter)
        : shaderFilter;
    _shader?.dispose();
    _shader = s;
    _filter = filter;
    _key = key;
    return filter;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    final filter = _filterFor(localToGlobal(Offset.zero));
    final rrect = _borderRadius.toRRect(Offset.zero & size);
    layer = context.pushClipRRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      rrect,
      (ctx, off) {
        _backdrop.layer ??= BackdropFilterLayer();
        _backdrop.layer!.filter = filter;
        ctx.pushLayer(_backdrop.layer!, super.paint, off);
      },
      oldLayer: layer as ClipRRectLayer?,
    );
  }

  @override
  void dispose() {
    _backdrop.layer = null;
    _shader?.dispose();
    super.dispose();
  }
}

/// Only the refraction (no tint, sheen or rim), for the render test;
/// optionally with the tab bar's label blur.
@visibleForTesting
Widget refractionOnlyForTesting({
  required BorderRadius borderRadius,
  required Widget child,
  int tabs = 0,
  bool labelFull = false,
  double labelBlur = 0,
  double labelTone = 0,
  TabLabels? tabLabels,
}) =>
    _RefractingGlass(borderRadius: borderRadius, blur: 0, saturation: 1, tabs: tabs, labelFull: labelFull, labelBlur: labelBlur, labelTone: labelTone, hug: tabLabels, child: child);

/// Soft shadow around (never under) a glass panel, so the glass stays clear.
class _GlassShadowPainter extends CustomPainter {
  _GlassShadowPainter(this.radius, this.dark);
  final BorderRadius radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      radius.toRRect(Offset.zero & size),
      Paint()
        ..color = Colors.black.withValues(alpha: dark ? 0.5 : 0.14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.outer, 12),
    );
  }

  @override
  bool shouldRepaint(_GlassShadowPainter old) => old.dark != dark || old.radius != radius;
}

/// Light from above: a faint sheen over the upper half.
class _GlassSheenPainter extends CustomPainter {
  _GlassSheenPainter(this.radius, this.dark);
  final BorderRadius radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(
      radius.toRRect(rect),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.center,
          colors: [Colors.white.withValues(alpha: dark ? 0.07 : 0.26), Colors.white.withValues(alpha: 0)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_GlassSheenPainter old) => old.dark != dark || old.radius != radius;
}

/// The rim: bright along the top edge, faint at the sides and a little
/// brighter again at the bottom, where light leaves the glass.
class _GlassRimPainter extends CustomPainter {
  _GlassRimPainter(this.radius, this.dark, this.solid);
  final BorderRadius radius;
  final bool dark;
  final bool solid;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final w = Colors.white;
    final k = solid ? 0.5 : 1.0;
    canvas.drawRRect(
      radius.toRRect(rect).deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [w.withValues(alpha: 0.42 * k), w.withValues(alpha: 0.09 * k), w.withValues(alpha: 0.05 * k), w.withValues(alpha: 0.18 * k)]
              : [w.withValues(alpha: 0.95 * k), w.withValues(alpha: 0.5 * k), w.withValues(alpha: 0.4 * k), w.withValues(alpha: 0.75 * k)],
          stops: const [0, 0.35, 0.7, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_GlassRimPainter old) => old.dark != dark || old.radius != radius || old.solid != solid;
}

/// The lighter glass drop that marks the selected item.
class GlassBubble extends StatelessWidget {
  const GlassBubble({super.key, this.radius = 999});
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final w = Colors.white;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark ? [w.withValues(alpha: 0.18), w.withValues(alpha: 0.07)] : [w.withValues(alpha: 0.98), w.withValues(alpha: 0.7)],
        ),
        border: Border.all(color: w.withValues(alpha: dark ? 0.24 : 0.95), width: 0.8),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.25 : 0.08), blurRadius: 8, offset: const Offset(0, 2))],
      ),
    );
  }
}

/// A glass-coloured tile without its own blur, for use on top of a surface
/// that is already blurred (the tiles of the "More" page).
class GlassTile extends StatelessWidget {
  const GlassTile({super.key, required this.child, this.onTap, this.radius = 20});
  final Widget child;
  final VoidCallback? onTap;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final w = Colors.white;
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark ? [w.withValues(alpha: 0.12), w.withValues(alpha: 0.04)] : [w.withValues(alpha: 0.9), w.withValues(alpha: 0.6)],
        ),
        border: Border.all(color: w.withValues(alpha: dark ? 0.17 : 0.95), width: 0.8),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(borderRadius: r, onTap: onTap, splashFactory: NoSplash.splashFactory, child: child),
      ),
    );
  }
}

/// Soft coloured light behind the floating glass sidebar, so the glass has
/// something to bend. [mood] tints it: all well (green), attention (amber).
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key, this.attention = false});
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final a = dark ? 1.0 : 0.8;
    Widget blob(Alignment at, double radius, Color c, double alpha) => DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(center: at, radius: radius, colors: [c.withValues(alpha: alpha * a), c.withValues(alpha: 0)]),
          ),
        );
    return Stack(
      fit: StackFit.expand,
      children: [
        blob(const Alignment(-1.05, -0.9), 0.75, Neon.cyan, 0.34),
        blob(const Alignment(-0.9, 0.05), 0.55, attention ? Neon.thermal : Neon.cpu, 0.20),
        blob(const Alignment(-1.0, 0.95), 0.8, AppColors.violet, 0.30),
      ],
    );
  }
}

/// One destination of a [GlassTabBar].
class GlassTabItem {
  const GlassTabItem({required this.icon, required this.selectedIcon, required this.label});
  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// The phone layout's floating glass tab bar: a capsule above the bottom
/// edge, with a glass drop that slides to the selected item. Used as a
/// Scaffold's `bottomNavigationBar` with `extendBody: true`, so the page
/// scrolls on underneath it.
///
/// Besides tapping, a finger can slide along the bar (straight away, or
/// after touching and holding): the drop follows the finger, and the item
/// under the finger opens when it is lifted.
class GlassTabBar extends StatefulWidget {
  const GlassTabBar({super.key, required this.items, required this.selectedIndex, required this.onSelected});

  final List<GlassTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Height of the capsule.
  static const double barHeight = 62;

  /// How long a finger rests on the bar before it may also move up and
  /// down while sliding (a sideways slide works at once).
  static const Duration holdToSlide = Duration(milliseconds: 280);

  @override
  State<GlassTabBar> createState() => _GlassTabBarState();
}

class _GlassTabBarState extends State<GlassTabBar> {
  /// Finger position along the capsule while sliding, else null.
  double? _slideX;

  /// The item under the finger while sliding.
  int? _hover;
  double _width = 1;

  int get _count => widget.items.length;

  int _indexAt(double x) => (x / (_width / _count)).floor().clamp(0, _count - 1);

  void _slideTo(double x, {bool start = false}) {
    final i = _indexAt(x);
    if (start || i != _hover) HapticFeedback.selectionClick();
    setState(() {
      _slideX = x.clamp(0.0, _width);
      _hover = i;
    });
  }

  void _slideEnd() {
    final i = _hover;
    setState(() {
      _slideX = null;
      _hover = null;
    });
    // Lifting the finger is a tap where it was lifted.
    if (i != null) widget.onSelected(i);
  }

  void _slideCancel() {
    if (_slideX == null) return;
    setState(() {
      _slideX = null;
      _hover = null;
    });
  }

  /// Where the icons and labels are, for the softening right behind them
  /// (1.6.0), and the selected drop, which is left out. Mirrors the layout
  /// of [_GlassTab]: an icon of 23 above a label of size 11, centred.
  TabLabels _tabLabels(BuildContext context, int selected) {
    final style = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle())
        .merge(TextStyle(fontSize: 11, height: 1.2, letterSpacing: uiTracking(11), fontWeight: FontWeight.w600));
    final scaler = MediaQuery.textScalerOf(context);
    final slot = _width / _count;
    final widths = <double>[];
    var textHeight = 13.2;
    for (final item in widget.items) {
      final tp = TextPainter(text: TextSpan(text: item.label, style: style), textDirection: TextDirection.ltr, textScaler: scaler, maxLines: 1)..layout();
      widths.add(math.min(tp.width, math.max(0.0, slot - 8)));
      textHeight = tp.height;
      tp.dispose();
    }
    const icon = 23.0, gap = 3.0;
    final top = (GlassTabBar.barHeight - (icon + gap + textHeight)) / 2;
    final sliding = _slideX != null;
    final skipX = sliding ? _slideX!.clamp(slot / 2, math.max(slot / 2, _width - slot / 2)).toDouble() : (selected + 0.5) * slot;
    return TabLabels(
      widths: widths,
      iconY: top + icon / 2,
      iconRadius: icon / 2 + 3,
      textY: top + icon + gap + textHeight / 2,
      textHalfHeight: textHeight / 2 + 1.5,
      // Not before the bar's width is known (first frame).
      skipX: _width > 1 ? skipX : null,
      skipHalfWidth: (slot - 8) / 2 * (sliding ? 1.12 : 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scrim = theme.scaffoldBackgroundColor;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final selected = widget.selectedIndex.clamp(0, _count - 1);
    final style = GlassStyle.of(context);
    final sliding = _slideX != null;
    return Stack(
      children: [
        // The page fades softly behind the bar, as on Apple systems; less so
        // with clear glass, so what is behind the bar stays visible.
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [scrim.withValues(alpha: 0), scrim.withValues(alpha: style.reduce ? 0.5 : 0.15 + 0.35 * style.tint.clamp(0.0, 1.0))],
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, math.max(10.0, bottom + 4)),
          child: Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: _count > 4 ? 520 : 460),
              child: SizedBox(
                height: GlassTabBar.barHeight,
                child: GlassSurface(
                  borderRadius: BorderRadius.circular(GlassTabBar.barHeight / 2),
                  tabs: _count,
                  tabLabels: _tabLabels(context, selected),
                  child: Material(
                    type: MaterialType.transparency,
                    child: LayoutBuilder(
                      builder: (context, c) {
                        if (c.maxWidth != _width) {
                          // The softening needs the bar's width: once more
                          // after the first layout (or a rotation).
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) setState(() {});
                          });
                        }
                        _width = c.maxWidth;
                        final w = c.maxWidth / _count;
                        final left = sliding ? (_slideX! - w / 2).clamp(0.0, c.maxWidth - w) : selected * w;
                        return RawGestureDetector(
                          behavior: HitTestBehavior.translucent,
                          gestures: {
                            // A sideways slide.
                            HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
                              () => HorizontalDragGestureRecognizer(debugOwner: this),
                              (r) => r
                                ..dragStartBehavior = DragStartBehavior.down
                                ..onStart = ((d) => _slideTo(d.localPosition.dx, start: true))
                                ..onUpdate = ((d) => _slideTo(d.localPosition.dx))
                                ..onEnd = ((_) => _slideEnd())
                                ..onCancel = _slideCancel,
                            ),
                            // Touch and hold, then move in any direction.
                            LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                              () => LongPressGestureRecognizer(duration: GlassTabBar.holdToSlide, debugOwner: this),
                              (r) => r
                                ..onLongPressStart = ((d) => _slideTo(d.localPosition.dx, start: true))
                                ..onLongPressMoveUpdate = ((d) => _slideTo(d.localPosition.dx))
                                ..onLongPressEnd = ((_) => _slideEnd())
                                ..onLongPressCancel = _slideCancel,
                            ),
                          },
                          child: Stack(
                            children: [
                              AnimatedPositioned(
                                // Follows the finger closely while sliding,
                                // then springs onto the chosen item.
                                duration: Duration(milliseconds: sliding ? 90 : 420),
                                curve: sliding ? Curves.easeOut : Curves.easeOutBack,
                                left: left + 4,
                                top: 4,
                                bottom: 4,
                                width: w - 8,
                                child: AnimatedScale(
                                  // The drop swells under the finger, as on iOS.
                                  scale: sliding ? 1.12 : 1,
                                  duration: const Duration(milliseconds: 160),
                                  curve: Curves.easeOutBack,
                                  child: const GlassBubble(),
                                ),
                              ),
                              Row(
                                children: [
                                  for (var i = 0; i < _count; i++)
                                    Expanded(
                                      child: _GlassTab(
                                        item: widget.items[i],
                                        selected: sliding ? i == _hover : i == selected,
                                        onTap: () => widget.onSelected(i),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _GlassTab extends StatefulWidget {
  const _GlassTab({required this.item, required this.selected, required this.onTap});
  final GlassTabItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_GlassTab> createState() => _GlassTabState();
}

class _GlassTabState extends State<_GlassTab> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = widget.selected ? theme.colorScheme.primary : theme.colorScheme.onSurface.withValues(alpha: 0.86);
    // Labels stay readable over bright content behind clear glass.
    final shadows = [Shadow(color: Colors.black.withValues(alpha: theme.brightness == Brightness.dark ? 0.55 : 0.0), blurRadius: 4)];
    // One button per destination for screen readers (and the emulator
    // tests, which find "Overview", "Servers", ... buttons).
    return Semantics(
      container: true,
      button: true,
      selected: widget.selected,
      label: widget.item.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: InkWell(
        onTap: widget.onTap,
        onHighlightChanged: (v) => setState(() => _pressed = v),
        customBorder: const StadiumBorder(),
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        hoverColor: Colors.white.withValues(alpha: 0.05),
        child: AnimatedScale(
          // The selected drop swells a little while pressed, as on iOS.
          scale: _pressed ? 1.08 : 1,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutBack,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(widget.selected ? widget.item.selectedIcon : widget.item.icon, size: 23, color: fg, shadows: shadows),
              const SizedBox(height: 3),
              Text(
                widget.item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.2,
                  letterSpacing: uiTracking(11),
                  fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                  shadows: shadows,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
