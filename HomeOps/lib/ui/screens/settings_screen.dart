import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_info.dart';
import '../../core/app_log.dart';
import '../../core/formatters.dart';
import '../../data/app_settings.dart';
import '../../models/server.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/key_dialogs.dart';
import '../widgets/page.dart';
import 'app_icon_picker.dart';
import 'glass_settings.dart';
import 'look_picker.dart';
import 'layout_settings.dart';
import 'google_data_panel.dart';
import 'home_settings_screen.dart';
import 'messages_screen.dart' show MessageRulesScreen;
import 'music/music_screen.dart' show DownloadedMusic, musicServerRoute;
import 'settings_search.dart';
import 'sleep_screen.dart' show HealthPanel;
import 'sync_panel.dart';
import 'update_panel.dart';
import 'users_screen.dart' show UsersScreen;
import 'weather_screen.dart' show WeatherPlacesScreen;
import 'web_link_panel.dart';

export 'settings_search.dart' show SettingsTab;

Color _phosphorSwatch(Phosphor p) => switch (p) {
      Phosphor.color => Neon.cyan,
      Phosphor.green => const Color(0xFF5CFF6B),
      Phosphor.amber => const Color(0xFFFFB32E),
      Phosphor.blue => const Color(0xFF61A8FF),
      Phosphor.mono => Colors.white,
      Phosphor.red => const Color(0xFFFF2A1A),
    };

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.initialTab = SettingsTab.display});
  final SettingsTab initialTab;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: SettingsTab.values.length, vsync: this, initialIndex: widget.initialTab.index);

  // 1.8.0: the search above the tabs (settings_search.dart). A result
  // switches to its tab, scrolls its part into view and outlines it.
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final Map<String, GlobalKey> _anchors = {};
  String? _flash;
  Timer? _flashOff;

  @override
  void dispose() {
    _flashOff?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    _tabs.dispose();
    super.dispose();
  }

  /// A part of the page a search result leads to.
  Widget _anchor(String id, Widget child) => KeyedSubtree(
        key: _anchors.putIfAbsent(id, () => GlobalKey(debugLabel: 'settings:$id')),
        child: _Flash(on: _flash == id, child: child),
      );

  void _endSearch() {
    _searchFocus.unfocus();
    if (_search.text.isNotEmpty) _search.clear();
  }

  Future<void> _open(SettingsEntry e) async {
    _endSearch();
    final place = e.place;
    if (place != null) return _openPlace(place);
    final tab = e.tab!;
    if (_tabs.index != tab.index) _tabs.animateTo(tab.index);
    _reveal(e.anchor!);
  }

  Future<void> _openPlace(SettingsPlace p) async {
    final nav = Navigator.of(context);
    switch (p) {
      case SettingsPlace.messageRules:
        await nav.push(MaterialPageRoute<void>(builder: (_) => const MessageRulesScreen()));
      case SettingsPlace.homeSettings:
        await nav.push(MaterialPageRoute<void>(builder: (_) => const HomeSettingsScreen()));
      case SettingsPlace.users:
        await nav.push(MaterialPageRoute<void>(builder: (_) => const UsersScreen()));
      case SettingsPlace.musicServer:
        final st = ref.read(servicesProvider).music.status.value;
        await nav.push(musicServerRoute(configured: st.configured, change: st.signedIn));
      case SettingsPlace.musicDownloads:
        final music = ref.read(servicesProvider).music;
        await nav.push(MaterialPageRoute<void>(builder: (_) => PageScaffold(title: 'Downloaded music', body: DownloadedMusic(music: music))));
      case SettingsPlace.weatherPlaces:
        await nav.push(MaterialPageRoute<void>(builder: (_) => const WeatherPlacesScreen()));
    }
  }

  /// Once the tab has arrived and its page is laid out: scrolls the page
  /// (only the page: Scrollable.ensureVisible would also nudge the tabs'
  /// PageView sideways) so [id] is at its top, and outlines it for a moment.
  void _reveal(String id, [int tries = 0]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _anchors[id]?.currentContext;
      final box = ctx?.findRenderObject();
      if (_tabs.indexIsChanging || ctx == null || box is! RenderBox || !box.hasSize) {
        if (tries < 120) _reveal(id, tries + 1);
        return;
      }
      final scrollable = Scrollable.maybeOf(ctx);
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (scrollable != null && viewport != null) {
        final p = scrollable.position;
        final to = (viewport.getOffsetToReveal(box, 0).offset - 8).clamp(p.minScrollExtent, p.maxScrollExtent);
        unawaited(p.animateTo(to, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic));
      }
      setState(() => _flash = id);
      _flashOff?.cancel();
      _flashOff = Timer(const Duration(milliseconds: 1800), () {
        if (mounted) setState(() => _flash = null);
      });
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    void save(AppSettings v) => notifier.save(v);
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final me = ref.watch(currentUserProvider);

    Widget section(String id, String title, IconData icon, List<Widget> children, {String? subtitle}) => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: _anchor(
            id,
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [SectionHeader(title: title, icon: icon, subtitle: subtitle), ...children],
              ),
            ),
          ),
        );

    // One scrolling page per tab; it keeps its state (typed text, slider
    // positions) while another tab is shown.
    Widget page(List<Widget> children) => _KeepAlive(
          child: ListView(
            padding: pagePadding(context),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                ),
              ),
            ],
          ),
        );

    final display = [
      section('appearance', 'Appearance', Icons.palette_outlined, [
        SegmentedButton<AppThemeMode>(
          segments: const [
            ButtonSegment(value: AppThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
            ButtonSegment(value: AppThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
            ButtonSegment(value: AppThemeMode.system, label: Text('System'), icon: Icon(Icons.brightness_auto_outlined)),
          ],
          selected: {s.themeMode},
          onSelectionChanged: (v) => save(s.copyWith(themeMode: v.first)),
        ),
        // 1.7.0 (owner: "make more UI look an appearances for the app").
        const SizedBox(height: 14),
        _anchor(
          'look',
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Look', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'The colours of the pages and the accent colour, in dark and in light. Neon is the look since 1.0.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            LookPicker(selected: s.look, onPicked: (k) => save(s.copyWith(look: k))),
            if (AppLook.byKey(s.look).glow != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Soft light behind the pages'),
                subtitle: const Text('A glow in the look\'s colours behind the cards.'),
                value: s.pageGlow,
                onChanged: (v) => save(s.copyWith(pageGlow: v)),
              ),
          ]),
        ),
        const SizedBox(height: 14),
        _anchor(
          'colour',
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Colour mode', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Full colour, or the whole app in one colour like an old monitor. Red keeps your eyes used to the dark at night.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in Phosphor.values)
                  ChoiceChip(
                    label: Text(p.label),
                    selected: s.phosphor == p.name,
                    onSelected: (_) => save(s.copyWith(phosphor: p.name)),
                    avatar: Icon(p == Phosphor.red ? Icons.nights_stay_outlined : Icons.circle, size: 14, color: _phosphorSwatch(p)),
                  ),
              ],
            ),
          ]),
        ),
        const SizedBox(height: 16),
        _anchor('glass', GlassSettings(settings: s, onChanged: save)),
      ]),
      // 1.7.0: the icon of the home screen (each device its own).
      section('icon', 'App icon', Icons.apps_outlined, const [AppIconPicker()], subtitle: 'The HomeOps icon on this device\'s home screen'),
      section('start', 'Start page', Icons.dashboard_outlined, [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Medicine log on the start page'),
          subtitle: const Text('Morning and night doses in one row of "Today", with a history where past days can be filled in.'),
          value: s.medicationCard,
          onChanged: (v) => save(s.copyWith(medicationCard: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('"Today" on the start page'),
          subtitle: const Text('Greeting, weather at your main place, what is coming up.'),
          value: s.todayCard,
          onChanged: (v) => save(s.copyWith(todayCard: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('24-hour clock'),
          subtitle: Text(s.use24h ? 'Times like 21:30.' : 'Off: times like 9:30 PM.'),
          value: s.use24h,
          onChanged: (v) => save(s.copyWith(use24h: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Clock and calendar in "Today"'),
          subtitle: const Text('A small clock and today\'s date, like Apple\'s widgets. Tap the calendar for the month.'),
          value: s.clockWidgets,
          onChanged: s.todayCard ? (v) => save(s.copyWith(clockWidgets: v)) : null,
        ),
      ]),
    ];

    final accounts = [
      Padding(padding: const EdgeInsets.only(bottom: 16), child: _anchor('sync', const SyncPanel())),
      Padding(padding: const EdgeInsets.only(bottom: 16), child: _anchor('google', const GoogleDataPanel())),
      Padding(padding: const EdgeInsets.only(bottom: 16), child: _anchor('health', const HealthPanel())),
      // 1.7.0: HomeOps Web on C1 (the admin connects it).
      if (me.admin) Padding(padding: const EdgeInsets.only(bottom: 16), child: _anchor('web', const WebLinkPanel())),
      section('ha', 'Home Assistant', Icons.home_outlined, [
        ValueListenableBuilder(
          valueListenable: ref.read(servicesProvider).home.status,
          builder: (context, st, _) => ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Connection, devices, groups and scenes'),
            subtitle: Text(st.label),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HomeSettingsScreen())),
          ),
        ),
      ], subtitle: 'Sockets, bulb, Echo and Apple TV through Home Assistant on C1'),
    ];

    final servers = [
      section('monitoring', 'Monitoring', Icons.monitor_heart_outlined, [
        _SliderTile(label: 'Background refresh', value: s.refreshIntervalSec, min: 5, max: 300, unit: 's',
            help: 'How often every monitored server is polled.', onChanged: (v) => save(s.copyWith(refreshIntervalSec: v))),
        _SliderTile(label: 'Live refresh (server detail)', value: s.liveIntervalSec, min: 1, max: 30, unit: 's',
            onChanged: (v) => save(s.copyWith(liveIntervalSec: v))),
        _SliderTile(label: 'History sample interval', value: s.historyIntervalSec, min: 10, max: 600, unit: 's',
            onChanged: (v) => save(s.copyWith(historyIntervalSec: v))),
        _SliderTile(label: 'Keep history', value: s.historyRetentionDays, min: 1, max: 90, unit: ' days',
            onChanged: (v) => save(s.copyWith(historyRetentionDays: v))),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Docker live stats by default'),
          subtitle: const Text('Runs "docker stats --no-stream" while the Docker view is open.'),
          value: s.dockerStats,
          onChanged: (v) => save(s.copyWith(dockerStats: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Keep monitoring while minimized (desktop)'),
          subtitle: const Text('Mobile platforms always pause in the background.'),
          value: s.monitorInBackground,
          onChanged: (v) => save(s.copyWith(monitorInBackground: v)),
        ),
      ]),
      section('alerts', 'Alert thresholds', Icons.notifications_outlined, [
        _SliderTile(label: 'CPU', value: s.cpuAlertPercent, min: 50, max: 100, unit: '%', onChanged: (v) => save(s.copyWith(cpuAlertPercent: v))),
        _SliderTile(label: 'Memory', value: s.memAlertPercent, min: 50, max: 100, unit: '%', onChanged: (v) => save(s.copyWith(memAlertPercent: v))),
        _SliderTile(label: 'Disk', value: s.diskAlertPercent, min: 50, max: 100, unit: '%', onChanged: (v) => save(s.copyWith(diskAlertPercent: v))),
        _SliderTile(label: 'CPU temperature', value: s.tempAlertCelsius, min: 50, max: 110, unit: ' °C', onChanged: (v) => save(s.copyWith(tempAlertCelsius: v))),
      ]),
      section('connections', 'Connections', Icons.lan_outlined, [
        _SliderTile(label: 'Connect timeout', value: s.connectTimeoutSec, min: 3, max: 60, unit: 's', onChanged: (v) => save(s.copyWith(connectTimeoutSec: v))),
        _SliderTile(label: 'Command timeout', value: s.commandTimeoutSec, min: 5, max: 120, unit: 's', onChanged: (v) => save(s.copyWith(commandTimeoutSec: v))),
      ]),
      section('terminal', 'Terminal & files', Icons.terminal, [
        _SliderTile(label: 'Terminal font size', value: s.terminalFontSize.round(), min: 8, max: 28, unit: ' pt',
            onChanged: (v) => save(s.copyWith(terminalFontSize: v.toDouble()))),
        _SliderTile(label: 'Scrollback', value: s.terminalScrollback, min: 1000, max: 50000, step: 1000, unit: ' lines',
            onChanged: (v) => save(s.copyWith(terminalScrollback: v))),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show hidden files by default'),
          value: s.showHiddenFiles,
          onChanged: (v) => save(s.copyWith(showHiddenFiles: v)),
        ),
      ]),
      section('discovery', 'Discovery', Icons.radar, const [_DiscoverySettings()]),
    ];

    final security = [
      section('keys', 'SSH keys', Icons.vpn_key_outlined, const [_KeysSection()], subtitle: 'Private keys are kept in OS secure storage'),
      section('hosts', 'Approved host keys', Icons.verified_user_outlined, const [_KnownHostsSection()]),
    ];

    final about = [
      // 1.8.0: updates from GitHub.
      section('updates', 'Updates', Icons.system_update_outlined, const [UpdatePanel()]),
      section('data', 'Data & diagnostics', Icons.storage_outlined, const [_DataSection()]),
      section('about', 'About', Icons.info_outline, [
        InfoTable(rows: [
          ('Version', AppInfo.fullVersion),
          ('Architecture', 'Independent client · direct SSH/SFTP · no server agent · no cloud'),
          ('Platform', kIsWeb ? 'HomeOps Web (in a browser)' : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'),
        ]),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => showLicensePage(
              context: context,
              applicationName: AppInfo.name,
              applicationVersion: AppInfo.fullVersion,
              applicationIcon: Padding(
                padding: const EdgeInsets.all(8),
                child: Image.asset('assets/images/logo.png', width: 48),
              ),
            ),
            icon: const Icon(Icons.gavel_outlined, size: 16),
            label: const Text('Open-source licenses'),
          ),
        ),
      ]),
    ];

    final tabBar = TabBar(
      controller: _tabs,
      // On phones the five tabs share the width (labels shrink with large
      // text sizes rather than going off screen), so all stay visible.
      isScrollable: wide,
      tabAlignment: wide ? TabAlignment.start : TabAlignment.fill,
      labelPadding: EdgeInsets.symmetric(horizontal: wide ? 16 : 4),
      // A tab ends the search and shows that tab.
      onTap: (_) => _endSearch(),
      tabs: [
        for (final t in SettingsTab.values)
          Tab(
            child: wide
                ? Row(mainAxisSize: MainAxisSize.min, children: [Icon(t.icon, size: 18), const SizedBox(width: 6), Text(t.label)])
                : FittedBox(fit: BoxFit.scaleDown, child: Text(t.label, maxLines: 1)),
          ),
      ],
    );
    List<SettingsEntry> results(String q) => searchSettings(q, admin: me.admin, can: me.can);
    // Room for the box at any text size.
    final searchHeight = 30 + MediaQuery.textScalerOf(context).scale(14) * 1.8;
    final side = pagePadding(context).left;
    final searchBox = Padding(
      padding: EdgeInsets.fromLTRB(side, 2, side, 8),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _search,
        builder: (context, v, _) => TextField(
          controller: _search,
          focusNode: _searchFocus,
          textInputAction: TextInputAction.search,
          style: theme.textTheme.bodyMedium,
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Search settings',
            prefixIcon: const Icon(Icons.search, size: 20),
            prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 36),
            suffixIcon: v.text.isEmpty
                ? null
                : IconButton(tooltip: 'Clear the search', icon: const Icon(Icons.close, size: 18), onPressed: _endSearch),
            suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 36),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          onSubmitted: (q) {
            final r = results(q);
            if (r.isNotEmpty) unawaited(_open(r.first));
          },
        ),
      ),
    );

    final tabView = TabBarView(
      controller: _tabs,
      children: [page(display), page([LayoutSettings(anchor: _anchor)]), page(accounts), page(servers), page(security), page(about)],
    );

    return PageScaffold(
      scrollUnderBar: true,
      title: 'Settings',
      subtitle: 'Stored on this device only',
      bottom: PreferredSize(
        preferredSize: Size.fromHeight(searchHeight + tabBar.preferredSize.height),
        child: SizedBox(
          height: searchHeight + tabBar.preferredSize.height,
          child: Column(children: [Expanded(child: Align(alignment: Alignment.bottomCenter, child: searchBox)), tabBar]),
        ),
      ),
      // The tabs stay built under the results (typed text and the like
      // stay as they were).
      body: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _search,
        child: tabView,
        builder: (context, v, tabs) {
          final q = v.text.trim();
          return Stack(fit: StackFit.expand, children: [
            Offstage(offstage: q.isNotEmpty, child: TickerMode(enabled: q.isEmpty, child: tabs!)),
            if (q.isNotEmpty) _SearchResults(query: q, results: results(q), onOpen: (e) => unawaited(_open(e))),
          ]);
        },
      ),
    );
  }
}

