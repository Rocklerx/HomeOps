import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/connection.dart';
import '../../models/metrics.dart';
import '../../models/server.dart';
import '../../services/monitoring/disk_meters.dart';
import '../../services/monitoring/monitor_service.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/disk_meters_dialog.dart';
import '../widgets/page.dart';
import 'add_server_screen.dart';
import 'backups_view.dart';
import 'docker_screen.dart';
import 'files_screen.dart';
import 'server_dashboard.dart';
import 'servers_screen.dart';
import 'services_screen.dart';
import 'terminal_screen.dart';

enum ServerTab {
  overview('Overview', Icons.dashboard_outlined),
  hardware('Hardware', Icons.memory),
  storage('Storage', Icons.storage),
  network('Network', Icons.lan_outlined),
  backups('Backups', Icons.backup_outlined),
  services('Services', Icons.settings_suggest_outlined),
  docker('Docker', Icons.view_in_ar_outlined),
  terminal('Terminal', Icons.terminal),
  files('Files', Icons.folder_outlined);

  const ServerTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

class ServerDetailScreen extends ConsumerStatefulWidget {
  const ServerDetailScreen({super.key, required this.serverId, this.initialTab = ServerTab.overview});

  final String serverId;
  final ServerTab initialTab;

  @override
  ConsumerState<ServerDetailScreen> createState() => _ServerDetailScreenState();
}

class _ServerDetailScreenState extends ConsumerState<ServerDetailScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: ServerTab.values.length, vsync: this, initialIndex: widget.initialTab.index);
  VoidCallback? _releaseLive;

  @override
  void initState() {
    super.initState();
    _releaseLive = ref.read(servicesProvider).monitor.acquireLive(widget.serverId);
    _tabs.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _releaseLive?.call();
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final servers = ref.watch(serversProvider).value ?? const [];
    final server = servers.where((s) => s.id == widget.serverId).firstOrNull;
    final services = ref.watch(servicesProvider);
    if (server == null) {
      return PageScaffold(
        title: 'Server',
        body: servers.isEmpty && ref.watch(serversProvider).isLoading
            ? const LoadingState()
            : const EmptyState(icon: Icons.dns_outlined, title: 'Server not found', message: 'It may have been removed.'),
      );
    }
    final conn = services.connections.of(server);
    return ValueListenableBuilder<ConnectionInfo>(
      valueListenable: conn.info,
      builder: (context, info, _) {
        return PageScaffold(
          scrollUnderBar: true,
          title: server.name,
          subtitle: '${server.username}@${server.displayAddress}${info.address != null ? ' · via ${info.address}' : ''}',
          actions: [
            StatusBadge(status: info.status),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Refresh now',
              icon: const Icon(Icons.refresh),
              onPressed: () async {
                await services.monitor.refreshNow(server.id);
                final f = conn.info.value.failure;
                if (f != null && !conn.isConnected && context.mounted) showSnack(context, f.message, error: true);
              },
            ),
            IconButton(
              tooltip: 'Edit server',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AddServerScreen(existing: server))),
            ),
            ServerActionsMenu(server: server),
          ],
          bottom: TabBar(
            controller: _tabs,
            isScrollable: true,
            tabs: [for (final t in ServerTab.values) Tab(icon: Icon(t.icon, size: 18), text: t.label, height: 56)],
          ),
          body: TabBarView(
            controller: _tabs,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              _OverviewTab(server: server),
              _HardwareTab(server: server),
              _StorageTab(server: server),
              _NetworkTab(server: server),
              BackupsView(server: server),
              ServicesView(server: server, embedded: true),
              DockerView(server: server, embedded: true),
              // The terminal has its key bar at the bottom: keep it above the glass bar.
              SafeArea(top: false, left: false, right: false, child: TerminalPane(server: server)),
              FileBrowser(server: server),
            ],
          ),
        );
      },
    );
  }
}

