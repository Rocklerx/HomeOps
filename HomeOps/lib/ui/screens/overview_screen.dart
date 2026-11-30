import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/formatters.dart';
import '../../models/activity.dart';
import '../../models/connection.dart';
import '../../models/docker.dart';
import '../../models/server.dart';
import '../../services/alerts.dart';
import '../../services/docker/web_links.dart';
import '../../state/providers.dart';
import '../neon/glass.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import '../widgets/server_card.dart';
import '../widgets/wol_dialogs.dart';
import 'activity_screen.dart';
import 'add_server_screen.dart';
import 'discovery_screen.dart';
import 'medication_screen.dart';
import 'today_card.dart';

/// Start page: what needs attention, quick actions, the servers, the web
/// apps running on them and the medicine log. Shows the last known data
/// from the device's database immediately and updates as servers answer.
class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serversAsync = ref.watch(serversProvider);
    ref.watch(liveTickProvider);
    final services = ref.watch(servicesProvider);
    final settings = ref.watch(settingsProvider);

    Future<void> refreshAll() async {
      for (final s in services.servers.all()) {
        services.monitor.refreshNow(s.id);
      }
      services.refreshInventories();
    }

    return PageScaffold(
      scrollUnderBar: true,
      title: 'Overview',
      subtitle: 'Homelab at a glance',
      actions: [
        IconButton(tooltip: 'Refresh all', icon: const Icon(Icons.refresh), onPressed: refreshAll),
        const SizedBox(width: 4),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AddServerScreen())),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add server'),
        ),
      ],
      body: serversAsync.when(
        loading: () => const LoadingState(),
        error: (e, _) => ErrorState(message: '$e'),
        data: (servers) {
          if (servers.isEmpty) {
            return ListView(
              padding: pagePadding(context),
              children: [
                const _Welcome(),
                if (settings.todayCard) ...[
                  const SizedBox(height: 16),
                  Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: const TodayCard())),
                ],
                if (settings.medicationCard) ...[
                  const SizedBox(height: 16),
                  Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: const MedicationCard())),
                ],
              ],
            );
          }
          ConnectionStatus st(ServerConfig s) => services.connections.info(s.id).status;
          final online = servers.where((s) => st(s) == ConnectionStatus.connected).toList();
          final offline = servers.where((s) => st(s) == ConnectionStatus.unreachable || st(s) == ConnectionStatus.failed).toList();

          // Aggregates over servers with data (cached data counts: instant start).
          double cpuSum = 0;
          var cpuN = 0;
          var memUsed = 0, memTotal = 0, diskUsed = 0, diskTotal = 0;
          double rx = 0, tx = 0;
          DateTime? newest;
          for (final s in servers) {
            final mon = services.monitor.current(s.id);
            final m = mon.metrics;
            if (m == null) continue;
            if (mon.lastUpdated != null && (newest == null || mon.lastUpdated!.isAfter(newest))) newest = mon.lastUpdated;
            if (!online.contains(s)) continue;
            if (m.cpuPercent != null) {
              cpuSum += m.cpuPercent!;
              cpuN++;
            }
            memUsed += m.memUsed ?? 0;
            memTotal += m.memTotal ?? 0;
            diskUsed += m.diskUsed;
            diskTotal += m.diskTotal;
            rx += m.rxBps ?? 0;
            tx += m.txBps ?? 0;
          }
          var running = 0, containers = 0, unhealthy = 0, failed = 0;
          for (final s in servers) {
            final d = services.docker.current(s.id);
            if (d != null) {
              running += d.running;
              containers += d.containers.length;
              unhealthy += d.unhealthy;
            }
            final sd = services.systemd.current(s.id);
            if (sd != null && sd.available) failed += sd.failed;
          }
          final alerts = computeAlerts(
            servers: servers,
            connection: services.connections.info,
            monitor: services.monitor.current,
            docker: services.docker.current,
            systemd: services.systemd.current,
            settings: settings,
          );

          final summary = NeonCard(
            title: 'Summary',
            metric: true,
            icon: Icons.speed,
            color: Neon.cpu,
            tint: 0.03,
            value: '${online.length}/${servers.length} online',
            valueColor: offline.isEmpty ? Neon.cpu : Neon.thermal,
            titleSize: 15,
            child: SizedBox(
              height: 168,
              child: Row(
                children: [
                  SizedBox(
                    width: 50,
                    child: LedColumn(label: 'CPU', value: cpuN == 0 ? null : cpuSum / cpuN / 100, text: cpuN == 0 ? Fmt.unknown : Fmt.percent(cpuSum / cpuN, decimals: 1), color: Neon.cpu, segments: 14),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 50,
                    child: LedColumn(label: 'MEM', value: memTotal == 0 ? null : memUsed / memTotal, text: memTotal == 0 ? Fmt.unknown : Fmt.percent(memUsed * 100 / memTotal, decimals: 1), color: Neon.memory, segments: 14),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 50,
                    child: LedColumn(label: 'DISK', value: diskTotal == 0 ? null : diskUsed / diskTotal, text: diskTotal == 0 ? Fmt.unknown : Fmt.percent(diskUsed * 100 / diskTotal), color: Neon.disk, segments: 14),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        NeonStat(label: 'Network', value: online.isEmpty ? Fmt.unknown : '↓ ${Fmt.rate(rx)}  ↑ ${Fmt.rate(tx)}', color: Neon.network),
                        InkWell(
                          onTap: () => ShellController.of(context).select(AppSection.docker),
                          child: NeonStat(
                            label: 'Containers',
                            value: containers == 0 ? Fmt.unknown : '$running running of $containers${unhealthy > 0 ? ' · $unhealthy unhealthy' : ''}',
                            color: unhealthy > 0 ? Neon.thermal : Neon.cyan,
                          ),
                        ),
                        InkWell(
                          onTap: () => ShellController.of(context).select(AppSection.services),
                          child: NeonStat(label: 'Services', value: failed > 0 ? '$failed failed' : 'No failed services', color: failed > 0 ? Neon.danger : Neon.cpu),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );

          final serverGrid = ResponsiveGrid(minItemWidth: 300, children: [for (final s in servers) ServerCard(server: s)]);
          final apps = _AppLauncher(servers: servers);
          final attention = _NeedsAttention(alerts: alerts, offline: offline);
          final actions = _QuickActions(servers: servers, offline: offline, onRefresh: refreshAll);
          final wide = MediaQuery.sizeOf(context).width >= 1280;

          final mainColumn = <Widget>[
            const SectionHeader(title: 'Servers', icon: Icons.dns_outlined),
            serverGrid,
            const SizedBox(height: 16),
            apps,
          ];
          // Today and the medicine log come first on every screen size, so
          // the medicine log is visible without scrolling.
          final top = <Widget>[
            if (settings.todayCard) ...[const TodayCard(), const SizedBox(height: 12)],
            if (settings.medicationCard) ...[const MedicationCard(), const SizedBox(height: 12)],
          ];
          final sideColumn = <Widget>[
            ...top,
            attention,
            const SizedBox(height: 12),
            const _RecentActivity(),
          ];

          // Phones: the status line floats in glass above the tab bar, so the
          // list needs room for it at the end.
          final glassBar = GlassBarScope.present(context);
          final padding = pagePadding(context);
          final statusOk = alerts.isEmpty && offline.isEmpty;
          final statusText = [
            '${servers.length} server${servers.length == 1 ? '' : 's'}',
            '${online.length} online',
            if (containers > 0) '$running containers running',
            alerts.isEmpty ? 'no alerts' : '${alerts.length} alert${alerts.length == 1 ? '' : 's'}',
          ].join(' · ');
          final statusTime = newest == null ? null : Fmt.time(newest);
          final list = RefreshIndicator(
                  onRefresh: () async {
                    for (final s in servers) {
                      await services.monitor.refreshNow(s.id);
                    }
                  },
                  child: ListView(
                    padding: glassBar ? padding.copyWith(bottom: padding.bottom + 44) : padding,
                    children: [
                      _PendingHostKeys(servers: servers),
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [actions, const SizedBox(height: 12), summary, const SizedBox(height: 16), ...mainColumn],
                              ),
                            ),
                            const SizedBox(width: 16),
                            SizedBox(width: 380, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: sideColumn)),
                          ],
                        )
                      else ...[
                        ...top,
                        attention,
                        const SizedBox(height: 12),
                        actions,
                        const SizedBox(height: 12),
                        summary,
                        const SizedBox(height: 16),
                        ...mainColumn,
                        const SizedBox(height: 16),
                        const _RecentActivity(),
                      ],
                    ],
                  ),
                );
          if (!glassBar) {
            return Column(
              children: [
                Expanded(child: list),
                NeonStatusBar(ok: statusOk, text: statusText, trailing: statusTime),
              ],
            );
          }
          return Stack(
            children: [
              Positioned.fill(child: list),
              Positioned(
                left: 16,
                right: 16,
                // Just above the tab bar (its height is the page's bottom padding).
                bottom: MediaQuery.paddingOf(context).bottom,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: GlassSurface(
                      borderRadius: BorderRadius.circular(16),
                      child: NeonStatusBar(ok: statusOk, text: statusText, trailing: statusTime, floating: true),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Alerts and offline servers, most important first.
class _NeedsAttention extends StatelessWidget {
  const _NeedsAttention({required this.alerts, required this.offline});
  final List<Alert> alerts;
  final List<ServerConfig> offline;

  @override
  Widget build(BuildContext context) {
    final critical = alerts.any((a) => a.severity == AlertSeverity.critical);
    final color = alerts.isEmpty ? Neon.cpu : (critical ? Neon.danger : Neon.thermal);
    return NeonCard(
      title: alerts.isEmpty ? 'All clear' : 'Needs attention',
      icon: alerts.isEmpty ? Icons.check_circle_outline : Icons.warning_amber_rounded,
      color: color,
      value: alerts.isEmpty ? null : '${alerts.length}',
      titleSize: 15,
      tint: alerts.isEmpty ? 0.03 : 0.08,
      child: alerts.isEmpty
          ? Text('All monitored servers are within their limits.', style: Neon.muted(context))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final a in alerts.take(10))
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: a.serverId == null ? null : () => ShellController.of(context).openServer(a.serverId!),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            a.severity == AlertSeverity.critical ? Icons.error : Icons.warning_amber_rounded,
                            size: 18,
                            color: a.severity == AlertSeverity.critical ? Neon.danger : Neon.thermal,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(a.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                                Text(a.detail, style: Neon.muted(context), maxLines: 2, overflow: TextOverflow.ellipsis),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (alerts.length > 10) Text('+ ${alerts.length - 10} more', style: Neon.muted(context)),
              ],
            ),
    );
  }
}

/// One-tap actions for the usual jobs.
class _QuickActions extends ConsumerWidget {
  const _QuickActions({required this.servers, required this.offline, required this.onRefresh});
  final List<ServerConfig> servers;
  final List<ServerConfig> offline;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget action(IconData icon, String label, Color color, VoidCallback onTap, {String? tooltip}) {
      final b = OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          side: BorderSide(color: color.withValues(alpha: 0.55)),
          backgroundColor: color.withValues(alpha: 0.07),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: Text(label),
      );
      return tooltip == null ? b : Tooltip(message: tooltip, child: b);
    }

    final shell = ShellController.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final s in offline.where((s) => s.wolMac != null))
          action(Icons.power_settings_new, 'Wake ${s.name}', Neon.load, () => showWakeDialog(context, s), tooltip: 'Send Wake-on-LAN to ${s.name}'),
        action(Icons.refresh, 'Refresh all', Neon.cpu, onRefresh),
        action(Icons.terminal, 'Terminal', Neon.cyan, () => shell.select(AppSection.terminal)),
        action(Icons.folder_outlined, 'Files', Neon.network, () => shell.select(AppSection.files)),
        action(Icons.view_in_ar_outlined, 'Containers', Neon.memory, () => shell.select(AppSection.docker)),
        action(Icons.radar, 'Discover', Neon.disk, () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DiscoveryScreen()))),
      ],
    );
  }
}