/// The search results: what it is, and where.
class _SearchResults extends StatelessWidget {
  const _SearchResults({required this.query, required this.results, required this.onOpen});
  final String query;
  final List<SettingsEntry> results;
  final ValueChanged<SettingsEntry> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: pagePadding(context),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: results.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      'Nothing in Settings matches "$query".',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  )
                : AppCard(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final e in results)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(e.icon),
                          title: Text(e.title),
                          subtitle: Text(e.where),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => onOpen(e),
                        ),
                    ]),
                  ),
          ),
        ),
      ],
    );
  }
}

/// Outlines a part of the page for a moment (the search's result).
class _Flash extends StatelessWidget {
  const _Flash({required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: on ? c : c.withValues(alpha: 0), width: 2),
      ),
      child: child,
    );
  }
}

/// Keeps a tab's page alive while another tab is shown.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _SliderTile extends StatefulWidget {
  const _SliderTile({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.unit = '',
    this.step = 1,
    this.help,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final int step;
  final String unit;
  final String? help;
  final ValueChanged<int> onChanged;

  @override
  State<_SliderTile> createState() => _SliderTileState();
}

class _SliderTileState extends State<_SliderTile> {
  late double _v = widget.value.clamp(widget.min, widget.max).toDouble();

  @override
  void didUpdateWidget(covariant _SliderTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _v = widget.value.clamp(widget.min, widget.max).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 220,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.label, style: theme.textTheme.bodyMedium),
                if (widget.help != null) Text(widget.help!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          Expanded(
            child: Slider(
              value: _v,
              min: widget.min.toDouble(),
              max: widget.max.toDouble(),
              divisions: ((widget.max - widget.min) / widget.step).round().clamp(1, 1000),
              label: '${_v.round()}${widget.unit}',
              onChanged: (v) => setState(() => _v = v),
              onChangeEnd: (v) => widget.onChanged(v.round()),
            ),
          ),
          SizedBox(width: 90, child: Text('${_v.round()}${widget.unit}', textAlign: TextAlign.right, style: theme.textTheme.bodyMedium?.copyWith(fontFeatures: tabularFigures))),
        ],
      ),
    );
  }
}

