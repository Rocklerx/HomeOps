import 'dart:math' as math;

/// A light colour as HomeOps stores it (in scenes and the user's saved
/// colours): "warm" / "cool" / "red" (since 1.3), "k:2700" (a white, by
/// colour temperature in kelvin) or "rgb:ff8800" (any colour).
class LightColor {
  const LightColor(this.spec, this.name);
  final String spec;
  final String name;

  /// Whites from candle light to cool daylight. A bulb gets those within
  /// its own range.
  static const whites = [
    LightColor('k:2200', 'Candle'),
    LightColor('k:2700', 'Warm white'),
    LightColor('k:3000', 'Soft white'),
    LightColor('k:4000', 'Neutral white'),
    LightColor('k:5000', 'Daylight'),
    LightColor('k:6500', 'Cool daylight'),
  ];

  /// Colours for bulbs that can show colours.
  static const colours = [
    LightColor('rgb:ff0000', 'Red'),
    LightColor('rgb:ff5500', 'Orange'),
    LightColor('rgb:ffaa00', 'Amber'),
    LightColor('rgb:ffe500', 'Yellow'),
    LightColor('rgb:99ff00', 'Lime'),
    LightColor('rgb:00ff40', 'Green'),
    LightColor('rgb:00ffbb', 'Mint'),
    LightColor('rgb:00d5ff', 'Sky blue'),
    LightColor('rgb:0040ff', 'Blue'),
    LightColor('rgb:6a00ff', 'Indigo'),
    LightColor('rgb:bb00ff', 'Purple'),
    LightColor('rgb:ff00aa', 'Pink'),
  ];

  /// The colour temperature of [spec] in kelvin, or null if it is not a
  /// white.
  static int? kelvin(String? spec) {
    switch (spec) {
      case 'warm':
        return 2700;
      case 'cool':
        return 5000;
    }
    if (spec == null || !spec.startsWith('k:')) return null;
    final k = int.tryParse(spec.substring(2));
    return k == null || k < 1000 || k > 12000 ? null : k;
  }

  /// Red, green and blue (0-255) of [spec] if it is a colour, else null.
  static List<int>? rgb(String? spec) {
    if (spec == 'red') return const [255, 0, 0];
    if (spec == null || !spec.startsWith('rgb:') || spec.length != 10) return null;
    final v = int.tryParse(spec.substring(4), radix: 16);
    if (v == null) return null;
    return [(v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff];
  }

  static bool isValid(String? spec) => kelvin(spec) != null || rgb(spec) != null;

  /// "rgb:ff8800" for 255, 136, 0.
  static String fromRgb(int r, int g, int b) =>
      'rgb:${[r, g, b].map((x) => x.clamp(0, 255).toRadixString(16).padLeft(2, '0')).join()}';

  /// A name for [spec]: a preset's name, "3500 K white" or "#FF8800".
  static String label(String? spec) {
    if (spec == null || spec.isEmpty) return 'Keep the colour';
    switch (spec) {
      case 'warm':
        return 'Warm white';
      case 'cool':
        return 'Cool white';
      case 'red':
        return 'Red';
    }
    for (final c in [...whites, ...colours]) {
      if (c.spec == spec) return c.name;
    }
    final k = kelvin(spec);
    if (k != null) return '$k K white';
    final c = rgb(spec);
    if (c != null) return '#${spec.substring(4).toUpperCase()}';
    return spec;
  }

  /// Red, green and blue for showing [spec] on screen (a white as the
  /// colour of its temperature).
  static List<int>? display(String? spec) {
    final c = rgb(spec);
    if (c != null) return c;
    final k = kelvin(spec);
    return k == null ? null : kelvinToRgb(k);
  }

  /// Approximate colour of light at [kelvin] (after Tanner Helland's fit of
  /// the black-body colours), for bulbs that only take colours.
  static List<int> kelvinToRgb(int kelvin) {
    final t = kelvin.clamp(1000, 40000) / 100.0;
    double r, g, b;
    if (t <= 66) {
      r = 255;
      g = 99.4708025861 * math.log(t) - 161.1195681661;
      b = t <= 19 ? 0 : 138.5177312231 * math.log(t - 10) - 305.0447927307;
    } else {
      r = 329.698727446 * math.pow(t - 60, -0.1332047592);
      g = 288.1221695283 * math.pow(t - 60, -0.0755148492);
      b = 255;
    }
    return [for (final v in [r, g, b]) v.round().clamp(0, 255)];
  }

  /// Colour from hue (0-360) and saturation (0-1) at full brightness (the
  /// bulb's brightness is set separately).
  static List<int> hsToRgb(double hue, double saturation) {
    final h = (hue % 360) / 60;
    final s = saturation.clamp(0.0, 1.0);
    final c = s;
    final x = c * (1 - ((h % 2) - 1).abs());
    final (r1, g1, b1) = switch (h.floor()) {
      0 => (c, x, 0.0),
      1 => (x, c, 0.0),
      2 => (0.0, c, x),
      3 => (0.0, x, c),
      4 => (x, 0.0, c),
      _ => (c, 0.0, x),
    };
    final m = 1 - s;
    return [for (final v in [r1, g1, b1]) ((v + m) * 255).round().clamp(0, 255)];
  }

  /// Hue (0-360) and saturation (0-1) of a colour.
  static (double, double) rgbToHs(List<int> c) {
    final r = c[0] / 255, g = c[1] / 255, b = c[2] / 255;
    final mx = math.max(r, math.max(g, b)), mn = math.min(r, math.min(g, b));
    final d = mx - mn;
    double h = 0;
    if (d > 0) {
      if (mx == r) {
        h = 60 * (((g - b) / d) % 6);
      } else if (mx == g) {
        h = 60 * ((b - r) / d + 2);
      } else {
        h = 60 * ((r - g) / d + 4);
      }
    }
    return ((h + 360) % 360, mx == 0 ? 0 : d / mx);
  }
}