typedef _App = ({ServerConfig server, DockerContainer container, Uri url, String key});

/// Web apps found in the servers' containers, one tap to open.
class _AppLauncher extends ConsumerWidget {
  const _AppLauncher({required this.servers});
  final List<ServerConfig> servers;

  static String title(String container) {
    final n = container.replaceAll(RegExp(r'[-_.]+'), ' ').trim();
    if (n.isEmpty) return container;
    return n.split(' ').map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1)).join(' ');
  }

  List<_App> _collect(WidgetRef ref) {
    final services = ref.read(servicesProvider);
    final out = <_App>[];
    for (final s in servers) {
      final inv = services.docker.current(s.id);
      if (inv == null) continue;
      final custom = services.webLinks.forServer(s.id);
      final host = services.connections.info(s.id).address ?? s.lastGoodAddress ?? s.host;
      for (final c in inv.containers) {
        if (!c.isRunning) continue;
        final own = custom[c.name];
        Uri? url = own == null ? null : Uri.tryParse(own);
        url ??= WebLinks.primary(WebLinks.derive(c, host: host, all: inv.containers))?.url;
        if (url == null) continue;
        out.add((server: s, container: c, url: url, key: '${s.id}|${c.name}'));
      }
    }
    out.sort((a, b) => title(a.container.name).toLowerCase().compareTo(title(b.container.name).toLowerCase()));
    return out;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final all = _collect(ref);
    if (all.isEmpty) return const SizedBox.shrink();
    final hidden = settings.launcherHidden.toSet();
    final visible = all.where((a) => !hidden.contains(a.key)).toList();

    Future<void> open(_App a) async {
      var ok = false;
      try {
        ok = await launchUrl(a.url, mode: LaunchMode.externalApplication);
      } catch (_) {}
      if (!ok && context.mounted) showSnack(context, 'Could not open ${a.url}', error: true);
    }

    Future<void> menu(_App a, Offset pos) async {
      final v = await showMenu<String>(
        context: context,
        position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
        items: [
          PopupMenuItem(value: 'open', child: Text('Open ${a.url}')),
          const PopupMenuItem(value: 'copy', child: Text('Copy address')),
          const PopupMenuItem(value: 'hide', child: Text('Hide from start page')),
        ],
      );
      if (!context.mounted) return;
      switch (v) {
        case 'open':
          await open(a);
        case 'copy':
          await Clipboard.setData(ClipboardData(text: '${a.url}'));
          if (context.mounted) showSnack(context, 'Address copied');
        case 'hide':
          ref.read(settingsProvider.notifier).save(settings.copyWith(launcherHidden: [...settings.launcherHidden, a.key]));
      }
    }

    final services = ref.read(servicesProvider);
    final hiddenCount = all.where((a) => hidden.contains(a.key)).length;
    final collapsed = settings.launcherCollapsed.toSet();
    void toggle(String serverId) {
      final next = collapsed.contains(serverId) ? (collapsed..remove(serverId)) : (collapsed..add(serverId));
      ref.read(settingsProvider.notifier).save(settings.copyWith(launcherCollapsed: next.toList()));
    }

    // One group per server, in the order of the servers list.
    final groups = [
      for (final s in servers)
        if (visible.any((a) => a.server.id == s.id)) (server: s, apps: [for (final a in visible) if (a.server.id == s.id) a]),
    ];
    return NeonCard(
      title: 'Apps',
      icon: Icons.apps,
      color: Neon.network,
      tint: 0.04,
      titleSize: 15,
      value: '${visible.length}',
      actions: [
        if (hiddenCount > 0)
          TextButton(
            onPressed: () => ref.read(settingsProvider.notifier).save(settings.copyWith(launcherHidden: const [])),
            child: Text('Show $hiddenCount hidden'),
          ),
      ],
      child: visible.isEmpty
          ? Text('All apps are hidden.', style: Neon.muted(context))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final g in groups) ...[
                  if (g != groups.first) const SizedBox(height: 10),
                  _AppGroupHeader(
                    server: g.server,
                    count: g.apps.length,
                    status: services.connections.info(g.server.id).status,
                    collapsed: collapsed.contains(g.server.id),
                    onToggle: () => toggle(g.server.id),
                  ),
                  if (!collapsed.contains(g.server.id)) ...[
                    const SizedBox(height: 6),
                    Opacity(
                      // Apps of a server that is not online are dimmed.
                      opacity: services.connections.info(g.server.id).status.isOnline ? 1 : 0.45,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final a in g.apps)
                            _AppTile(
                              title: title(a.container.name),
                              subtitle: a.url.hasPort ? '${a.url.host}:${a.url.port}' : a.url.host,
                              tooltip: '${a.url}',
                              onTap: () => open(a),
                              onMenu: (pos) => menu(a, pos),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ],
            ),
    );
  }
}

