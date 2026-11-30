import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../models/connection.dart';

/// Interface font family. Apple systems use their own system font (San
/// Francisco, SF Pro). Apple's font licence allows SF only there, so Windows
/// and Android use the bundled Inter, a free screen font drawn in the same
/// style. Null = the platform's system font.
String? get uiFontFamily => switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => null,
      _ => 'Inter',
    };

/// Letter spacing (logical pixels) for interface text of [size]: tight at
/// large sizes, neutral at small ones, as on Apple systems. Formula from
/// Inter's "dynamic metrics" guideline:
/// tracking = -0.0223 + 0.185 * e^(-0.1745 * size) em.
double uiTracking(double size) => size * (-0.0223 + 0.185 * math.exp(-0.1745 * size));

/// [uiTracking] applied to every style of [t] that has a size.
TextTheme _tracked(TextTheme t) {
  TextStyle? f(TextStyle? s) {
    final size = s?.fontSize;
    return size == null ? s : s!.copyWith(letterSpacing: uiTracking(size));
  }

  return t.copyWith(
    displayLarge: f(t.displayLarge),
    displayMedium: f(t.displayMedium),
    displaySmall: f(t.displaySmall),
    headlineLarge: f(t.headlineLarge),
    headlineMedium: f(t.headlineMedium),
    headlineSmall: f(t.headlineSmall),
    titleLarge: f(t.titleLarge),
    titleMedium: f(t.titleMedium),
    titleSmall: f(t.titleSmall),
    bodyLarge: f(t.bodyLarge),
    bodyMedium: f(t.bodyMedium),
    bodySmall: f(t.bodySmall),
    labelLarge: f(t.labelLarge),
    labelMedium: f(t.labelMedium),
    labelSmall: f(t.labelSmall),
  );
}

/// HomeOps design tokens. Dark-first, high information density; the dark
/// theme is the near-black "neon" look (see ui/neon/neon.dart).
abstract final class AppColors {
  // Dark palette
  static const bg = Color(0xFF08090B);
  static const surface = Color(0xFF0E1014);
  static const surfaceHigh = Color(0xFF15181D);
  static const surfaceHighest = Color(0xFF1C2027);
  static const border = Color(0xFF23272E);
  static const text = Color(0xFFE8EAEE);
  static const textMuted = Color(0xFF9AA1AC);

  // Light palette
  static const lightBg = Color(0xFFF4F6FA);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightBorder = Color(0xFFDDE3EC);

  // Accents
  static const primary = Color(0xFF4C8DFF);
  static const teal = Color(0xFF22C3A6);
  static const violet = Color(0xFFA78BFA);
  static const amber = Color(0xFFF59E0B);
  static const success = Color(0xFF22C55E);
  static const warning = Color(0xFFF59E0B);
  static const danger = Color(0xFFEF4444);
  static const info = Color(0xFF38BDF8);
  static const neutral = Color(0xFF8B95A7);

  /// Metric colors (the same as the neon palette in ui/neon/neon.dart).
  static const cpu = Color(0xFF4DFF5C);
  static const memory = Color(0xFFC254FF);
  static const swap = Color(0xFFFF5CC8);
  static const rx = Color(0xFF3F86FF);
  static const tx = Color(0xFF35D6FF);
  static const diskRead = Color(0xFF2FE08A);
  static const diskWrite = Color(0xFFFF9F1C);
  static const temp = Color(0xFFFF9F1C);

  /// Usage color with thresholds (green < 70 <= amber < 90 <= red).
  static Color usage(double? percent) {
    if (percent == null) return neutral;
    if (percent >= 90) return danger;
    if (percent >= 70) return warning;
    return success;
  }
}

/// Status color + icon + label, so state is never conveyed by color alone.
class StatusStyle {
  const StatusStyle(this.color, this.icon, this.label);
  final Color color;
  final IconData icon;
  final String label;

