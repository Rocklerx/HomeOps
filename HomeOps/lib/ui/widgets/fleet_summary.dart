import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../services/app_services.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../theme.dart';

/// Totals over all servers (cached data counts, so the start is instant).
class FleetStats {
  FleetStats._(this.servers);
  final List<ServerConfig> servers;
  final online = <ServerConfig>[];
  final offline = <ServerConfig>[];
  double cpuSum = 0;
  int cpuN = 0;
  int memUsed = 0, memTotal = 0, diskUsed = 0, diskTotal = 0;
  double rx = 0, tx = 0;
  DateTime? newest;
  int running = 0, containers = 0, unhealthy = 0, failed = 0;

  static FleetStats of(AppServices services, List<ServerConfig> servers) {
    final f = FleetStats._(servers);
    ConnectionStatus st(ServerConfig s) => services.connections.info(s.id).status;
    for (final s in servers) {
      if (st(s) == ConnectionStatus.connected) f.online.add(s);
      if (st(s) == ConnectionStatus.unreachable || st(s) == ConnectionStatus.failed) f.offline.add(s);
    }
    for (final s in servers) {
      final mon = services.monitor.current(s.id);
      final m = mon.metrics;
      if (m == null) continue;
      if (mon.lastUpdated != null && (f.newest == null || mon.lastUpdated!.isAfter(f.newest!))) f.newest = mon.lastUpdated;
      if (!f.online.contains(s)) continue;
      if (m.cpuPercent != null) {
        f.cpuSum += m.cpuPercent!;
        f.cpuN++;
      }
      f.memUsed += m.memUsed ?? 0;
      f.memTotal += m.memTotal ?? 0;
      f.diskUsed += m.diskUsed;
      f.diskTotal += m.diskTotal;
      f.rx += m.rxBps ?? 0;
      f.tx += m.txBps ?? 0;
    }
    for (final s in servers) {
      final d = services.docker.current(s.id);
      if (d != null) {
        f.running += d.running;
        f.containers += d.containers.length;
        f.unhealthy += d.unhealthy;
      }
      final sd = services.systemd.current(s.id);
      if (sd != null && sd.available) f.failed += sd.failed;
    }
    return f;
  }

  String get containersText => containers == 0 ? Fmt.unknown : '$running running of $containers${unhealthy > 0 ? ' · $unhealthy unhealthy' : ''}';
  String get servicesText => failed > 0 ? '$failed failed' : 'No failed services';
}