class _KeysSection extends ConsumerWidget {
  const _KeysSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keys = ref.watch(sshKeysProvider).value ?? const <SshKeyInfo>[];
    final services = ref.watch(servicesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (keys.isEmpty) const Text('No keys yet.'),
        for (final k in keys)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.vpn_key),
            title: Text(k.label),
            subtitle: Text('${k.keyType} · ${k.fingerprint}${k.hasPassphrase ? ' · passphrase protected' : ''}',
                style: monoStyle(context, size: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            trailing: PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'public':
                    await showPublicKeyDialog(context, k);
                  case 'export':
                    final ok = await confirmAction(
                      context,
                      title: 'Copy private key?',
                      message: 'The private key will be copied to the clipboard. Anyone with it can log in to your servers. '
                          'Clear the clipboard after you saved it somewhere safe.',
                      confirmLabel: 'Copy private key',
                      destructive: true,
                    );
                    if (!ok) return;
                    final pem = await services.credentials.exportPrivateKey(k.id);
                    if (pem != null && context.mounted) await copyToClipboard(context, pem, what: 'Private key copied');
                  case 'delete':
                    final used = services.keys.usageCount(k.id);
                    if (used > 0) {
                      showSnack(context, 'This key is used by $used server(s). Change them first.', error: true);
                      return;
                    }
                    final ok = await confirmAction(context, title: 'Delete key "${k.label}"?', message: 'The private key will be erased from secure storage.', confirmLabel: 'Delete', destructive: true);
                    if (ok) await services.credentials.deleteKey(k.id);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'public', child: Text('Show / copy public key')),
                PopupMenuItem(value: 'export', child: Text('Copy private key…')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(onPressed: () => showGenerateKeyDialog(context, ref), icon: const Icon(Icons.auto_fix_high, size: 16), label: const Text('Generate Ed25519 key')),
            OutlinedButton.icon(onPressed: () => showImportKeyDialog(context, ref), icon: const Icon(Icons.file_upload_outlined, size: 16), label: const Text('Import key')),
          ],
        ),
      ],
    );
  }
}