  static StatusStyle connection(ConnectionStatus s) => switch (s) {
        ConnectionStatus.connected => const StatusStyle(AppColors.success, Icons.check_circle, 'Online'),
        ConnectionStatus.connecting => const StatusStyle(AppColors.info, Icons.sync, 'Connecting'),
        ConnectionStatus.disconnected => const StatusStyle(AppColors.neutral, Icons.radio_button_unchecked, 'Idle'),
        ConnectionStatus.unreachable => const StatusStyle(AppColors.danger, Icons.cloud_off, 'Offline'),
        ConnectionStatus.hostKeyUnknown => const StatusStyle(AppColors.warning, Icons.key, 'Verify host key'),
        ConnectionStatus.hostKeyChanged => const StatusStyle(AppColors.danger, Icons.gpp_bad, 'Host key changed'),
        ConnectionStatus.authFailed => const StatusStyle(AppColors.danger, Icons.lock, 'Auth failed'),
        ConnectionStatus.failed => const StatusStyle(AppColors.warning, Icons.error_outline, 'Error'),
      };
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: AppColors.primary, brightness: brightness);
  final scheme = base.copyWith(
    primary: AppColors.primary,
    onPrimary: Colors.white,
    secondary: AppColors.teal,
    tertiary: AppColors.violet,
    error: AppColors.danger,
    surface: dark ? AppColors.surface : AppColors.lightSurface,
    onSurface: dark ? AppColors.text : const Color(0xFF0F172A),
    onSurfaceVariant: dark ? AppColors.textMuted : const Color(0xFF5B6476),
    surfaceContainerLowest: dark ? AppColors.bg : AppColors.lightBg,
    surfaceContainerLow: dark ? const Color(0xFF0F141E) : const Color(0xFFF8FAFC),
    surfaceContainer: dark ? AppColors.surface : AppColors.lightSurface,
    surfaceContainerHigh: dark ? AppColors.surfaceHigh : const Color(0xFFF1F4F9),
    surfaceContainerHighest: dark ? AppColors.surfaceHighest : const Color(0xFFE8EDF5),
    outline: dark ? const Color(0xFF3A4558) : const Color(0xFFC3CBD8),
    outlineVariant: dark ? AppColors.border : AppColors.lightBorder,
  );
  // The platform's typography gives the Apple system font on iOS/macOS; the
  // sizes come from the Material 3 scale, the spacing from [uiTracking].
  final typography = Typography.material2021(platform: defaultTargetPlatform);
  final family = uiFontFamily;
  final textTheme = _tracked((dark ? typography.white : typography.black).merge(typography.englishLike)).apply(
    fontFamily: family,
    bodyColor: scheme.onSurface,
    displayColor: scheme.onSurface,
  );
  // Page titles: the interface font, bold (the wide "TMOG" face is kept
  // for metric panels only, see Neon.title).
  final pageTitle = textTheme.titleLarge?.copyWith(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: uiTracking(20));
  final radius = BorderRadius.circular(12);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    typography: typography,
    fontFamily: family,
    scaffoldBackgroundColor: scheme.surfaceContainerLowest,
    canvasColor: scheme.surfaceContainerLowest,
    textTheme: textTheme.copyWith(
      titleLarge: pageTitle,
      titleMedium: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      labelLarge: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    visualDensity: VisualDensity.standard,
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1, space: 1),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainer,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: dark ? BorderRadius.circular(10) : radius,
        side: BorderSide(color: dark ? const Color(0xFF2A2F37) : scheme.outlineVariant),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: pageTitle?.copyWith(color: scheme.onSurface),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? AppColors.surfaceHigh : const Color(0xFFF8FAFC),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: scheme.outlineVariant)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: scheme.outlineVariant)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.primary, width: 1.5)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      isDense: true,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide(color: scheme.outline),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      side: BorderSide(color: scheme.outlineVariant),
      labelStyle: textTheme.labelMedium,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.surfaceContainerHighest,
      contentTextStyle: textTheme.bodyMedium,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(6)),
      textStyle: textTheme.bodySmall,
      waitDuration: const Duration(milliseconds: 400),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: AppColors.primary.withValues(alpha: 0.18),
      height: 68,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: scheme.onSurface,
      unselectedLabelColor: scheme.onSurfaceVariant,
      indicatorColor: AppColors.primary,
      dividerColor: scheme.outlineVariant,
      tabAlignment: TabAlignment.start,
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      dense: true,
    ),
    scrollbarTheme: const ScrollbarThemeData(thickness: WidgetStatePropertyAll(8), radius: Radius.circular(8)),
  );
}

/// Monospace text style used for terminal-like content.
TextStyle monoStyle(BuildContext context, {double size = 13, Color? color}) => TextStyle(
      fontFamily: 'JetBrainsMono',
      fontSize: size,
      height: 1.35,
      color: color ?? Theme.of(context).colorScheme.onSurface,
    );

/// Tabular figures keep changing numbers from jittering.
const List<FontFeature> tabularFigures = [FontFeature.tabularFigures()];
