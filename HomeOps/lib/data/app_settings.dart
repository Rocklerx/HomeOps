import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'repositories.dart';

enum AppThemeMode { dark, light, system }

enum TailscaleApiMode { none, apiToken, oauthClient }

/// User preferences. Persisted as key/value pairs in the `settings` table.
@immutable
class AppSettings {
  const AppSettings({
    this.themeMode = AppThemeMode.dark,
    this.refreshIntervalSec = 15,
    this.liveIntervalSec = 3,
    this.historyIntervalSec = 60,
    this.historyRetentionDays = 7,
    this.activityRetentionDays = 90,
    this.connectTimeoutSec = 10,
    this.commandTimeoutSec = 30,
    this.dockerStats = true,
    this.cpuAlertPercent = 90,
    this.memAlertPercent = 90,
    this.diskAlertPercent = 90,
    this.tempAlertCelsius = 85,
    this.terminalFontSize = 14,
    this.terminalScrollback = 10000,
    this.showHiddenFiles = false,
    this.lanScanPorts = const [22],
    this.tailscaleApiMode = TailscaleApiMode.none,
    this.tailscaleOAuthClientId = '',
    this.tailscaleTailnet = '-',
    this.monitorInBackground = true,
    this.phosphor = 'color',
    this.launcherHidden = const [],
    this.medicationCard = true,
    this.launcherCollapsed = const [],
    this.glassTint = 0.25,
    this.reduceTransparency = false,
    this.notifyHere = 'auto',
    this.todayCard = true,
    this.clockWidgets = true,
    this.use24h = false,
    this.look = 'neon',
    this.pageGlow = true,
  });

  /// Colour mode of the whole app (`Phosphor` name in ui/neon/neon.dart):
  /// full colour, or one colour like a monochrome screen; `red` = night mode.
  final String phosphor;

  /// Web apps hidden from the start page (`serverId|container`).
  final List<String> launcherHidden;

  /// Show the medicine log on the start page.
  final bool medicationCard;

  /// Servers whose group of apps is folded on the start page.
  final List<String> launcherCollapsed;

  /// Liquid Glass slider: 0 = clear glass, 1 = fully tinted (as the iOS 27
  /// transparency slider).
  final double glassTint;

  /// Solid bars instead of glass (also when the system asks for it).
  final bool reduceTransparency;

  /// Show message notifications on this device: `auto` (phones yes, tablets
  /// and computers no), `on` or `off`.
  final String notifyHere;

  /// Show the "Today" card at the top of the start page.
  final bool todayCard;

  /// Small clock and calendar (as Apple's widgets) in the "Today" card.
  final bool clockWidgets;

  /// Times on a 24-hour clock; off = 12-hour ("9:41 PM", the default since
  /// 1.5.0).
  final bool use24h;

  /// 1.7.0: the look of the app (ui/looks.dart; 'neon' = the look since 1.0).
  final String look;

  /// 1.7.0: the look's soft light behind the pages.
  final bool pageGlow;

  final AppThemeMode themeMode;

  /// Polling interval for all monitored servers (overview).
  final int refreshIntervalSec;

  /// Faster polling used while a server's detail or monitoring view is open.
  final int liveIntervalSec;

  /// How often a sample is persisted for history charts.
  final int historyIntervalSec;
  final int historyRetentionDays;
  final int activityRetentionDays;
  final int connectTimeoutSec;
  final int commandTimeoutSec;
  final bool dockerStats;
  final int cpuAlertPercent;
  final int memAlertPercent;
  final int diskAlertPercent;
  final int tempAlertCelsius;
  final double terminalFontSize;
  final int terminalScrollback;
  final bool showHiddenFiles;
  final List<int> lanScanPorts;
  final TailscaleApiMode tailscaleApiMode;
  final String tailscaleOAuthClientId;
  final String tailscaleTailnet;

  /// Keep polling servers while the app is in the background (desktop).
  final bool monitorInBackground;

