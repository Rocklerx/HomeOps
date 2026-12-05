import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_info.dart';
import '../../data/users.dart';
import '../../models/connection.dart';
import '../../services/companion/companion_models.dart';
import '../../services/companion/notifier.dart' show NoteActions;
import '../../state/providers.dart';
import '../neon/glass.dart';
import '../screens/activity_screen.dart';
import '../screens/calendar_screen.dart';
import '../screens/docker_screen.dart';
import '../screens/files_screen.dart';
import '../screens/home_screen.dart';
import '../screens/medication_screen.dart' show MedicationHistoryScreen;
import '../screens/messages_screen.dart';
import '../screens/monitoring_screen.dart';
import '../screens/music/music_screen.dart';
import '../screens/music/now_playing.dart' show MiniPlayer;
import '../screens/overview_screen.dart';
import '../screens/scene_sheet.dart' show runScene;
import '../screens/server_detail_screen.dart';
import '../screens/servers_screen.dart';
import '../screens/services_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/terminal_screen.dart';
import '../screens/users_screen.dart' show WhoIsUsing;
import '../screens/weather_screen.dart';
import '../theme.dart';

enum AppSection {
  overview('Overview', Icons.dashboard_outlined, Icons.dashboard),
  home('Home', Icons.home_outlined, Icons.home),
  weather('Weather', Icons.wb_sunny_outlined, Icons.wb_sunny),
  messages('Messages', Icons.notifications_none, Icons.notifications),
  servers('Servers', Icons.dns_outlined, Icons.dns),
  services('Services', Icons.settings_suggest_outlined, Icons.settings_suggest),
  docker('Docker', Icons.view_in_ar_outlined, Icons.view_in_ar),
  terminal('Terminal', Icons.terminal_outlined, Icons.terminal),
  files('Files', Icons.folder_outlined, Icons.folder),
  music('Music', Icons.library_music_outlined, Icons.library_music),
  monitoring('Monitoring', Icons.monitor_heart_outlined, Icons.monitor_heart),
  activity('Activity', Icons.history_outlined, Icons.history),
  settings('Settings', Icons.settings_outlined, Icons.settings),
  calendar('Calendar', Icons.calendar_month_outlined, Icons.calendar_month);

  const AppSection(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  /// The sidebar and the "More" page, in the owner's order (1.5.0): Services
  /// comes after Activity. Weather (from "Today"), Messages (from the bell)
  /// and Calendar (from the calendar in "Today") are not listed.
  /// 1.6.0: Music after Files (first in More on a phone; Settings → Layout
  /// moves it).
  static const navOrder = [overview, home, servers, files, music, terminal, monitoring, docker, activity, services, settings];

  /// Phone tab bar (then "More"): Overview · Home · Servers · Files.
  static const mobilePrimary = [overview, home, servers, files];

  /// Not listed; opened from the place that links to them, with a back
  /// arrow to it (1.5.0).
  static const hidden = {weather, messages, calendar};
}

/// Whether [me] may open the section [s] (1.6.0). The start page is
/// everyone's; what it shows depends on the user too.
bool sectionAllowed(AppSection s, AppUser me) => switch (s) {
      AppSection.overview => true,
      AppSection.home => const [Perm.scenes, Perm.devices, Perm.groups, Perm.echo, Perm.appleTv, Perm.homeSettings].any(me.can),
      AppSection.servers => me.can(Perm.serversSee),
      AppSection.files => me.can(Perm.files),
      AppSection.music => me.can(Perm.music),
      AppSection.terminal => me.can(Perm.terminal),
      AppSection.docker => me.can(Perm.docker),
      AppSection.services => me.can(Perm.services),
      AppSection.monitoring => me.can(Perm.monitoring),
      AppSection.activity => me.can(Perm.activity),
      AppSection.settings => me.can(Perm.settings),
      AppSection.weather => me.can(Perm.weather),
      AppSection.messages => me.can(Perm.messages),
      AppSection.calendar => me.can(Perm.google),
    };

/// Navigation API for screens (switch sections, open a server, full screen).
class ShellController {
  ShellController._(this._state);
  final _AppShellState _state;

