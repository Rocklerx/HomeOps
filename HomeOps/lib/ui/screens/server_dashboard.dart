import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/connection.dart';
import '../../models/metrics.dart';
import '../../models/server.dart';
import '../../services/monitoring/disk_meters.dart';
import '../../services/monitoring/monitor_service.dart';
import '../../services/storage/drive_service.dart';
import '../neon/neon.dart';
import '../widgets/common.dart';
import '../widgets/drive_actions.dart';

/// Neon dashboard of one server: LED meters, CPU and memory scopes, small
/// metric panels and the per-thread grid. Values that were not measured
/// stay dark / show "Unavailable".
class ServerDashboard extends StatelessWidget {
  const ServerDashboard({super.key, required this.server, required this.state, required this.info, required this.recent});

  final ServerConfig server;
  final MonitorState state;
  final ConnectionInfo info;
  final List<ServerMetrics> recent;

  static const _window = 120;

  @override
  Widget build(BuildContext context) {
    final m = state.metrics!;
    final st = state.staticInfo;
    final samples = recent.length > _window ? recent.sublist(recent.length - _window) : recent;
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 1100;
    final threads = st?.cpuThreads ?? (m.perCorePercent.isEmpty ? null : m.perCorePercent.length);
    final temp = m.cpuTemperature;
    final loadPct = (m.load1 == null || threads == null || threads == 0) ? null : (m.load1! / threads).clamp(0.0, 1.0);

    // External drives with their own meter (at most two in the meter row).
    final extDisks = diskMetersFor(server, m);
    final rowDisks = extDisks.take(2).toList();
    final ledWidth = rowDisks.isEmpty ? 34.0 : 28.0;
    final meters = NeonCard(
      color: Neon.cpu,
      tint: 0.04,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      child: SizedBox(
        // Same height as the CPU panel next to it on wide screens.
        height: wide ? 315 : 210,
        child: Row(
          children: [
            for (final c in [
              LedColumn(label: 'CPU', value: _f(m.cpuPercent), text: Fmt.percent(m.cpuPercent, decimals: 1), color: Neon.cpu, width: ledWidth),
              LedColumn(label: 'MEM', value: _f(m.memPercent), text: Fmt.percent(m.memPercent, decimals: 1), color: Neon.memory, width: ledWidth),
              LedColumn(label: 'DISK', value: _f(m.primaryDisk?.percent), text: Fmt.percent(m.primaryDisk?.percent), color: Neon.disk, width: ledWidth),
              for (final d in rowDisks)
                LedColumn(
                  label: d.shortLabel,
                  value: d.connected ? _f(d.usage!.percent) : null,
                  text: d.connected ? Fmt.percent(d.usage!.percent) : (d.measured ? 'Not connected' : Fmt.unknown),
                  color: Neon.cyan,
                  width: ledWidth,
                ),
              LedColumn(
                label: 'TEMP',
                value: temp == null ? null : (temp / 110).clamp(0.0, 1.0),
                text: temp == null ? 'n/a' : Fmt.celsius(temp),
                color: Neon.load,
                width: ledWidth,
              ),
              LedColumn(label: 'LOAD', value: loadPct, text: Fmt.number(m.load1), color: Neon.network, width: ledWidth),
            ])
              Expanded(child: Padding(padding: EdgeInsets.symmetric(horizontal: rowDisks.isEmpty ? 3 : 2), child: c)),
          ],
        ),
      ),
    );

    final cpuSeries = [
      ScopeSeries(color: Neon.cpu, values: [for (final s in samples) s.cpuPercent], fill: true, label: 'Utilization'),
      if (temp != null)
        ScopeSeries(color: Neon.thermal, values: [for (final s in samples) s.cpuTemperature], max: 110, label: 'Temperature'),
    ];
    final cpu = NeonCard(
      title: 'CPU Overview',
      metric: true,
      icon: Icons.memory,
      color: Neon.cpu,
      value: Fmt.percent(m.cpuPercent, decimals: 1),
      titleSize: 17,
      tint: 0.03,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NeonLegend(items: [
            ('Utilization', Neon.cpu),
            if (temp != null) ('Temperature', Neon.thermal),
          ]),
          const SizedBox(height: 8),
          _Scope(
            height: wide ? 236 : 170,
            samples: samples.length,
            graph: ScopeGraph(
              color: Neon.cpu,
              maxY: 100,
              capacity: _window,
              leftLabels: const ['100%', '50%', '0%'],
              rightLabels: temp == null ? null : const ['110°', '55°', '0°'],
              series: cpuSeries,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text(threads == null ? 'Processors unknown' : '$threads logical processors', style: Neon.muted(context))),
              Flexible(child: Text(st?.cpuModel ?? '', style: Neon.muted(context), overflow: TextOverflow.ellipsis, textAlign: TextAlign.end)),
            ],
          ),
        ],
      ),
    );

    final swapOn = (m.swapTotal ?? 0) > 0;
    final memory = NeonCard(
      title: width >= 600 ? 'Memory Utilization' : 'Memory',
      metric: true,
      icon: Icons.developer_board,
      color: Neon.memory,
      value: '${Fmt.bytes(m.memUsed)} / ${Fmt.bytes(m.memTotal)}',
      valueColor: Theme.of(context).colorScheme.onSurface,
      titleSize: 16,
      tint: 0.035,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: wide ? 150 : 120,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Column(
                  children: [
                    Expanded(child: LedMeter(value: _f(m.memPercent), color: Neon.memory, vertical: true, segments: 14, thickness: 44)),
                    const SizedBox(height: 4),
                    Text(Fmt.percent(m.memPercent, decimals: 1), style: Neon.value(context, size: 12, color: Neon.memory, weight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _Scope(
                    samples: samples.length,
                    graph: ScopeGraph(
                      color: Neon.memory,
                      maxY: 100,
                      capacity: _window,
                      leftLabels: [Fmt.bytes(m.memTotal), '', '0'],
                      series: [
                        ScopeSeries(color: Neon.memory, values: [for (final s in samples) s.memPercent], fill: true),
                        if (swapOn) ScopeSeries(color: Neon.swap, values: [for (final s in samples) s.swapPercent], strokeWidth: 1.2),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 24,
            runSpacing: 4,
            children: [
              Text('Available ${Fmt.bytes(m.memAvailable)}', style: Neon.muted(context)),
              Text(swapOn ? 'Swap ${Fmt.bytes(m.swapUsed)} of ${Fmt.bytes(m.swapTotal)}' : 'No swap', style: Neon.muted(context)),
            ],
          ),
        ],
      ),
    );

    final peak = samples.fold<double>(0, (a, s) => math.max(a, math.max(s.rxBps ?? 0, s.txBps ?? 0)));
    final netScale = math.max(peak, 1024 * 1024.0);
    final disk = m.primaryDisk;
    final small = [
      _SmallPanel(
        title: 'Disks',
        icon: Icons.storage,
        color: Neon.disk,
        value: disk == null ? Fmt.unknown : Fmt.percent(disk.percent, decimals: 1),
        subtitle: m.diskIo.isEmpty ? 'Read/write counters unavailable' : 'R: ${Fmt.rate(m.diskReadBps)}   W: ${Fmt.rate(m.diskWriteBps)}',
        meter: _f(disk?.percent),
        heat: true,
      ),
      for (final d in extDisks)
        _SmallPanel(
          title: d.label,
          icon: Icons.usb,
          color: Neon.cyan,
          value: d.connected ? Fmt.percent(d.usage!.percent, decimals: 1) : (d.measured ? 'Not connected' : Fmt.unknown),
          subtitle: d.connected
              ? '${Fmt.bytes(d.usage!.used)} of ${Fmt.bytes(d.usage!.total)} · ${Fmt.bytes(d.usage!.available)} free · ${d.mount}'
              : (d.measured ? '${d.mount} is not mounted' : 'No disk data yet'),
          meter: d.connected ? _f(d.usage!.percent) : null,
          heat: true,
          // 1.5.0: mount it from here (and check, "why", safe unmount).
          footer: d.measured && info.status == ConnectionStatus.connected && DriveService.validMount(d.mount)
              ? DriveActions(key: ValueKey('drive-${server.id}-${d.mount}'), server: server, mount: d.mount, mounted: d.connected)
              : null,
        ),
      _SmallPanel(
        title: 'Network',
        icon: Icons.public,
        color: Neon.network,
        value: Fmt.rate(m.rxBps),
        subtitle: 'R: ${Fmt.rate(m.rxBps)}   S: ${Fmt.rate(m.txBps)}',
        meter: m.rxBps == null ? null : (m.rxBps! / netScale).clamp(0.0, 1.0),
      ),
      _SmallPanel(
        title: 'Thermals',
        icon: Icons.thermostat,
        color: Neon.thermal,
        value: temp == null ? 'Unavailable' : Fmt.celsius(temp),
        subtitle: temp == null ? 'No sensor exposed by the kernel' : '${m.temperatures.length} sensor(s)',
        meter: temp == null ? null : (temp / 110).clamp(0.0, 1.0),
      ),
      _SmallPanel(
        title: 'Load',
        icon: Icons.speed,
        color: Neon.load,
        value: Fmt.number(m.load1),
        subtitle: '5m ${Fmt.number(m.load5)} · 15m ${Fmt.number(m.load15)}',
        meter: loadPct,
      ),
      _SmallPanel(
        title: 'Uptime',
        icon: Icons.timer_outlined,
        color: Neon.cyan,
        value: Fmt.uptime(m.uptimeSeconds),
        subtitle: m.processCount == null ? 'Processes unknown' : '${m.processCount} processes',
        showMeter: false,
      ),
      if (swapOn)
        _SmallPanel(
          title: 'Swap',
          icon: Icons.swap_horiz,
          color: Neon.swap,
          value: Fmt.percent(m.swapPercent, decimals: 1),
          subtitle: '${Fmt.bytes(m.swapUsed)} of ${Fmt.bytes(m.swapTotal)}',
          meter: _f(m.swapPercent),
          heat: true,
        ),
    ];

    final cores = m.perCorePercent.length;
    final coreGrid = cores == 0
        ? null
        : NeonCard(
            title: 'Logical processors',
            metric: true,
            icon: Icons.grid_view,
            color: Neon.cpu,
            value: Fmt.percent(m.cpuPercent, decimals: 1),
            valueColor: Neon.cyan,
            subtitle: '% utilization by logical processor · scrolling history',
            titleSize: 15,
            tint: 0.02,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, c) => LedMeter(
                    value: _f(m.cpuPercent),
                    colors: Neon.heat,
                    segments: (c.maxWidth / 22).round().clamp(10, 40),
                    thickness: 22,
                    semanticLabel: 'CPU',
                  ),
                ),
                const SizedBox(height: 10),
                LayoutBuilder(builder: (context, c) {
                  final perRow = math.max(2, (c.maxWidth / 128).floor());
                  final tileW = (c.maxWidth - (perRow - 1) * 6) / perRow;
                  return Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (var i = 0; i < cores; i++)
                        SizedBox(
                          width: tileW,
                          height: 66,
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: ScopeGraph(
                                  color: Neon.cpu,
                                  maxY: 100,
                                  capacity: _window,
                                  gridDivisions: 2,
                                  series: [
                                    ScopeSeries(
                                      color: Neon.cpu,
                                      heatColored: true,
                                      strokeWidth: 1.3,
                                      values: [for (final s in samples) i < s.perCorePercent.length ? s.perCorePercent[i] : null],
                                    ),
                                  ],
                                ),
                              ),
                              Positioned(
                                left: 5,
                                top: 3,
                                child: Text('CPU $i  ${Fmt.percent(m.perCorePercent[i])}',
                                    style: TextStyle(fontSize: 9.5, color: Colors.white.withValues(alpha: 0.75), fontFeatures: const [FontFeature.tabularFigures()])),
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                }),
              ],
            ),
          );

    final system = NeonCard(
      title: 'System',
      icon: Icons.info_outline,
      color: Neon.cyan,
      titleSize: 15,
      tint: 0.02,
      child: InfoTable(rows: [
        ('Host name', st?.hostname),
        ('Operating system', st?.osName),
        ('Kernel', st?.kernel),
        ('Architecture', st?.architecture),
        ('CPU', st?.cpuModel),
        ('Booted', st?.bootTime == null ? null : Fmt.dateTime(st!.bootTime)),
        ('Tailscale IPs', st == null || st.tailscaleIps.isEmpty ? 'Not detected' : st.tailscaleIps.join(', ')),
        ('SSH server', info.serverVersion),
        ('Connected via', info.address == null ? null : '${info.address}:${server.port}'),
        ('Last update', Fmt.dateTime(state.lastUpdated)),
      ]),
    );

    const gap = SizedBox(height: 12, width: 12);
    final side = width >= 700 ? 20.0 : 12.0;
    // The bottom also clears the phone's floating glass bar.
    final pad = EdgeInsets.fromLTRB(side, 14, side, 14 + MediaQuery.paddingOf(context).bottom);
    return ListView(
      padding: pad,
      children: [
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [SizedBox(width: 300, child: meters), gap, Expanded(child: cpu)],
          )
        else ...[meters, gap, cpu],
        gap,
        memory,
        gap,
        ResponsiveGrid(minItemWidth: 250, children: small),
        if (coreGrid != null) ...[gap, coreGrid],
        gap,
        system,
      ],
    );
  }

  static double? _f(double? percent) => percent == null ? null : (percent / 100).clamp(0.0, 1.0);
}

