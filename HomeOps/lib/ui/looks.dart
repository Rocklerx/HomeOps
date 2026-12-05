import 'package:material_ui/material_ui.dart';

/// The colours of one look in one brightness.
@immutable
class LookPalette {
  const LookPalette({
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.tertiary,
    required this.bg,
    required this.low,
    required this.surface,
    required this.high,
    required this.highest,
    required this.outline,
    required this.outlineVariant,
    required this.cardBorder,
    required this.inputFill,
    required this.text,
    required this.textMuted,
  });

  final Color primary;
  final Color onPrimary;
  final Color secondary;
  final Color tertiary;

  /// The page background (surfaceContainerLowest).
  final Color bg;
  final Color low;

  /// Cards and bars (surface, surfaceContainer).
  final Color surface;
  final Color high;
  final Color highest;
  final Color outline;
  final Color outlineVariant;
  final Color cardBorder;
  final Color inputFill;
  final Color text;
  final Color textMuted;
}

/// The look of the whole app (1.7.0, owner: "Also make more UI look an
/// appearances for the app"), in Settings > Display. Neon is the look since
/// 1.0 and stays exactly as it was; the others change the page colours, the
/// accent colour and (if wanted) put a soft light behind the pages. The
/// colour modes (green, amber, ... red night) still go on top.
@immutable
class AppLook {
  const AppLook({required this.key, required this.name, required this.blurb, required this.dark, required this.light, this.glow});

  final String key;
  final String name;
  final String blurb;
  final LookPalette dark;
  final LookPalette light;

  /// The soft light behind the pages (null: none).
  final Color? glow;

  LookPalette of(Brightness b) => b == Brightness.dark ? dark : light;

  static AppLook byKey(String? key) => all.where((l) => l.key == key).firstOrNull ?? neon;

  /// The look until 1.7.0 (the values of buildTheme before looks existed).
  static const neon = AppLook(
    key: 'neon',
    name: 'Neon',
    blurb: 'Near black with blue, the look since 1.0',
    dark: LookPalette(
      primary: Color(0xFF4C8DFF),
      onPrimary: Colors.white,
      secondary: Color(0xFF22C3A6),
      tertiary: Color(0xFFA78BFA),
      bg: Color(0xFF08090B),
      low: Color(0xFF0F141E),
      surface: Color(0xFF0E1014),
      high: Color(0xFF15181D),
      highest: Color(0xFF1C2027),
      outline: Color(0xFF3A4558),
      outlineVariant: Color(0xFF23272E),
      cardBorder: Color(0xFF2A2F37),
      inputFill: Color(0xFF15181D),
      text: Color(0xFFE8EAEE),
      textMuted: Color(0xFF9AA1AC),
    ),
    light: LookPalette(
      primary: Color(0xFF4C8DFF),
      onPrimary: Colors.white,
      secondary: Color(0xFF22C3A6),
      tertiary: Color(0xFFA78BFA),
      bg: Color(0xFFF4F6FA),
      low: Color(0xFFF8FAFC),
      surface: Color(0xFFFFFFFF),
      high: Color(0xFFF1F4F9),
      highest: Color(0xFFE8EDF5),
      outline: Color(0xFFC3CBD8),
      outlineVariant: Color(0xFFDDE3EC),
      cardBorder: Color(0xFFDDE3EC),
      inputFill: Color(0xFFF8FAFC),
      text: Color(0xFF0F172A),
      textMuted: Color(0xFF5B6476),
    ),
  );