/// Server line above its apps: status, name, number of apps, Wake up for an
/// offline server, fold button.
class _AppGroupHeader extends StatelessWidget {
  const _AppGroupHeader({required this.server, required this.count, required this.status, required this.collapsed, required this.onToggle});
  final ServerConfig server;
  final int count;
  final ConnectionStatus status;
  final bool collapsed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final st = StatusStyle.connection(status);
    final online = status.isOnline;
    final canWake = !online && status != ConnectionStatus.connecting && server.wolMac != null;
    return Semantics(
      container: true,
      label: '${server.name}, ${st.label}, $count app${count == 1 ? '' : 's'}',
      child: Row(
        children: [
          Icon(st.icon, size: 14, color: st.color),
          const SizedBox(width: 8),
          Flexible(child: Text(server.name, style: Neon.heading(context, size: 14), maxLines: 1, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 8),
          Text(online ? '$count app${count == 1 ? '' : 's'}' : '${st.label} · $count app${count == 1 ? '' : 's'}', style: Neon.muted(context, size: 11.5)),
          const Spacer(),
          if (canWake)
            TextButton.icon(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => showWakeDialog(context, server),
              icon: const Icon(Icons.power_settings_new, size: 16),
              label: const Text('Wake up'),
            ),
          IconButton(
            tooltip: collapsed ? 'Show ${server.name} apps' : 'Fold ${server.name} apps',
            visualDensity: VisualDensity.compact,
            icon: Icon(collapsed ? Icons.expand_more : Icons.expand_less, size: 20),
            onPressed: onToggle,
          ),
        ],
      ),
    );
  }
}

