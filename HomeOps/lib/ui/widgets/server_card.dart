import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../services/monitoring/disk_meters.dart';
import '../../services/storage/drive_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../theme.dart';
import 'common.dart';
import 'drive_actions.dart';
import 'wol_dialogs.dart';

/// Compact live summary of a server.
class ServerCard extends ConsumerWidget {
  const ServerCard({super.key, required this.server, this.trailing});
  final ServerConfig server;

  /// Shown after the status, e.g. the server's actions menu.
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final theme = Theme.of(context);
    final settings = ref.watch(settingsProvider);
    final conn = services.connections.of(server);
    return ListenableBuilder(
      listenable: Listenable.merge([conn.info, services.monitor.stateOf(server.id), services.docker.stateOf(server.id)]),
      builder: (context, _) {
        final info = conn.info.value;
        final mon = services.monitor.current(server.id);
        final m = mon.metrics;
        final st = mon.staticInfo;
        final docker = services.docker.current(server.id);
        final stale = mon.isStale(Duration(seconds: settings.refreshIntervalSec));
        final all = services.monitor.recent(server.id);
        final recent = (all.length > 60 ? all.sublist(all.length - 60) : all).map((e) => e.cpuPercent ?? 0).toList();
        final dim = !info.status.isOnline && m != null;
        final accent = switch (info.status) {
          ConnectionStatus.connected => Neon.cpu,
          ConnectionStatus.connecting => Neon.cyan,
          ConnectionStatus.disconnected => Neon.cyan,
          ConnectionStatus.unreachable => Neon.danger,
          ConnectionStatus.hostKeyUnknown || ConnectionStatus.failed => Neon.thermal,
          ConnectionStatus.hostKeyChanged || ConnectionStatus.authFailed => Neon.danger,
        };
        return NeonCard(
          onTap: () => ShellController.of(context).openServer(server.id),
          color: accent,
          tint: 0.045,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(server.name, style: Neon.heading(context, size: 17), overflow: TextOverflow.ellipsis, maxLines: 1),
                        Text(
                          [st?.osName ?? server.displayAddress, if (m?.uptimeSeconds != null && !dim) 'up ${Fmt.uptime(m!.uptimeSeconds)}']
                              .join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusBadge(status: info.status),
                  ?trailing,
                ],
              ),
              if (!info.status.isOnline && info.status != ConnectionStatus.connecting && server.wolMac != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                    onPressed: () => showWakeDialog(context, server),
                    icon: const Icon(Icons.power_settings_new, size: 18),
                    label: const Text('Wake up'),
                  ),
                ),
              const SizedBox(height: 12),
              if (m == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    info.failure?.message ??
                        (info.status == ConnectionStatus.connecting ? 'Connecting…' : 'No data collected yet.'),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else
                Opacity(
                  opacity: dim ? 0.55 : 1,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      UsageBar(
                        percent: m.cpuPercent,
                        label: 'CPU${st?.cpuThreads != null ? ' · ${st!.cpuThreads} threads' : ''}',
                        trailing: '${Fmt.percent(m.cpuPercent)} · load ${Fmt.number(m.load1)}',
                      ),
                      const SizedBox(height: 8),
                      UsageBar(
                        percent: m.memPercent,
                        label: 'Memory',
                        trailing: '${Fmt.bytes(m.memUsed)} / ${Fmt.bytes(m.memTotal)}',
                      ),
                      const SizedBox(height: 8),
                      UsageBar(
                        percent: m.primaryDisk?.percent,
                        label: 'Disk ${m.primaryDisk?.mount ?? ''}',
                        trailing: m.primaryDisk == null
                            ? Fmt.unknown
                            : '${Fmt.bytes(m.primaryDisk!.used)} / ${Fmt.bytes(m.primaryDisk!.total)}',
                      ),
                      for (final d in diskMetersFor(server, m)) ...[
                        const SizedBox(height: 8),
                        UsageBar(
                          percent: d.connected ? d.usage!.percent : null,
                          label: d.label,
                          trailing: d.connected
                              ? '${Fmt.bytes(d.usage!.used)} / ${Fmt.bytes(d.usage!.total)}'
                              : (d.measured ? 'Not connected' : Fmt.unknown),
                        ),
                        // 1.5.0: mount it from here.
                        if (!d.connected && d.measured && info.status == ConnectionStatus.connected && DriveService.validMount(d.mount))
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                              onPressed: () => showDriveMountSheet(context, server, d.mount),
                              icon: const Icon(Icons.usb, size: 18),
                              label: Text('Mount ${d.label}'),
                            ),
                          ),
                      ],
                      const SizedBox(height: 10),
                      if (recent.length > 2) Sparkline(values: recent, maxValue: 100, height: 34, capacity: 60, color: Neon.cpu),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          _mini(context, Icons.south, Fmt.rate(m.rxBps), AppColors.rx, 'Download'),
                          _mini(context, Icons.north, Fmt.rate(m.txBps), AppColors.tx, 'Upload'),
                          if (m.cpuTemperature != null)
                            _mini(context, Icons.thermostat, Fmt.celsius(m.cpuTemperature), AppColors.temp, 'CPU temperature'),
                          if (docker != null && docker.containers.isNotEmpty)
                            _mini(context, Icons.view_in_ar, '${docker.running}/${docker.containers.length}',
                                docker.unhealthy > 0 ? AppColors.warning : AppColors.primary, 'Containers running'),
                        ],
                      ),
                    ],
                  ),
                ),
              if (stale && m != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.history, size: 13, color: theme.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'Last data ${Fmt.relative(mon.lastUpdated)}',
                        style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _mini(BuildContext context, IconData icon, String text, Color color, String tooltip) {
    return Tooltip(
      message: tooltip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 3),
          Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFeatures: tabularFigures)),
        ],
      ),
    );
  }
}