  static const all = [
    neon,
    AppLook(
      key: 'midnight',
      name: 'Midnight',
      blurb: 'Deep navy with periwinkle',
      glow: Color(0xFF3B4BFF),
      dark: LookPalette(
        primary: Color(0xFF7C8CFF),
        onPrimary: Color(0xFF0B1033),
        secondary: Color(0xFF5EEAD4),
        tertiary: Color(0xFFC4B5FD),
        bg: Color(0xFF060A17),
        low: Color(0xFF0A1020),
        surface: Color(0xFF0C1224),
        high: Color(0xFF121A31),
        highest: Color(0xFF19223D),
        outline: Color(0xFF39466A),
        outlineVariant: Color(0xFF202A45),
        cardBorder: Color(0xFF26314F),
        inputFill: Color(0xFF121A31),
        text: Color(0xFFE6EAF5),
        textMuted: Color(0xFF98A2BC),
      ),
      light: LookPalette(
        primary: Color(0xFF4F5BD5),
        onPrimary: Colors.white,
        secondary: Color(0xFF0D9488),
        tertiary: Color(0xFF7C3AED),
        bg: Color(0xFFEEF1FA),
        low: Color(0xFFF5F7FC),
        surface: Color(0xFFFFFFFF),
        high: Color(0xFFE9EDF8),
        highest: Color(0xFFDFE5F4),
        outline: Color(0xFFB9C2DB),
        outlineVariant: Color(0xFFD5DCEE),
        cardBorder: Color(0xFFD5DCEE),
        inputFill: Color(0xFFF5F7FC),
        text: Color(0xFF101632),
        textMuted: Color(0xFF545E7C),
      ),
    ),
    AppLook(
      key: 'graphite',
      name: 'Graphite',
      blurb: 'Calm grey with orange, like iOS',
      dark: LookPalette(
        primary: Color(0xFFFF9F0A),
        onPrimary: Color(0xFF1C1C1E),
        secondary: Color(0xFF64D2FF),
        tertiary: Color(0xFFBF5AF2),
        bg: Color(0xFF111113),
        low: Color(0xFF161618),
        surface: Color(0xFF1C1C1E),
        high: Color(0xFF242427),
        highest: Color(0xFF2C2C2E),
        outline: Color(0xFF48484D),
        outlineVariant: Color(0xFF2E2E31),
        cardBorder: Color(0xFF333337),
        inputFill: Color(0xFF242427),
        text: Color(0xFFF2F2F4),
        textMuted: Color(0xFFA1A1A8),
      ),
      light: LookPalette(
        primary: Color(0xFFD97706),
        onPrimary: Colors.white,
        secondary: Color(0xFF0284C7),
        tertiary: Color(0xFF9333EA),
        bg: Color(0xFFF2F2F7),
        low: Color(0xFFF7F7FA),
        surface: Color(0xFFFFFFFF),
        high: Color(0xFFEBEBF0),
        highest: Color(0xFFE3E3E8),
        outline: Color(0xFFC7C7CC),
        outlineVariant: Color(0xFFDCDCE1),
        cardBorder: Color(0xFFDCDCE1),
        inputFill: Color(0xFFF7F7FA),
        text: Color(0xFF1C1C1E),
        textMuted: Color(0xFF6C6C70),
      ),
    ),
    AppLook(
      key: 'black',
      name: 'Black',
      blurb: 'True black for OLED screens, saves battery',
      dark: LookPalette(
        primary: Color(0xFF0A84FF),
        onPrimary: Colors.white,
        secondary: Color(0xFF30D158),
        tertiary: Color(0xFFBF5AF2),
        bg: Color(0xFF000000),
        low: Color(0xFF050505),
        surface: Color(0xFF0A0A0A),
        high: Color(0xFF121214),
        highest: Color(0xFF1A1A1D),
        outline: Color(0xFF3A3A3F),
        outlineVariant: Color(0xFF1F1F22),
        cardBorder: Color(0xFF242428),
        inputFill: Color(0xFF121214),
        text: Color(0xFFEDEDEF),
        textMuted: Color(0xFF9A9AA2),
      ),
      light: LookPalette(
        primary: Color(0xFF007AFF),
        onPrimary: Colors.white,
        secondary: Color(0xFF16A34A),
        tertiary: Color(0xFF9333EA),
        bg: Color(0xFFFFFFFF),
        low: Color(0xFFFAFAFA),
        surface: Color(0xFFFFFFFF),
        high: Color(0xFFF2F2F4),
        highest: Color(0xFFE8E8EC),
        outline: Color(0xFFC8C8CE),
        outlineVariant: Color(0xFFE2E2E6),
        cardBorder: Color(0xFFE2E2E6),
        inputFill: Color(0xFFFAFAFA),
        text: Color(0xFF000000),
        textMuted: Color(0xFF5C5C63),
      ),
    ),
    AppLook(
      key: 'ocean',
      name: 'Ocean',
      blurb: 'Dark sea green with aqua',
      glow: Color(0xFF14B8A6),
      dark: LookPalette(
        primary: Color(0xFF2DD4BF),
        onPrimary: Color(0xFF04201C),
        secondary: Color(0xFF38BDF8),
        tertiary: Color(0xFF818CF8),
        bg: Color(0xFF041011),
        low: Color(0xFF07171A),
        surface: Color(0xFF0A1B1D),
        high: Color(0xFF0F2427),
        highest: Color(0xFF142D31),
        outline: Color(0xFF2F5257),
        outlineVariant: Color(0xFF1A3337),
        cardBorder: Color(0xFF1F3B3F),
        inputFill: Color(0xFF0F2427),
        text: Color(0xFFE3F2F2),
        textMuted: Color(0xFF8FB0B1),
      ),
      light: LookPalette(
        primary: Color(0xFF0F766E),
        onPrimary: Colors.white,
        secondary: Color(0xFF0369A1),
        tertiary: Color(0xFF4F46E5),
        bg: Color(0xFFEDF7F6),
        low: Color(0xFFF4FAF9),
        surface: Color(0xFFFFFFFF),
        high: Color(0xFFE5F1F0),
        highest: Color(0xFFD9EAE8),
        outline: Color(0xFFAFCBC8),
        outlineVariant: Color(0xFFCFE2DF),
        cardBorder: Color(0xFFCFE2DF),
        inputFill: Color(0xFFF4FAF9),
        text: Color(0xFF0B2524),
        textMuted: Color(0xFF4E6B69),
      ),
    ),
    AppLook(
      key: 'sunset',
      name: 'Sunset',
      blurb: 'Warm dark with coral and amber',
      glow: Color(0xFFFF6B3D),
      dark: LookPalette(
        primary: Color(0xFFFF7A59),
        onPrimary: Color(0xFF1F0A05),
        secondary: Color(0xFFFFC24B),
        tertiary: Color(0xFFF472B6),
        bg: Color(0xFF120A09),
        low: Color(0xFF180E0C),
        surface: Color(0xFF1C110F),
        high: Color(0xFF251714),
        highest: Color(0xFF2E1D19),
        outline: Color(0xFF5A3A32),
        outlineVariant: Color(0xFF35231E),
        cardBorder: Color(0xFF3D2822),
        inputFill: Color(0xFF251714),
        text: Color(0xFFF6E9E4),
        textMuted: Color(0xFFB89D94),
      ),
      light: LookPalette(
        primary: Color(0xFFD9480F),
        onPrimary: Colors.white,
        secondary: Color(0xFFB45309),
        tertiary: Color(0xFFBE185D),
        bg: Color(0xFFFBF4EF),
        low: Color(0xFFFDF8F5),
        surface: Color(0xFFFFFDFB),
        high: Color(0xFFF6ECE6),
        highest: Color(0xFFEEDFD7),
        outline: Color(0xFFD8BFB4),
        outlineVariant: Color(0xFFEAD8CF),
        cardBorder: Color(0xFFEAD8CF),
        inputFill: Color(0xFFFDF8F5),
        text: Color(0xFF2A1510),
        textMuted: Color(0xFF7A5C52),
      ),
    ),
    AppLook(
      key: 'forest',
      name: 'Forest',
      blurb: 'Dark green with emerald',
      glow: Color(0xFF10B981),
      dark: LookPalette(
        primary: Color(0xFF34D399),
        onPrimary: Color(0xFF03251A),
        secondary: Color(0xFFA3E635),
        tertiary: Color(0xFF2DD4BF),
        bg: Color(0xFF07100B),
        low: Color(0xFF0A160F),
        surface: Color(0xFF0D1A13),
        high: Color(0xFF13231A),
        highest: Color(0xFF182C21),
        outline: Color(0xFF335240),
        outlineVariant: Color(0xFF1E3428),
        cardBorder: Color(0xFF233B2D),
        inputFill: Color(0xFF13231A),
        text: Color(0xFFE4F2E9),
        textMuted: Color(0xFF93AE9D),
      ),
      light: LookPalette(
        primary: Color(0xFF047857),
        onPrimary: Colors.white,
        secondary: Color(0xFF4D7C0F),
        tertiary: Color(0xFF0F766E),
        bg: Color(0xFFEFF6F1),
        low: Color(0xFFF5FAF7),
        surface: Color(0xFFFFFFFF),
        high: Color(0xFFE6F0E9),
        highest: Color(0xFFDAE8DE),
        outline: Color(0xFFB3CDBB),
        outlineVariant: Color(0xFFD1E3D6),
        cardBorder: Color(0xFFD1E3D6),
        inputFill: Color(0xFFF5FAF7),
        text: Color(0xFF0D2417),
        textMuted: Color(0xFF4F6B5A),
      ),
    ),
    AppLook(
      key: 'lavender',
      name: 'Lavender',
      blurb: 'Dark violet with lilac',
      glow: Color(0xFF8B5CF6),
      dark: LookPalette(
        primary: Color(0xFFB794F6),
        onPrimary: Color(0xFF1F1038),
        secondary: Color(0xFFF0ABFC),
        tertiary: Color(0xFF7DD3FC),
        bg: Color(0xFF0C0914),
        low: Color(0xFF110D1B),
        surface: Color(0xFF150F21),
        high: Color(0xFF1C162B),
        highest: Color(0xFF241C37),
        outline: Color(0xFF4A3D66),
        outlineVariant: Color(0xFF2A2140),
        cardBorder: Color(0xFF2F2647),
        inputFill: Color(0xFF1C162B),
        text: Color(0xFFEEE8F8),
        textMuted: Color(0xFFA79DBF),
      ),
      light: LookPalette(
        primary: Color(0xFF6D28D9),
        onPrimary: Colors.white,
        secondary: Color(0xFFA21CAF),
        tertiary: Color(0xFF0369A1),
        bg: Color(0xFFF4F1FB),
        low: Color(0xFFF8F6FD),
        surface: Color(0xFFFFFFFF),
        high: Color(0xFFEEE9F8),
        highest: Color(0xFFE4DDF4),
        outline: Color(0xFFC6BCE0),
        outlineVariant: Color(0xFFDDD5EF),
        cardBorder: Color(0xFFDDD5EF),
        inputFill: Color(0xFFF8F6FD),
        text: Color(0xFF1C1430),
        textMuted: Color(0xFF625879),
      ),
    ),
    AppLook(
      key: 'rose',
      name: 'Rose',
      blurb: 'Dark berry with pink',
      glow: Color(0xFFEC4899),
      dark: LookPalette(
        primary: Color(0xFFF472B6),
        onPrimary: Color(0xFF2D0A1C),
        secondary: Color(0xFFFDA4AF),
        tertiary: Color(0xFFC084FC),
        bg: Color(0xFF120910),
        low: Color(0xFF180C15),
        surface: Color(0xFF1C0F19),
        high: Color(0xFF251521),
        highest: Color(0xFF2E1B29),
        outline: Color(0xFF5A3650),
        outlineVariant: Color(0xFF35202F),
        cardBorder: Color(0xFF3D2536),
        inputFill: Color(0xFF251521),
        text: Color(0xFFF7E8F0),
        textMuted: Color(0xFFBC9BAD),
      ),
      light: LookPalette(
        primary: Color(0xFFBE185D),
        onPrimary: Colors.white,
        secondary: Color(0xFFE11D48),
        tertiary: Color(0xFF7E22CE),
        bg: Color(0xFFFBF1F5),
        low: Color(0xFFFDF7FA),
        surface: Color(0xFFFFFFFF),
        high: Color(0xFFF6E9EF),
        highest: Color(0xFFEEDCE5),
        outline: Color(0xFFDCBACB),
        outlineVariant: Color(0xFFECD5E0),
        cardBorder: Color(0xFFECD5E0),
        inputFill: Color(0xFFFDF7FA),
        text: Color(0xFF2B0F1E),
        textMuted: Color(0xFF7A5568),
      ),
    ),
  ];
}