/// LED meters for all servers together (CPU, memory, disk), network,
/// containers and services. On the Servers page since 1.4.0 (it was on the
/// start page).
class FleetMetersCard extends ConsumerWidget {
  const FleetMetersCard({super.key, required this.servers});
  final List<ServerConfig> servers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(liveTickProvider);
    final f = FleetStats.of(ref.watch(servicesProvider), servers);
    final shell = ShellController.maybeOf(context);
    return NeonCard(
      title: 'All servers',
      metric: true,
      icon: Icons.speed,
      color: Neon.cpu,
      tint: 0.03,
      value: '${f.online.length}/${servers.length} online',
      valueColor: f.offline.isEmpty ? Neon.cpu : Neon.thermal,
      titleSize: 15,
      child: SizedBox(
        height: 168,
        child: Row(
          children: [
            SizedBox(
              width: 50,
              child: LedColumn(label: 'CPU', value: f.cpuN == 0 ? null : f.cpuSum / f.cpuN / 100, text: f.cpuN == 0 ? Fmt.unknown : Fmt.percent(f.cpuSum / f.cpuN, decimals: 1), color: Neon.cpu, segments: 14),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 50,
              child: LedColumn(label: 'MEM', value: f.memTotal == 0 ? null : f.memUsed / f.memTotal, text: f.memTotal == 0 ? Fmt.unknown : Fmt.percent(f.memUsed * 100 / f.memTotal, decimals: 1), color: Neon.memory, segments: 14),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 50,
              child: LedColumn(label: 'DISK', value: f.diskTotal == 0 ? null : f.diskUsed / f.diskTotal, text: f.diskTotal == 0 ? Fmt.unknown : Fmt.percent(f.diskUsed * 100 / f.diskTotal), color: Neon.disk, segments: 14),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NeonStat(label: 'Network', value: f.online.isEmpty ? Fmt.unknown : '↓ ${Fmt.rate(f.rx)}  ↑ ${Fmt.rate(f.tx)}', color: Neon.network),
                  InkWell(
                    onTap: shell == null ? null : () => shell.select(AppSection.docker),
                    child: NeonStat(label: 'Containers', value: f.containersText, color: f.unhealthy > 0 ? Neon.thermal : Neon.cyan),
                  ),
                  InkWell(
                    onTap: shell == null ? null : () => shell.select(AppSection.services),
                    child: NeonStat(label: 'Services', value: f.servicesText, color: f.failed > 0 ? Neon.danger : Neon.cpu),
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

/// Start page (1.4.0): one short line per server. Tapping the card opens
/// the Servers page (with the meters); tapping a server opens that server.
class ServersSummaryCard extends ConsumerWidget {
  const ServersSummaryCard({super.key, required this.servers});
  final List<ServerConfig> servers;

  /// Servers listed before "+ n more".
  static const maxLines = 6;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(liveTickProvider);
    final services = ref.watch(servicesProvider);
    final f = FleetStats.of(services, servers);
    final shell = ShellController.maybeOf(context);
    final theme = Theme.of(context);
    final color = f.offline.isEmpty ? Neon.cpu : Neon.thermal;
    return Semantics(
      container: true,
      child: NeonCard(
        title: 'Servers',
        icon: Icons.dns_outlined,
        color: color,
        tint: 0.03,
        titleSize: 15,
        value: '${f.online.length}/${servers.length} online',
        valueColor: color,
        onTap: shell == null ? null : () => shell.select(AppSection.servers),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final s in servers.take(maxLines)) _ServerLine(server: s, services: services),
          if (servers.length > maxLines)
            Padding(padding: const EdgeInsets.only(top: 2), child: Text('+ ${servers.length - maxLines} more', style: Neon.muted(context, size: 12.5))),
          const SizedBox(height: 2),
          Row(children: [
            Expanded(
              child: Text(
                [if (f.containers > 0) 'Containers ${f.containersText}', f.servicesText].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(color: f.unhealthy > 0 || f.failed > 0 ? Neon.thermal : theme.colorScheme.onSurfaceVariant),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            // Its own button (also for screen readers): the Servers page with
            // the meters.
            TextButton(
              onPressed: shell == null ? null : () => shell.select(AppSection.servers),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.only(left: 10, right: 2)),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [Text('Meters'), Icon(Icons.chevron_right, size: 18)]),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _ServerLine extends StatelessWidget {
  const _ServerLine({required this.server, required this.services});
  final ServerConfig server;
  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = services.connections.info(server.id);
    final mon = services.monitor.current(server.id);
    final m = mon.metrics;
    final online = info.status.isOnline;
    final (dot, word) = switch (info.status) {
      ConnectionStatus.connected => (Neon.cpu, 'online'),
      ConnectionStatus.connecting => (Neon.cyan, 'connecting'),
      ConnectionStatus.disconnected => (Neon.cyan, 'not connected'),
      ConnectionStatus.unreachable => (Neon.danger, 'offline'),
      ConnectionStatus.failed => (Neon.thermal, 'failed'),
      ConnectionStatus.hostKeyUnknown => (Neon.thermal, 'host key to check'),
      ConnectionStatus.hostKeyChanged => (Neon.danger, 'host key changed'),
      ConnectionStatus.authFailed => (Neon.danger, 'login refused'),
    };
    final temp = m?.cpuTemperature;
    final measured = online && m != null;
    final detail = measured
        ? [
            'CPU ${Fmt.percent(m.cpuPercent)}',
            'RAM ${Fmt.percent(m.memPercent)}',
            if (m.maxDiskPercent != null) 'disk ${Fmt.percent(m.maxDiskPercent)}',
            if (temp != null) Fmt.celsius(temp),
          ].join(' · ')
        : [word, if (!online && info.lastSuccess != null) 'last seen ${Fmt.relative(info.lastSuccess)}'].join(' · ');
    final shell = ShellController.maybeOf(context);
    final name = Row(children: [
      // Status in words too, not only by colour.
      Icon(online ? Icons.circle : Icons.circle_outlined, size: 10, color: dot),
      const SizedBox(width: 8),
      Flexible(child: Text(server.name, style: const TextStyle(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis)),
      if (!measured) ...[
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            detail,
            style: theme.textTheme.bodySmall?.copyWith(color: online ? theme.colorScheme.onSurfaceVariant : dot, fontFeatures: tabularFigures),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ]);
    // 1.5.0: small LED meters instead of bare numbers (the owner: "a little
    // bit more graphical"); the numbers stay next to them.
    final meters = !measured
        ? null
        : [
            _MiniMeter(label: 'CPU', value: m.cpuPercent == null ? null : m.cpuPercent! / 100, text: Fmt.percent(m.cpuPercent)),
            _MiniMeter(label: 'RAM', value: m.memPercent == null ? null : m.memPercent! / 100, text: Fmt.percent(m.memPercent)),
            _MiniMeter(label: 'DISK', value: m.maxDiskPercent == null ? null : m.maxDiskPercent! / 100, text: Fmt.percent(m.maxDiskPercent)),
            _MiniMeter(label: 'TEMP', value: temp == null ? null : temp / 100, text: temp == null ? 'n/a' : '${temp.round()}°'),
          ];
    // One button per server for screen readers (not merged into the card).
    return Semantics(
      container: true,
      button: true,
      label: '${server.name}, $word${measured ? ', $detail' : ''}',
      excludeSemantics: true,
      onTap: shell == null ? null : () => shell.openServer(server.id),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: shell == null ? null : () => shell.openServer(server.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: meters == null
              ? name
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  name,
                  const SizedBox(height: 4),
                  LayoutBuilder(builder: (context, c) {
                    // Four in a row when there is room, else two rows of two.
                    if (c.maxWidth >= 520) {
                      return Row(children: [
                        for (var i = 0; i < meters.length; i++) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: meters[i])],
                      ]);
                    }
                    return Column(children: [
                      Row(children: [Expanded(child: meters[0]), const SizedBox(width: 12), Expanded(child: meters[1])]),
                      const SizedBox(height: 3),
                      Row(children: [Expanded(child: meters[2]), const SizedBox(width: 12), Expanded(child: meters[3])]),
                    ]);
                  }),
                ]),
        ),
      ),
    );
  }
}

/// One small LED strip with its label and value (green -> yellow -> red);
/// dark segments and "n/a" when not measured.
class _MiniMeter extends StatelessWidget {
  const _MiniMeter({required this.label, required this.value, required this.text});
  final String label;
  final double? value;
  final String text;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(children: [
      SizedBox(width: 34, child: Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: muted))),
      Expanded(child: LedMeter(value: value, colors: Neon.heat, segments: 10, thickness: 10)),
      SizedBox(
        width: 40,
        child: Text(text, textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, fontFeatures: tabularFigures, color: value == null ? muted : null)),
      ),
    ]);
  }
}