  AppSection get section => _state._section;

  void select(AppSection s) => _state._select(s);

  /// Where the hidden page on screen (Weather, Messages, Calendar) was
  /// opened from; null on the listed pages.
  AppSection? get openedFrom => AppSection.hidden.contains(_state._section) ? _state._from : null;

  /// Back from a hidden page to where it was opened from.
  void back() => _state._select(_state._from);

  /// Opens the server detail page, optionally on a given tab.
  void openServer(String serverId, {ServerTab tab = ServerTab.overview}) => _state._openServer(serverId, tab);

  /// Pushes [page] onto the navigation stack of [section] (default: current).
  Future<T?> push<T>(Widget page, {AppSection? section}) => _state._push<T>(page, section ?? _state._section);

  ValueNotifier<bool> get fullscreen => _state._fullscreen;

  static ShellController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_ShellScope>();
    assert(scope != null, 'ShellController requested outside AppShell');
    return scope!.controller;
  }

  static ShellController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ShellScope>()?.controller;
}

class _ShellScope extends InheritedWidget {
  const _ShellScope({required this.controller, required this.section, required super.child});
  final ShellController controller;
  final AppSection section;

  @override
  bool updateShouldNotify(_ShellScope old) => old.section != section;
}

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with WidgetsBindingObserver {
  AppSection _section = AppSection.overview;

  /// The listed section a hidden one was opened from.
  AppSection _from = AppSection.overview;
  bool _moreOpen = false;
  final Set<AppSection> _built = {AppSection.overview};
  final Map<AppSection, GlobalKey<NavigatorState>> _navKeys = {
    for (final s in AppSection.values) s: GlobalKey<NavigatorState>(debugLabel: 'nav-${s.name}'),
  };
  final ValueNotifier<bool> _fullscreen = ValueNotifier(false);
  late final ShellController _controller = ShellController._(this);
  bool _railExpanded = true;
  late final ValueNotifier<List<AppMessage>> _messages = ref.read(servicesProvider).companion.open;

  /// Scene messages already run by themselves here.
  final Set<String> _autoRun = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _messages.addListener(_runDueScenes);
    WidgetsBinding.instance.addPostFrameCallback((_) => _runDueScenes());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _messages.removeListener(_runDueScenes);
    _fullscreen.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Home Assistant reconnects on return; give it a moment first.
    if (state == AppLifecycleState.resumed) Future<void>.delayed(const Duration(seconds: 3), _runDueScenes);
  }

  /// A scene time set to "Run it by itself" (1.4.0) has come: runs the scene
  /// once on this device while HomeOps is in front (a scene that asks first
  /// asks). Never hours late: only within 10 minutes of its time.
  void _runDueScenes() {
    if (!mounted || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    final services = ref.read(servicesProvider);
    final now = DateTime.now();
    for (final m in _messages.value) {
      if (m.state != MessageState.active || m.action['auto'] != true) continue;
      final id = m.action['scene'];
      if (id is! String || now.difference(m.dueAt).abs() > const Duration(minutes: 10) || !_autoRun.add(m.id)) continue;
      final scene = services.homeRepo.scene(id);
      if (scene == null) continue;
      unawaited(services.companion.answer(m.id, NoteActions.done));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(runScene(context, ref, scene));
      });
    }
  }

  void _select(AppSection s) {
    // 1.6.0: never a section this user may not see.
    if (!sectionAllowed(s, ref.read(currentUserProvider))) s = AppSection.overview;
    // Messages about what is on screen do not ring (rain on Weather, ...).
    ref.read(servicesProvider).companion.visibleSection = s.name;
    setState(() {
      if (s == _section) {
        // Re-selecting a section returns to its root.
        _navKeys[s]?.currentState?.popUntil((r) => r.isFirst);
      }
      if (AppSection.hidden.contains(s) && !AppSection.hidden.contains(_section)) _from = _section;
      _section = s;
      _moreOpen = false;
      _built.add(s);
    });
  }

  void _openServer(String id, ServerTab tab) {
    _select(AppSection.servers);
    // 1.6.0: a user who may only see the servers does not go into one.
    if (!ref.read(currentUserProvider).can(Perm.serversOpen)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = _navKeys[AppSection.servers]?.currentState;
      if (nav == null) return;
      nav.popUntil((r) => r.isFirst);
      nav.push(MaterialPageRoute<void>(builder: (_) => ServerDetailScreen(serverId: id, initialTab: tab)));
    });
  }

  Future<T?> _push<T>(Widget page, AppSection section) async {
    if (section != _section) {
      _select(section);
    } else if (_moreOpen) {
      // The page opens below the More page on phones: close it (found in
      // 1.6.0 testing: More -> Medicines from Overview seemed to do nothing).
      setState(() => _moreOpen = false);
    }
    await WidgetsBinding.instance.endOfFrame;
    return _navKeys[section]?.currentState?.push<T>(MaterialPageRoute<T>(builder: (_) => page));
  }

  Widget _root(AppSection s) => switch (s) {
        AppSection.overview => const OverviewScreen(),
        AppSection.home => const HomeScreen(),
        AppSection.weather => const WeatherScreen(),
        AppSection.messages => const MessagesScreen(),
        AppSection.servers => const ServersScreen(),
        AppSection.services => const ServicesScreen(),
        AppSection.docker => const DockerScreen(),
        AppSection.terminal => const TerminalScreen(),
        AppSection.files => const FilesScreen(),
        AppSection.music => const MusicScreen(),
        AppSection.monitoring => const MonitoringScreen(),
        AppSection.activity => const ActivityScreen(),
        AppSection.settings => const SettingsScreen(),
        AppSection.calendar => const CalendarScreen(),
      };

  Widget _sectionNavigator(AppSection s) {
    return HeroControllerScope.none(
      child: Navigator(
        key: _navKeys[s],
        onGenerateRoute: (settings) => MaterialPageRoute<void>(builder: (_) => _root(s), settings: settings),
      ),
    );
  }

  Future<void> _handleBack() async {
    final nav = _navKeys[_section]?.currentState;
    if (nav != null && await nav.maybePop()) return;
    if (_fullscreen.value) {
      _fullscreen.value = false;
      return;
    }
    if (_moreOpen) {
      setState(() => _moreOpen = false);
      return;
    }
    if (AppSection.hidden.contains(_section)) {
      _select(_from);
      return;
    }
    if (_section != AppSection.overview) {
      _select(AppSection.overview);
      return;
    }
    await SystemNavigator.pop();
  }

  /// The user the pages were built for (1.6.0).
  String? _userId;

  @override
  Widget build(BuildContext context) {
    // 1.6.0: users. Nobody chosen on this device: "Who is using HomeOps?".
    final users = ref.watch(usersProvider);
    if (users.choosing) {
      _userId = null;
      return const WhoIsUsing();
    }
    final me = users.current;
    if (me.id != _userId) {
      // Another user: start again on the start page; nothing of the one
      // before stays built.
      _userId = me.id;
      _section = AppSection.overview;
      _from = AppSection.overview;
      _moreOpen = false;
      _built
        ..clear()
        ..add(AppSection.overview);
    }
    if (!sectionAllowed(_section, me)) _section = AppSection.overview;
    final width = MediaQuery.sizeOf(context).width;
    final mobile = width < 700;
    final content = IndexedStack(
      index: AppSection.values.indexOf(_section),
      children: [
        // Hidden sections keep their state but do not animate (the start
        // page's clock, charts): saves battery. A section the user may not
        // see is never built.
        for (final s in AppSection.values)
          _built.contains(s) && sectionAllowed(s, me) ? TickerMode(enabled: s == _section, child: _sectionNavigator(s)) : const SizedBox.shrink(),
      ],
    );

    return _ShellScope(
      controller: _controller,
      section: _section,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleBack();
        },
        child: ValueListenableBuilder<bool>(
          valueListenable: _fullscreen,
          builder: (context, full, _) {
            if (full) return Scaffold(body: SafeArea(child: content));
            // A hidden page keeps the tab / item it was opened from lit.
            final shown = AppSection.hidden.contains(_section) ? _from : _section;
            // 1.6.0: the owner's order (Settings → Layout), on all devices;
            // only what this user may see.
            final layout = ref.watch(layoutProvider);
            final listed = [
              for (final n in layout.listed([for (final s in AppSection.navOrder) s.name]))
                if (sectionAllowed(AppSection.values.byName(n), me)) AppSection.values.byName(n),
            ];
            final primary = [for (final n in layout.tabs([for (final s in listed) s.name])) AppSection.values.byName(n)];
            final moreItems = [for (final s in listed) if (!primary.contains(s)) s];
            final medicines = me.can(Perm.medicines);
            // No "More" for a user with nothing more to see.
            final showMore = moreItems.isNotEmpty || medicines;
            // 1.6.0 music: the song now floats above the tab bar (phones)
            // or at the bottom of the page; the pages leave room for it.
            final music = ref.read(servicesProvider).music;
            if (mobile) {
              final inMore = !primary.contains(shown);
              final more = primary.length;
              final selected = _moreOpen ? more : (inMore ? more : primary.indexOf(shown));
              // Floating glass tab bar; the pages scroll on underneath it
              // (extendBody), their bottom padding includes its height.
              return Scaffold(
                extendBody: true,
                body: GlassBarScope(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: music.hasSong,
                    builder: (context, hasSong, _) {
                      final mini = hasSong && me.can(Perm.music);
                      return Stack(
                        children: [
                          // Always wrapped (only the room changes), so the
                          // pages keep their state when a song starts.
                          _withRoomBelow(context, content, mini ? MiniPlayer.height + 8 : 0),
                          if (_moreOpen)
                            Positioned.fill(
                              child: _MorePage(
                                items: moreItems,
                                onSelect: _select,
                                // 1.6.0: the medicine history (the row in
                                // "Today" now hides when nothing is due).
                                onMedicines: medicines ? () => unawaited(_push(const MedicationHistoryScreen(), AppSection.overview)) : null,
                              ),
                            ),
                          if (mini && !_moreOpen)
                            Positioned(
                              left: 10,
                              right: 10,
                              bottom: MediaQuery.paddingOf(context).bottom + 6,
                              child: const MiniPlayer(),
                            ),
                        ],
                      );
                    },
                  ),
                ),
                bottomNavigationBar: GlassTabBar(
                  selectedIndex: selected,
                  onSelected: (i) {
                    if (i == more) {
                      setState(() => _moreOpen = !_moreOpen || !inMore);
                    } else {
                      _select(primary[i]);
                    }
                  },
                  items: [
                    for (final s in primary) GlassTabItem(icon: s.icon, selectedIcon: s.selectedIcon, label: s.label),
                    if (showMore) const GlassTabItem(icon: Icons.apps_outlined, selectedIcon: Icons.apps, label: 'More'),
                  ],
                ),
              );
            }
            final expanded = width >= 1100 && _railExpanded;
            // 1.6.0 (owner: "in landscape modes the nav bar have a BG of a
            // gradient, which is not inline with portait"): the glass
            // sidebar sits on the plain page background, like the phone's
            // tab bar over the page (the coloured light behind it is gone).
            return Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: music.hasSong,
                builder: (context, hasSong, _) {
                  final mini = hasSong && me.can(Perm.music);
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Row(
                        children: [
                          _Sidebar(
                            sections: listed,
                            expanded: expanded,
                            canExpand: width >= 1100,
                            selected: shown,
                            onSelect: _select,
                            onToggle: () => setState(() => _railExpanded = !_railExpanded),
                          ),
                          // Its own screen-reader container: the pages' route
                          // barriers block what was drawn before them in the same
                          // container, which hid the whole sidebar.
                          Expanded(
                            child: Semantics(
                              container: true,
                              explicitChildNodes: true,
                              child: _withRoomBelow(context, content, mini ? MiniPlayer.height + 16 : 0),
                            ),
                          ),
                        ],
                      ),
                      if (mini)
                        Positioned(
                          right: 20,
                          bottom: MediaQuery.paddingOf(context).bottom + 12,
                          width: 460,
                          child: const MiniPlayer(),
                        ),
                    ],
                  );
                },
              ),
            );
          },
        ),
      ),
    );
  }
}