class _KnownHostsSection extends ConsumerWidget {
  const _KnownHostsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(knownHostsTickProvider);
    final services = ref.watch(servicesProvider);
    final servers = {for (final s in ref.watch(serversProvider).value ?? const <ServerConfig>[]) s.id: s};
    final keys = services.knownHosts.all();
    if (keys.isEmpty) return const Text('No host keys approved yet. You will be asked to verify each server on first connection.');
    return Column(
      children: [
        for (final k in keys)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.verified_user, color: AppColors.success),
            title: Text(servers[k.serverId]?.name ?? k.serverId),
            subtitle: Text('${k.keyType} ${k.fingerprint}\napproved ${Fmt.dateTimeShort(k.approvedAt)} · last seen ${Fmt.relative(k.lastSeenAt)} via ${k.lastAddress ?? '?'}',
                style: monoStyle(context, size: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            isThreeLine: true,
            trailing: IconButton(
              tooltip: 'Remove approval',
              icon: const Icon(Icons.key_off_outlined),
              onPressed: () async {
                final server = servers[k.serverId];
                if (server == null) return;
                final ok = await confirmAction(context, title: 'Remove approved key?', message: 'You will need to verify ${server.name}\'s fingerprint again on the next connection.', confirmLabel: 'Remove', destructive: true);
                if (ok) {
                  services.connections.of(server).disconnect(reason: 'Host key removed');
                  services.hostKeys.forget(server);
                }
              },
            ),
          ),
      ],
    );
  }
}