/// The soft light behind the pages of a look (in the theme; PageScaffold
/// draws it). Absent for Neon and when switched off.
@immutable
class LookGlow extends ThemeExtension<LookGlow> {
  const LookGlow({required this.primary, required this.secondary});

  /// Top left, and bottom right (alpha included).
  final Color primary;
  final Color secondary;

  @override
  LookGlow copyWith({Color? primary, Color? secondary}) => LookGlow(primary: primary ?? this.primary, secondary: secondary ?? this.secondary);

  @override
  LookGlow lerp(covariant LookGlow? other, double t) =>
      other == null ? this : LookGlow(primary: Color.lerp(primary, other.primary, t)!, secondary: Color.lerp(secondary, other.secondary, t)!);
}

/// Paints [LookGlow] (nothing without it).
class LookGlowBackground extends StatelessWidget {
  const LookGlowBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final g = Theme.of(context).extension<LookGlow>();
    if (g == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: Stack(fit: StackFit.expand, children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(center: const Alignment(-0.85, -1.0), radius: 1.15, colors: [g.primary, g.primary.withValues(alpha: 0)]),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(center: const Alignment(1.0, 1.0), radius: 1.0, colors: [g.secondary, g.secondary.withValues(alpha: 0)]),
          ),
        ),
      ]),
    );
  }
}