/// A scope graph with a "collecting" hint until there are two samples.
class _Scope extends StatelessWidget {
  const _Scope({required this.graph, required this.samples, this.height});
  final Widget graph;
  final int samples;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          Positioned.fill(child: graph),
          if (samples < 2)
            Center(child: Text('Collecting live samples…', style: Neon.muted(context))),
        ],
      ),
    );
  }
}

/// Small metric panel: title, big value, subtitle and an LED strip.
class _SmallPanel extends StatelessWidget {
  const _SmallPanel({
    required this.title,
    required this.icon,
    required this.color,
    required this.value,
    required this.subtitle,
    this.meter,
    this.heat = false,
    this.showMeter = true,
    this.footer,
  });

  final String title;
  final IconData icon;
  final Color color;
  final String value;
  final String subtitle;
  final double? meter;
  final bool heat;

  /// False for values without a scale (uptime).
  final bool showMeter;

  /// Below the meter (the drive buttons of an external disk).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final meterView = !showMeter
        ? const SizedBox(height: 22)
        : LayoutBuilder(
            builder: (context, c) => LedMeter(
              value: meter,
              color: color,
              colors: heat ? Neon.heat : null,
              segments: (c.maxWidth / 13).round().clamp(8, 36),
              thickness: 22,
              semanticLabel: title,
            ),
          );
    return NeonCard(
      title: title,
      metric: true,
      icon: icon,
      color: color,
      value: value,
      subtitle: subtitle,
      titleSize: 15,
      child: footer == null ? meterView : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [meterView, const SizedBox(height: 8), footer!]),
    );
  }
}