/// [child] with [extra] more room at the bottom (the pages' padding comes
/// from MediaQuery's bottom padding; 1.6.0: the mini player).
Widget _withRoomBelow(BuildContext context, Widget child, double extra) {
  final mq = MediaQuery.of(context);
  return MediaQuery(data: mq.copyWith(padding: mq.padding.copyWith(bottom: mq.padding.bottom + extra)), child: child);
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({
    required this.sections,
    required this.expanded,
    required this.canExpand,
    required this.selected,
    required this.onSelect,
    required this.onToggle,
  });

  /// In the owner's order (1.6.0).
  final List<AppSection> sections;
  final bool expanded;
  final bool canExpand;
  final AppSection selected;
  final ValueChanged<AppSection> onSelect;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    ref.watch(liveTickProvider);
    final servers = ref.watch(serversProvider).value ?? const [];
    final services = ref.watch(servicesProvider);
    final online = servers.where((s) => services.connections.info(s.id).status == ConnectionStatus.connected).length;
    final attention = servers.where((s) => services.connections.info(s.id).status.needsAttention).length;

    final header = Padding(
      padding: EdgeInsets.fromLTRB(expanded ? 16 : 0, 16, expanded ? 12 : 0, 14),
      child: Row(
        mainAxisAlignment: expanded ? MainAxisAlignment.start : MainAxisAlignment.center,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Image.asset('assets/images/logo.png', width: 32, height: 32, filterQuality: FilterQuality.medium),
          ),
          if (expanded) ...[
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(AppInfo.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text('v${AppInfo.version}', style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    final footer = Padding(
      padding: EdgeInsets.all(expanded ? 12 : 8),
      child: expanded
          ? Row(
              children: [
                const SizedBox(width: 4),
                Icon(Icons.circle, size: 10, color: online > 0 ? AppColors.success : AppColors.neutral),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$online of ${servers.length} online',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                if (canExpand)
                  IconButton(
                    tooltip: 'Collapse sidebar',
                    icon: const Icon(Icons.keyboard_double_arrow_left, size: 18),
                    onPressed: onToggle,
                  ),
              ],
            )
          : Column(
              children: [
                Tooltip(
                  message: '$online of ${servers.length} servers online',
                  child: Text('$online/${servers.length}', style: theme.textTheme.labelSmall),
                ),
                if (canExpand)
                  IconButton(
                    tooltip: 'Expand sidebar',
                    icon: const Icon(Icons.keyboard_double_arrow_right, size: 18),
                    onPressed: onToggle,
                  ),
              ],
            ),
    );

    // A floating glass panel over the soft backdrop light, which it bends at
    // its rim (refraction where the device supports it).
    return SafeArea(
      right: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: expanded ? 232 : 72,
          child: GlassSurface(
            borderRadius: BorderRadius.circular(22),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  header,
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.symmetric(horizontal: expanded ? 10 : 8),
                      children: [
                        for (final s in sections)
                          _NavItem(
                            section: s,
                            selected: s == selected,
                            expanded: expanded,
                            onTap: () => onSelect(s),
                            badge: s == AppSection.servers && attention > 0 ? '$attention' : null,
                          ),
                      ],
                    ),
                  ),
                  footer,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.section, required this.selected, required this.expanded, required this.onTap, this.badge});

  final AppSection section;
  final bool selected;
  final bool expanded;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant;
    const radius = BorderRadius.all(Radius.circular(14));
    final item = Stack(
      children: [
        // The selected item sits in a lighter glass drop.
        Positioned.fill(
          child: AnimatedOpacity(
            opacity: selected ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            child: const GlassBubble(radius: 14),
          ),
        ),
        InkWell(
          borderRadius: radius,
          onTap: onTap,
          splashFactory: NoSplash.splashFactory,
          hoverColor: Colors.white.withValues(alpha: 0.05),
          highlightColor: Colors.white.withValues(alpha: 0.06),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: expanded ? 12 : 0, vertical: 10),
            child: Row(
              mainAxisAlignment: expanded ? MainAxisAlignment.start : MainAxisAlignment.center,
              children: [
                Badge(
                  isLabelVisible: badge != null && !expanded,
                  label: Text(badge ?? ''),
                  backgroundColor: AppColors.danger,
                  child: Icon(selected ? section.selectedIcon : section.icon, size: 20, color: selected ? theme.colorScheme.primary : fg),
                ),
                if (expanded) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      section.label,
                      style: theme.textTheme.bodyMedium?.copyWith(color: fg, fontWeight: selected ? FontWeight.w600 : FontWeight.w500),
                    ),
                  ),
                  if (badge != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                      decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(10)),
                      child: Text(badge!, style: theme.textTheme.labelSmall?.copyWith(color: Colors.white)),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
    // One button per section for screen readers, also in the narrow
    // (icon-only) sidebar, with its selected state.
    final labelled = Semantics(
      container: true,
      button: true,
      selected: selected,
      label: badge == null ? section.label : '${section.label}, $badge need attention',
      excludeSemantics: true,
      onTap: onTap,
      child: item,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: expanded ? labelled : Tooltip(message: section.label, excludeFromSemantics: true, child: labelled),
    );
  }
}

class _MorePage extends StatelessWidget {
  const _MorePage({required this.items, required this.onSelect, required this.onMedicines});

  /// The sections that are not in the tab bar, in the owner's order.
  final List<AppSection> items;
  final ValueChanged<AppSection> onSelect;

  /// Null: the user may not see the medicine log.
  final VoidCallback? onMedicines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    // A sheet of glass over the current page, with glass tiles on it.
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24, tileMode: TileMode.mirror),
        child: Material(
          color: (dark ? Colors.black : Colors.white).withValues(alpha: dark ? 0.55 : 0.6),
          child: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('More', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 16),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  children: [
                    for (final s in items)
                      GlassTile(
                        onTap: () => onSelect(s),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(s.icon, size: 28, color: theme.colorScheme.primary),
                            const SizedBox(height: 8),
                            Text(s.label, style: theme.textTheme.labelLarge),
                          ],
                        ),
                      ),
                    if (onMedicines != null)
                      GlassTile(
                        onTap: onMedicines,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.medication_outlined, size: 28, color: theme.colorScheme.primary),
                            const SizedBox(height: 8),
                            Text('Medicines', style: theme.textTheme.labelLarge),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The back arrow of a hidden page (Weather, Messages, Calendar) shown by
/// the shell: back to where it was opened from. Null elsewhere (a pushed
/// page has its own back arrow).
Widget? hiddenPageBack(BuildContext context) {
  final shell = ShellController.maybeOf(context);
  final from = shell?.openedFrom;
  if (shell == null || from == null || Navigator.of(context).canPop()) return null;
  return IconButton(tooltip: 'Back to ${from.label}', icon: const Icon(Icons.arrow_back), onPressed: shell.back);
}