/// Rebuilds on monitoring updates of [server] and shows connection problems.
class _MonitorBuilder extends ConsumerWidget {
  const _MonitorBuilder({required this.server, required this.builder});

  final ServerConfig server;
  final Widget Function(BuildContext context, MonitorState state, ConnectionInfo info) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final conn = services.connections.of(server);
    final settings = ref.watch(settingsProvider);
    return ListenableBuilder(
      listenable: Listenable.merge([conn.info, services.monitor.stateOf(server.id)]),
      builder: (context, _) {
        final state = services.monitor.current(server.id);
        final info = conn.info.value;
        final banners = <Widget>[];
        if (info.status.needsAttention || info.status == ConnectionStatus.unreachable || info.status == ConnectionStatus.failed) {
          final style = StatusStyle.connection(info.status);
          banners.add(StaleBanner(
            icon: style.icon,
            color: style.color,
            message: [
              info.failure?.message ?? style.label,
              if (state.hasData) 'Showing data from ${Fmt.relative(state.lastUpdated)}.',
            ].join(' '),
            action: TextButton(
              onPressed: () async {
                try {
                  await conn.ensure(interactive: true);
                  await services.monitor.refreshNow(server.id);
                } on ConnectionFailure catch (f) {
                  if (context.mounted) showSnack(context, f.message, error: true);
                }
              },
              child: Text(info.status.needsAttention ? 'Resolve' : 'Retry'),
            ),
          ));
        } else if (state.hasData && state.isStale(Duration(seconds: settings.liveIntervalSec * 2))) {
          banners.add(StaleBanner(
            icon: Icons.history,
            color: AppColors.info,
            message: 'Data from ${Fmt.relative(state.lastUpdated)}${state.polling ? ' · refreshing…' : ''}',
          ));
        }
        if (!state.hasData) {
          if (state.polling || info.status == ConnectionStatus.connecting) {
            return const LoadingState(message: 'Collecting metrics…');
          }
          return ListView(
            padding: pagePadding(context),
            children: [
              ...banners,
              EmptyState(
                icon: Icons.monitor_heart_outlined,
                title: server.monitoringEnabled ? 'No data yet' : 'Monitoring is paused',
                message: server.monitoringEnabled
                    ? 'HomeOps collects metrics as soon as the server is reachable.'
                    : 'Resume monitoring from the server menu to collect metrics.',
                action: FilledButton.tonalIcon(
                  onPressed: () => services.monitor.refreshNow(server.id),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Collect now'),
                ),
              ),
            ],
          );
        }
        return Column(
          children: [
            if (banners.isNotEmpty) Padding(padding: pagePadding(context).copyWith(bottom: 0), child: Column(children: banners)),
            Expanded(child: builder(context, state, info)),
          ],
        );
      },
    );
  }
}

class _OverviewTab extends ConsumerWidget {
  const _OverviewTab({required this.server});
  final ServerConfig server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    return _MonitorBuilder(
      server: server,
      builder: (context, state, info) => ServerDashboard(
        server: server,
        state: state,
        info: info,
        recent: services.monitor.recent(server.id),
      ),
    );
  }
}