class _DiscoverySettings extends ConsumerStatefulWidget {
  const _DiscoverySettings();

  @override
  ConsumerState<_DiscoverySettings> createState() => _DiscoverySettingsState();
}

class _DiscoverySettingsState extends ConsumerState<_DiscoverySettings> {
  final _token = TextEditingController();
  final _clientId = TextEditingController();
  final _secret = TextEditingController();
  final _tailnet = TextEditingController();
  final _ports = TextEditingController();
  bool _hasCreds = false;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    _clientId.text = s.tailscaleOAuthClientId;
    _tailnet.text = s.tailscaleTailnet == '-' ? '' : s.tailscaleTailnet;
    _ports.text = s.lanScanPorts.join(', ');
    ref.read(servicesProvider).discovery.hasTailscaleCredentials().then((v) => mounted ? setState(() => _hasCreds = v) : null);
  }

  @override
  void dispose() {
    for (final c in [_token, _clientId, _secret, _tailnet, _ports]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final notifier = ref.read(settingsProvider.notifier);
    final s = ref.read(settingsProvider);
    final discovery = ref.read(servicesProvider).discovery;
    final ports = _ports.text.split(RegExp(r'[,\s]+')).map(int.tryParse).whereType<int>().where((p) => p > 0 && p < 65536).toSet().toList();
    notifier.save(s.copyWith(
      tailscaleOAuthClientId: _clientId.text.trim(),
      tailscaleTailnet: _tailnet.text.trim().isEmpty ? '-' : _tailnet.text.trim(),
      lanScanPorts: ports.isEmpty ? const [22] : ports,
    ));
    if (_token.text.trim().isNotEmpty) await discovery.setTailscaleApiToken(_token.text);
    if (_secret.text.trim().isNotEmpty) await discovery.setTailscaleOAuthSecret(_secret.text);
    _token.clear();
    _secret.clear();
    final has = await discovery.hasTailscaleCredentials();
    if (mounted) {
      setState(() => _hasCreds = has);
      showSnack(context, 'Discovery settings saved');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'On Windows, HomeOps reads peers from the local Tailscale client (tailscale status --json) without credentials. '
          'On Android and iOS other apps cannot query the Tailscale client, so tailnet discovery needs an API access token or '
          'an OAuth client with the read-only "devices:core:read" scope (recommended). Credentials are stored in secure storage.',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<TailscaleApiMode>(
          initialValue: s.tailscaleApiMode,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Tailscale API'),
          items: const [
            DropdownMenuItem(value: TailscaleApiMode.none, child: Text('Not used', overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(
              value: TailscaleApiMode.oauthClient,
              child: Text('OAuth client (devices:core:read)', overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(value: TailscaleApiMode.apiToken, child: Text('API access token', overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => ref.read(settingsProvider.notifier).save(s.copyWith(tailscaleApiMode: v)),
        ),
        const SizedBox(height: 12),
        if (s.tailscaleApiMode == TailscaleApiMode.apiToken)
          TextField(controller: _token, obscureText: true, decoration: InputDecoration(labelText: 'API access token', hintText: _hasCreds ? '•••••• stored' : 'tskey-api-…')),
        if (s.tailscaleApiMode == TailscaleApiMode.oauthClient) ...[
          TextField(controller: _clientId, decoration: const InputDecoration(labelText: 'OAuth client ID')),
          const SizedBox(height: 12),
          TextField(controller: _secret, obscureText: true, decoration: InputDecoration(labelText: 'OAuth client secret', hintText: _hasCreds ? '•••••• stored' : 'tskey-client-…')),
        ],
        if (s.tailscaleApiMode != TailscaleApiMode.none) ...[
          const SizedBox(height: 12),
          TextField(controller: _tailnet, decoration: const InputDecoration(labelText: 'Tailnet (optional)', hintText: 'Leave empty for the default tailnet')),
        ],
        const SizedBox(height: 12),
        TextField(controller: _ports, decoration: const InputDecoration(labelText: 'LAN scan ports', hintText: '22, 2222')),
        const SizedBox(height: 12),
        Row(
          children: [
            if (_hasCreds)
              TextButton(
                onPressed: () async {
                  final d = ref.read(servicesProvider).discovery;
                  await d.setTailscaleApiToken(null);
                  await d.setTailscaleOAuthSecret(null);
                  setState(() => _hasCreds = false);
                },
                child: const Text('Remove stored Tailscale credentials'),
              ),
            const Spacer(),
            FilledButton(onPressed: _save, child: const Text('Save')),
          ],
        ),
      ],
    );
  }
}

class _DataSection extends ConsumerWidget {
  const _DataSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    // HomeOps Web keeps no files: its data is in the page while it is open.
    final dbFile = kIsWeb ? null : File('${services.dataDirectory}${Platform.pathSeparator}homeops.db');
    final size = dbFile != null && dbFile.existsSync() ? dbFile.lengthSync() : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoTable(rows: [
          ('Data folder', kIsWeb ? 'None (HomeOps Web: in the page, from the sync)' : services.dataDirectory),
          ('Database size', Fmt.bytes(size)),
          ('Credentials', kIsWeb ? 'In the page only (from the sync)' : 'OS secure storage (not in the database)'),
        ]),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => copyToClipboard(context, _diagnostics(services.dataDirectory), what: 'Diagnostics copied (secrets redacted)'),
              icon: const Icon(Icons.bug_report_outlined, size: 16),
              label: const Text('Copy diagnostics'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final ok = await confirmAction(context, title: 'Delete monitoring history?', message: 'All stored metric samples on this device will be deleted.', confirmLabel: 'Delete', destructive: true);
                if (ok) {
                  services.metricsRepo.purgeOlderThan(DateTime.now().add(const Duration(days: 1)));
                  if (context.mounted) showSnack(context, 'History deleted');
                }
              },
              icon: const Icon(Icons.delete_sweep_outlined, size: 16),
              label: const Text('Clear history'),
            ),
          ],
        ),
      ],
    );
  }

  static String _diagnostics(String dataDir) {
    final b = StringBuffer()
      ..writeln('${AppInfo.name} ${AppInfo.fullVersion}')
      ..writeln(kIsWeb ? 'OS: web browser' : 'OS: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}')
      ..writeln(kIsWeb ? 'Dart: web' : 'Dart: ${Platform.version.split(' ').first}')
      ..writeln('---- log (redacted) ----')
      ..writeln(log.export());
    return b.toString();
  }
}