class _AppTile extends StatelessWidget {
  const _AppTile({required this.title, required this.subtitle, required this.tooltip, required this.onTap, required this.onMenu});
  final String title;
  final String subtitle;
  final String tooltip;
  final VoidCallback onTap;
  final void Function(Offset position) onMenu;

  static const _palette = [Neon.cpu, Neon.memory, Neon.network, Neon.load, Neon.thermal, Neon.cyan, Neon.disk, Neon.swap];

  @override
  Widget build(BuildContext context) {
    final c = _palette[title.codeUnits.fold<int>(0, (a, b) => a + b) % _palette.length];
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onLongPressStart: (d) => onMenu(d.globalPosition),
        onSecondaryTapDown: (d) => onMenu(d.globalPosition),
        child: SizedBox(
          width: 132,
          child: NeonCard(
            color: c,
            tint: 0.06,
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 9),
            onTap: onTap,
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: c.withValues(alpha: 0.16),
                    border: Border.all(color: c.withValues(alpha: 0.8)),
                    boxShadow: [BoxShadow(color: c.withValues(alpha: 0.45), blurRadius: 8)],
                  ),
                  child: Text(title.isEmpty ? '?' : title[0].toUpperCase(), style: TextStyle(fontWeight: FontWeight.w800, color: c)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: Neon.muted(context, size: 11)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingHostKeys extends ConsumerWidget {
  const _PendingHostKeys({required this.servers});
  final List<ServerConfig> servers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    return ValueListenableBuilder(
      valueListenable: services.connections.pendingHostKeys,
      builder: (context, pending, _) {
        if (pending.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            children: [
              for (final p in pending)
                StaleBanner(
                  icon: p.isChange ? Icons.gpp_bad : Icons.key,
                  color: p.isChange ? AppColors.danger : AppColors.warning,
                  message: p.isChange
                      ? '${p.server.name}: the host key changed. Connections are blocked until you review it.'
                      : '${p.server.name}: verify the host key fingerprint to start monitoring.',
                  action: TextButton(
                    onPressed: () async {
                      try {
                        await services.connections.of(p.server).ensure(interactive: true);
                      } on ConnectionFailure catch (f) {
                        if (context.mounted) showSnack(context, f.message, error: true);
                      }
                    },
                    child: Text(p.isChange ? 'Review' : 'Verify'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _RecentActivity extends ConsumerWidget {
  const _RecentActivity();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(recentActivityProvider).value ?? const [];
    return NeonCard(
      title: 'Recent activity',
      icon: Icons.history,
      color: Neon.cyan,
      tint: 0.02,
      titleSize: 15,
      actions: [TextButton(onPressed: () => ShellController.of(context).select(AppSection.activity), child: const Text('View all'))],
      child: entries.isEmpty
          ? Text('Nothing yet.', style: Neon.muted(context))
          : Column(children: [for (final e in entries.take(8)) ActivityTile(entry: e, dense: true)]),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          children: [
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Image.asset('assets/images/logo.png', width: 88, height: 88),
            ),
            const SizedBox(height: 20),
            Text('Welcome to HomeOps', style: Neon.heading(context, size: 24, weight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              'HomeOps connects directly to your Linux servers over SSH. Nothing is installed on the servers and no '
              'cloud service is involved. Add a server manually or let HomeOps discover hosts on your LAN and tailnet.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AddServerScreen())),
                  icon: const Icon(Icons.add),
                  label: const Text('Add a server'),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DiscoveryScreen())),
                  icon: const Icon(Icons.radar),
                  label: const Text('Discover hosts'),
                ),
              ],
            ),
            const SizedBox(height: 28),
            NeonCard(
              color: Neon.cpu,
              tint: 0.03,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('What you need', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  for (final line in const [
                    'The server address (LAN IP, host name or Tailscale MagicDNS name).',
                    'An SSH user. Key authentication is recommended; HomeOps can generate a key for you.',
                    'Optional: sudo rights for starting and stopping system services.',
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.check, size: 16, color: AppColors.success),
                          const SizedBox(width: 8),
                          Expanded(child: Text(line, style: theme.textTheme.bodySmall)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared helper: activity category icon.
IconData activityIcon(ActivityCategory c) => switch (c) {
      ActivityCategory.connection => Icons.lan,
      ActivityCategory.security => Icons.shield,
      ActivityCategory.docker => Icons.view_in_ar,
      ActivityCategory.service => Icons.settings_suggest,
      ActivityCategory.file => Icons.folder,
      ActivityCategory.terminal => Icons.terminal,
      ActivityCategory.discovery => Icons.radar,
      ActivityCategory.server => Icons.dns,
      ActivityCategory.app => Icons.apps,
    };