class _HardwareTab extends StatelessWidget {
  const _HardwareTab({required this.server});
  final ServerConfig server;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _MonitorBuilder(
      server: server,
      builder: (context, state, info) {
        final m = state.metrics!;
        final st = state.staticInfo;
        return ListView(
          padding: pagePadding(context),
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionHeader(title: 'Processor', icon: Icons.memory),
                  InfoTable(rows: [
                    ('Model', st?.cpuModel),
                    ('Sockets', st?.cpuSockets?.toString()),
                    ('Cores', st?.cpuCores?.toString()),
                    ('Threads', (st?.cpuThreads ?? m.perCorePercent.length).toString()),
                    ('Overall usage', Fmt.percent(m.cpuPercent, decimals: 1)),
                    ('Load average', '${Fmt.number(m.load1)} · ${Fmt.number(m.load5)} · ${Fmt.number(m.load15)}'),
                  ]),
                  const SizedBox(height: 12),
                  if (m.perCorePercent.isEmpty)
                    Text('Per-core usage appears after the second sample.', style: theme.textTheme.bodySmall)
                  else
                    ResponsiveGrid(
                      minItemWidth: 150,
                      spacing: 10,
                      children: [
                        for (var i = 0; i < m.perCorePercent.length; i++)
                          UsageBar(percent: m.perCorePercent[i], label: 'CPU $i', trailing: Fmt.percent(m.perCorePercent[i])),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionHeader(title: 'Temperatures', icon: Icons.thermostat),
                  if (m.temperatures.isEmpty)
                    Text(
                      'No temperature sensors are exposed by this system (common for virtual machines). '
                      'Nothing is estimated.',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    )
                  else
                    for (final t in m.temperatures)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: UsageBar(
                          percent: t.celsius,
                          color: t.celsius >= 85 ? AppColors.danger : (t.celsius >= 70 ? AppColors.warning : AppColors.success),
                          label: '${t.source} · ${t.label}',
                          trailing: Fmt.celsius(t.celsius),
                        ),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionHeader(title: 'Machine', icon: Icons.computer),
                  InfoTable(rows: [
                    ('Vendor', st?.vendor),
                    ('Product', st?.product),
                    ('Board', st?.board),
                    ('BIOS', st?.biosVersion),
                    ('Virtualization', st?.virtualization ?? (st == null ? null : 'None detected')),
                    ('Kernel', st?.kernel),
                    ('Operating system', st?.osName),
                    ('Memory', Fmt.bytes(m.memTotal)),
                    ('Uptime', Fmt.uptime(m.uptimeSeconds)),
                  ]),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StorageTab extends ConsumerWidget {
  const _StorageTab({required this.server});
  final ServerConfig server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final services = ref.read(servicesProvider);
    return _MonitorBuilder(
      server: server,
      builder: (context, state, info) {
        final m = state.metrics!;
        final meterMounts = {for (final v in diskMetersFor(server, m)) if (v.usage != null) v.usage!.mount: v.label};
        Widget disk(DiskUsage d, {bool network = false}) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(network ? Icons.lan : (d.removable ? Icons.usb : Icons.storage), size: 18, color: theme.colorScheme.onSurfaceVariant),
                      const SizedBox(width: 8),
                      Expanded(child: Text(d.mount, style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis)),
                      if (meterMounts.containsKey(d.mount)) ...[
                        Pill(label: 'Meter: ${meterMounts[d.mount]}', color: AppColors.teal, icon: Icons.speed, compact: true),
                        const SizedBox(width: 4),
                      ],
                      if (d.removable) const Pill(label: 'External', color: AppColors.info, icon: Icons.usb, compact: true),
                      if (network) const Pill(label: 'Network', color: AppColors.violet, icon: Icons.lan, compact: true),
                      const SizedBox(width: 8),
                      Text(Fmt.percent(d.percent), style: theme.textTheme.titleSmall?.copyWith(color: AppColors.usage(d.percent))),
                    ],
                  ),
                  const SizedBox(height: 6),
                  UsageBar(percent: d.percent, height: 8),
                  const SizedBox(height: 4),
                  Text(
                    '${Fmt.bytes(d.used)} used · ${Fmt.bytes(d.available)} free · ${Fmt.bytes(d.total)} total · ${d.fsType} · ${d.device}',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            );
        return ListView(
          padding: pagePadding(context),
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionHeader(
                    title: 'Filesystems',
                    subtitle: '${Fmt.bytes(m.diskUsed)} used of ${Fmt.bytes(m.diskTotal)}',
                    icon: Icons.storage,
                    actions: [
                      TextButton.icon(
                        onPressed: () => showDiskMetersDialog(context, services, server, m.disks),
                        icon: const Icon(Icons.tune, size: 18),
                        label: const Text('Meters'),
                      ),
                    ],
                  ),
                  if (m.disks.isEmpty) Text('No local filesystems reported.', style: theme.textTheme.bodySmall),
                  for (final d in m.disks) disk(d),
                ],
              ),
            ),
            if (state.networkMounts.isNotEmpty) ...[
              const SizedBox(height: 16),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionHeader(title: 'Network shares', icon: Icons.lan),
                    for (final nm in state.networkMounts)
                      () {
                        final usage = state.networkDisks.where((d) => d.mount == nm.mount).firstOrNull;
                        if (usage != null) return disk(usage, network: true);
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.lan),
                          title: Text(nm.mount),
                          subtitle: Text('${nm.type} · ${nm.source} · usage unavailable (share may be unreachable)'),
                        );
                      }(),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionHeader(title: 'Disk activity', icon: Icons.sd_storage_outlined),
                  if (m.diskIo.isEmpty)
                    Text('Disk I/O rates appear after the second sample.', style: theme.textTheme.bodySmall)
                  else
                    for (final io in m.diskIo)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.album_outlined),
                        title: Text(io.device),
                        trailing: Text(
                          'R ${Fmt.rate(io.readBps)}   W ${Fmt.rate(io.writeBps)}',
                          style: theme.textTheme.bodySmall?.copyWith(fontFeatures: tabularFigures),
                        ),
                      ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _NetworkTab extends ConsumerWidget {
  const _NetworkTab({required this.server});
  final ServerConfig server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final theme = Theme.of(context);
    return _MonitorBuilder(
      server: server,
      builder: (context, state, info) {
        final m = state.metrics!;
        final recent = services.monitor.recent(server.id);
        return ListView(
          padding: pagePadding(context),
          children: [
            ChartCard(
              title: 'Throughput (physical interfaces)',
              icon: Icons.swap_vert,
              value: '↓ ${Fmt.rate(m.rxBps)}  ↑ ${Fmt.rate(m.txBps)}',
              chart: TimeSeriesChart(
                height: 160,
                formatValue: (v) => Fmt.rate(v),
                series: [
                  ChartSeries(label: 'Download', color: AppColors.rx, points: [for (final r in recent) (r.timestamp, r.rxBps)]),
                  ChartSeries(label: 'Upload', color: AppColors.tx, points: [for (final r in recent) (r.timestamp, r.txBps)]),
                ],
                emptyMessage: 'Collecting live samples…',
              ),
            ),
            const SizedBox(height: 16),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionHeader(title: 'Interfaces', icon: Icons.settings_ethernet),
                  for (final i in m.interfaces)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            i.isTailscale ? Icons.hub : (i.isVirtual ? Icons.device_hub : Icons.settings_ethernet),
                            size: 18,
                            color: i.isTailscale ? AppColors.teal : theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(i.name, style: theme.textTheme.titleSmall),
                                    if (i.isTailscale) ...[
                                      const SizedBox(width: 8),
                                      const Pill(label: 'Tailscale', color: AppColors.teal, compact: true),
                                    ],
                                    if (i.isVirtual && i.name != 'lo') ...[
                                      const SizedBox(width: 8),
                                      const Pill(label: 'Virtual', color: AppColors.neutral, compact: true),
                                    ],
                                  ],
                                ),
                                if (i.addresses.isNotEmpty)
                                  SelectableText(i.addresses.join('  '), style: monoStyle(context, size: 11, color: theme.colorScheme.onSurfaceVariant)),
                                Text(
                                  'Total received ${Fmt.bytes(i.rxTotal)} · sent ${Fmt.bytes(i.txTotal)}',
                                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '↓ ${Fmt.rate(i.rxBps)}\n↑ ${Fmt.rate(i.txBps)}',
                            textAlign: TextAlign.right,
                            style: theme.textTheme.bodySmall?.copyWith(fontFeatures: tabularFigures),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