  AppSettings copyWith({
    AppThemeMode? themeMode,
    int? refreshIntervalSec,
    int? liveIntervalSec,
    int? historyIntervalSec,
    int? historyRetentionDays,
    int? activityRetentionDays,
    int? connectTimeoutSec,
    int? commandTimeoutSec,
    bool? dockerStats,
    int? cpuAlertPercent,
    int? memAlertPercent,
    int? diskAlertPercent,
    int? tempAlertCelsius,
    double? terminalFontSize,
    int? terminalScrollback,
    bool? showHiddenFiles,
    List<int>? lanScanPorts,
    TailscaleApiMode? tailscaleApiMode,
    String? tailscaleOAuthClientId,
    String? tailscaleTailnet,
    bool? monitorInBackground,
    String? phosphor,
    List<String>? launcherHidden,
    bool? medicationCard,
    List<String>? launcherCollapsed,
    double? glassTint,
    bool? reduceTransparency,
    String? notifyHere,
    bool? todayCard,
    bool? clockWidgets,
    bool? use24h,
    String? look,
    bool? pageGlow,
  }) =>
      AppSettings(
        clockWidgets: clockWidgets ?? this.clockWidgets,
        use24h: use24h ?? this.use24h,
        look: look ?? this.look,
        pageGlow: pageGlow ?? this.pageGlow,
        phosphor: phosphor ?? this.phosphor,
        launcherHidden: launcherHidden ?? this.launcherHidden,
        medicationCard: medicationCard ?? this.medicationCard,
        launcherCollapsed: launcherCollapsed ?? this.launcherCollapsed,
        glassTint: glassTint ?? this.glassTint,
        reduceTransparency: reduceTransparency ?? this.reduceTransparency,
        notifyHere: notifyHere ?? this.notifyHere,
        todayCard: todayCard ?? this.todayCard,
        themeMode: themeMode ?? this.themeMode,
        refreshIntervalSec: refreshIntervalSec ?? this.refreshIntervalSec,
        liveIntervalSec: liveIntervalSec ?? this.liveIntervalSec,
        historyIntervalSec: historyIntervalSec ?? this.historyIntervalSec,
        historyRetentionDays: historyRetentionDays ?? this.historyRetentionDays,
        activityRetentionDays: activityRetentionDays ?? this.activityRetentionDays,
        connectTimeoutSec: connectTimeoutSec ?? this.connectTimeoutSec,
        commandTimeoutSec: commandTimeoutSec ?? this.commandTimeoutSec,
        dockerStats: dockerStats ?? this.dockerStats,
        cpuAlertPercent: cpuAlertPercent ?? this.cpuAlertPercent,
        memAlertPercent: memAlertPercent ?? this.memAlertPercent,
        diskAlertPercent: diskAlertPercent ?? this.diskAlertPercent,
        tempAlertCelsius: tempAlertCelsius ?? this.tempAlertCelsius,
        terminalFontSize: terminalFontSize ?? this.terminalFontSize,
        terminalScrollback: terminalScrollback ?? this.terminalScrollback,
        showHiddenFiles: showHiddenFiles ?? this.showHiddenFiles,
        lanScanPorts: lanScanPorts ?? this.lanScanPorts,
        tailscaleApiMode: tailscaleApiMode ?? this.tailscaleApiMode,
        tailscaleOAuthClientId: tailscaleOAuthClientId ?? this.tailscaleOAuthClientId,
        tailscaleTailnet: tailscaleTailnet ?? this.tailscaleTailnet,
        monitorInBackground: monitorInBackground ?? this.monitorInBackground,
      );

  static int _int(Map<String, String> m, String k, int def, int min, int max) {
    final v = int.tryParse(m[k] ?? '');
    if (v == null) return def;
    return v.clamp(min, max);
  }

  factory AppSettings.fromMap(Map<String, String> m) {
    const d = AppSettings();
    return AppSettings(
      themeMode: AppThemeMode.values.firstWhere((e) => e.name == m['themeMode'], orElse: () => d.themeMode),
      refreshIntervalSec: _int(m, 'refreshIntervalSec', d.refreshIntervalSec, 5, 3600),
      liveIntervalSec: _int(m, 'liveIntervalSec', d.liveIntervalSec, 1, 60),
      historyIntervalSec: _int(m, 'historyIntervalSec', d.historyIntervalSec, 10, 3600),
      historyRetentionDays: _int(m, 'historyRetentionDays', d.historyRetentionDays, 1, 365),
      activityRetentionDays: _int(m, 'activityRetentionDays', d.activityRetentionDays, 1, 3650),
      connectTimeoutSec: _int(m, 'connectTimeoutSec', d.connectTimeoutSec, 2, 120),
      commandTimeoutSec: _int(m, 'commandTimeoutSec', d.commandTimeoutSec, 5, 600),
      dockerStats: (m['dockerStats'] ?? '${d.dockerStats}') == 'true',
      cpuAlertPercent: _int(m, 'cpuAlertPercent', d.cpuAlertPercent, 10, 100),
      memAlertPercent: _int(m, 'memAlertPercent', d.memAlertPercent, 10, 100),
      diskAlertPercent: _int(m, 'diskAlertPercent', d.diskAlertPercent, 10, 100),
      tempAlertCelsius: _int(m, 'tempAlertCelsius', d.tempAlertCelsius, 30, 120),
      terminalFontSize: (double.tryParse(m['terminalFontSize'] ?? '') ?? d.terminalFontSize).clamp(8, 32),
      terminalScrollback: _int(m, 'terminalScrollback', d.terminalScrollback, 500, 100000),
      showHiddenFiles: (m['showHiddenFiles'] ?? '${d.showHiddenFiles}') == 'true',
      lanScanPorts: (m['lanScanPorts'] ?? '22')
          .split(',')
          .map((e) => int.tryParse(e.trim()))
          .whereType<int>()
          .where((p) => p > 0 && p < 65536)
          .toSet()
          .toList(),
      tailscaleApiMode:
          TailscaleApiMode.values.firstWhere((e) => e.name == m['tailscaleApiMode'], orElse: () => d.tailscaleApiMode),
      tailscaleOAuthClientId: m['tailscaleOAuthClientId'] ?? '',
      tailscaleTailnet: (m['tailscaleTailnet'] ?? '').trim().isEmpty ? '-' : m['tailscaleTailnet']!.trim(),
      monitorInBackground: (m['monitorInBackground'] ?? '${d.monitorInBackground}') == 'true',
      phosphor: const {'color', 'green', 'amber', 'blue', 'mono', 'red'}.contains(m['phosphor']) ? m['phosphor']! : d.phosphor,
      launcherHidden: _list(m['launcherHidden']),
      medicationCard: (m['medicationCard'] ?? '${d.medicationCard}') == 'true',
      launcherCollapsed: _list(m['launcherCollapsed']),
      glassTint: (double.tryParse(m['glassTint'] ?? '') ?? d.glassTint).clamp(0.0, 1.0),
      reduceTransparency: (m['reduceTransparency'] ?? '${d.reduceTransparency}') == 'true',
      notifyHere: const {'auto', 'on', 'off'}.contains(m['notifyHere']) ? m['notifyHere']! : d.notifyHere,
      todayCard: (m['todayCard'] ?? '${d.todayCard}') == 'true',
      clockWidgets: (m['clockWidgets'] ?? '${d.clockWidgets}') == 'true',
      use24h: (m['use24h'] ?? '${d.use24h}') == 'true',
      look: lookKeys.contains(m['look']) ? m['look']! : d.look,
      pageGlow: (m['pageGlow'] ?? '${d.pageGlow}') == 'true',
    );
  }

  /// The looks of ui/looks.dart (listed here: the data layer has no UI).
  static const lookKeys = {'neon', 'midnight', 'graphite', 'black', 'ocean', 'sunset', 'forest', 'lavender', 'rose'};

  static List<String> _list(String? v) {
    if (v == null || v.isEmpty) return const [];
    try {
      return [for (final e in jsonDecode(v) as List) '$e'];
    } catch (_) {
      return const [];
    }
  }

  Map<String, String> toMap() => {
        'themeMode': themeMode.name,
        'refreshIntervalSec': '$refreshIntervalSec',
        'liveIntervalSec': '$liveIntervalSec',
        'historyIntervalSec': '$historyIntervalSec',
        'historyRetentionDays': '$historyRetentionDays',
        'activityRetentionDays': '$activityRetentionDays',
        'connectTimeoutSec': '$connectTimeoutSec',
        'commandTimeoutSec': '$commandTimeoutSec',
        'dockerStats': '$dockerStats',
        'cpuAlertPercent': '$cpuAlertPercent',
        'memAlertPercent': '$memAlertPercent',
        'diskAlertPercent': '$diskAlertPercent',
        'tempAlertCelsius': '$tempAlertCelsius',
        'terminalFontSize': '$terminalFontSize',
        'terminalScrollback': '$terminalScrollback',
        'showHiddenFiles': '$showHiddenFiles',
        'lanScanPorts': lanScanPorts.join(','),
        'tailscaleApiMode': tailscaleApiMode.name,
        'tailscaleOAuthClientId': tailscaleOAuthClientId,
        'tailscaleTailnet': tailscaleTailnet,
        'monitorInBackground': '$monitorInBackground',
        'phosphor': phosphor,
        'launcherHidden': jsonEncode(launcherHidden),
        'medicationCard': '$medicationCard',
        'launcherCollapsed': jsonEncode(launcherCollapsed),
        'glassTint': glassTint.toStringAsFixed(3),
        'reduceTransparency': '$reduceTransparency',
        'notifyHere': notifyHere,
        'todayCard': '$todayCard',
        'clockWidgets': '$clockWidgets',
        'use24h': '$use24h',
        'look': look,
        'pageGlow': '$pageGlow',
      };

  static AppSettings load(SettingsRepository repo) => AppSettings.fromMap(repo.all());

  void save(SettingsRepository repo) {
    toMap().forEach(repo.set);
  }
}
