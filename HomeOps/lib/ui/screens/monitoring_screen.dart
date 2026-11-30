import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/metrics.dart';
import '../../models/server.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';

enum _Range {
  h1('1 h', Duration(hours: 1)),
  h6('6 h', Duration(hours: 6)),
  h24('24 h', Duration(hours: 24)),
  d7('7 d', Duration(days: 7)),
  d30('30 d', Duration(days: 30));

  const _Range(this.label, this.duration);
  final String label;
  final Duration duration;
}

class MonitoringScreen extends ConsumerStatefulWidget {
  const MonitoringScreen({super.key});

  @override
  ConsumerState<MonitoringScreen> createState() => _MonitoringScreenState();
}

class _MonitoringScreenState extends ConsumerState<MonitoringScreen> {
  _Range _range = _Range.h6;
  bool _compare = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final servers = ref.watch(serversProvider).value ?? const [];
    final server = resolveSelectedServer(ref, servers);
    final settings = ref.watch(settingsProvider);
    return PageScaffold(
      scrollUnderBar: true,
      title: 'Monitoring',
      subtitle: 'History stored on this device · sample every ${settings.historyIntervalSec}s · kept ${settings.historyRetentionDays} d',
      actions: [
        if (!_compare && servers.isNotEmpty) ServerPicker(servers: servers, selected: server),
      ],
      body: servers.isEmpty
          ? const EmptyState(icon: Icons.monitor_heart_outlined, title: 'No servers', message: 'Add a server to collect history.')
          : ListView(
              padding: pagePadding(context),
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SegmentedButton<_Range>(
                      segments: [for (final r in _Range.values) ButtonSegment(value: r, label: Text(r.label))],
                      selected: {_range},
                      onSelectionChanged: (s) => setState(() => _range = s.first),
                    ),
                    FilterChip(
                      label: const Text('Compare all servers'),
                      avatar: const Icon(Icons.stacked_line_chart, size: 16),
                      selected: _compare,
                      onSelected: (v) => setState(() => _compare = v),
                    ),
                    IconButton(tooltip: 'Reload', onPressed: () => setState(() {}), icon: const Icon(Icons.refresh)),
                  ],
                ),
                const SizedBox(height: 14),
                if (_compare) _CompareCharts(servers: servers, range: _range.duration) else if (server != null) _ServerCharts(server: server, range: _range.duration),
              ],
            ),
    );
  }
}

class _ServerCharts extends ConsumerWidget {
  const _ServerCharts({required this.server, required this.range});
  final ServerConfig server;
  final Duration range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final to = DateTime.now();
    final from = to.subtract(range);
    final samples = services.metricsRepo.range(server.id, from, to, maxPoints: 360);
    if (samples.isEmpty) {
      return EmptyState(
        icon: Icons.query_stats,
        title: 'No history for this period',
        message: server.monitoringEnabled
            ? 'Samples are stored while ${server.name} is reachable. Check back later.'
            : 'Monitoring is paused for ${server.name}.',
      );
    }
    List<(DateTime, double?)> pts(double? Function(MetricSample s) f) => [for (final s in samples) (s.time, f(s))];
    double? avg(Iterable<double?> v) {
      final l = v.whereType<double>().toList();
      return l.isEmpty ? null : l.reduce((a, b) => a + b) / l.length;
    }

    double? peak(Iterable<double?> v) {
      final l = v.whereType<double>().toList();
      return l.isEmpty ? null : l.reduce((a, b) => a > b ? a : b);
    }

    final hasTemp = samples.any((s) => s.cpuTemp != null);
    final cards = <Widget>[
      ChartCard(
        title: 'CPU usage',
        icon: Icons.memory,
        color: AppColors.cpu,
        value: 'avg ${Fmt.percent(avg(samples.map((s) => s.cpu)))} · peak ${Fmt.percent(peak(samples.map((s) => s.cpu)))}',
        chart: TimeSeriesChart(from: from, to: to, maxY: 100, formatValue: (v) => '${v.round()}%', series: [
          ChartSeries(label: 'CPU', color: AppColors.cpu, points: pts((s) => s.cpu)),
        ]),
      ),
      ChartCard(
        title: 'Memory usage',
        icon: Icons.developer_board,
        color: AppColors.memory,
        value: 'avg ${Fmt.percent(avg(samples.map((s) => s.memPercent)))}',
        chart: TimeSeriesChart(from: from, to: to, maxY: 100, formatValue: (v) => '${v.round()}%', series: [
          ChartSeries(label: 'RAM', color: AppColors.memory, points: pts((s) => s.memPercent)),
        ]),
      ),
      ChartCard(
        title: 'Load average (1 min)',
        icon: Icons.speed,
        color: AppColors.info,
        value: 'peak ${Fmt.number(peak(samples.map((s) => s.load1)))}',
        chart: TimeSeriesChart(from: from, to: to, formatValue: (v) => v.toStringAsFixed(1), series: [
          ChartSeries(label: 'Load', color: AppColors.info, points: pts((s) => s.load1)),
        ]),
      ),
      ChartCard(
        title: 'Network',
        icon: Icons.swap_vert,
        color: AppColors.rx,
        value: 'peak ↓ ${Fmt.rate(peak(samples.map((s) => s.rxBps)))}',
        chart: TimeSeriesChart(from: from, to: to, formatValue: (v) => Fmt.rate(v), series: [
          ChartSeries(label: 'Download', color: AppColors.rx, points: pts((s) => s.rxBps)),
          ChartSeries(label: 'Upload', color: AppColors.tx, points: pts((s) => s.txBps)),
        ]),
      ),
      ChartCard(
        title: 'Disk I/O',
        icon: Icons.sd_storage_outlined,
        color: AppColors.diskRead,
        chart: TimeSeriesChart(from: from, to: to, formatValue: (v) => Fmt.rate(v), series: [
          ChartSeries(label: 'Read', color: AppColors.diskRead, points: pts((s) => s.readBps)),
          ChartSeries(label: 'Write', color: AppColors.diskWrite, points: pts((s) => s.writeBps)),
        ]),
      ),
      ChartCard(
        title: 'Fullest filesystem',
        icon: Icons.storage,
        color: AppColors.teal,
        value: Fmt.percent(samples.last.diskPercent),
        chart: TimeSeriesChart(from: from, to: to, maxY: 100, formatValue: (v) => '${v.round()}%', series: [
          ChartSeries(label: 'Disk', color: AppColors.teal, points: pts((s) => s.diskPercent)),
        ]),
      ),
      if (hasTemp)
        ChartCard(
          title: 'CPU temperature',
          icon: Icons.thermostat,
          color: AppColors.temp,
          value: 'peak ${Fmt.celsius(peak(samples.map((s) => s.cpuTemp)))}',
          chart: TimeSeriesChart(from: from, to: to, formatValue: (v) => '${v.round()}°', series: [
            ChartSeries(label: 'Temp', color: AppColors.temp, points: pts((s) => s.cpuTemp)),
          ]),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${samples.length} points · ${Fmt.dateTimeShort(samples.first.time)} – ${Fmt.dateTimeShort(samples.last.time)}',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 10),
        ResponsiveGrid(minItemWidth: 460, children: cards),
      ],
    );
  }
}

class _CompareCharts extends ConsumerWidget {
  const _CompareCharts({required this.servers, required this.range});
  final List<ServerConfig> servers;
  final Duration range;

  static const _palette = [AppColors.primary, AppColors.teal, AppColors.violet, AppColors.amber, AppColors.swap, AppColors.info, AppColors.success, AppColors.temp];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final to = DateTime.now();
    final from = to.subtract(range);
    final data = {for (final s in servers) s: services.metricsRepo.range(s.id, from, to, maxPoints: 240)};
    if (data.values.every((l) => l.isEmpty)) {
      return const EmptyState(icon: Icons.query_stats, title: 'No history for this period');
    }
    ChartSeries series(int i, ServerConfig s, double? Function(MetricSample) f) => ChartSeries(
          label: s.name,
          color: _palette[i % _palette.length],
          points: [for (final m in data[s]!) (m.time, f(m))],
        );
    final list = servers.toList();
    return ResponsiveGrid(
      minItemWidth: 460,
      children: [
        ChartCard(
          title: 'CPU usage by server',
          icon: Icons.memory,
          chart: TimeSeriesChart(from: from, to: to, maxY: 100, formatValue: (v) => '${v.round()}%', series: [
            for (var i = 0; i < list.length; i++) series(i, list[i], (m) => m.cpu),
          ]),
        ),
        ChartCard(
          title: 'Memory usage by server',
          icon: Icons.developer_board,
          chart: TimeSeriesChart(from: from, to: to, maxY: 100, formatValue: (v) => '${v.round()}%', series: [
            for (var i = 0; i < list.length; i++) series(i, list[i], (m) => m.memPercent),
          ]),
        ),
        ChartCard(
          title: 'Download by server',
          icon: Icons.south,
          chart: TimeSeriesChart(from: from, to: to, formatValue: (v) => Fmt.rate(v), series: [
            for (var i = 0; i < list.length; i++) series(i, list[i], (m) => m.rxBps),
          ]),
        ),
        ChartCard(
          title: 'Fullest filesystem by server',
          icon: Icons.storage,
          chart: TimeSeriesChart(from: from, to: to, maxY: 100, formatValue: (v) => '${v.round()}%', series: [
            for (var i = 0; i < list.length; i++) series(i, list[i], (m) => m.diskPercent),
          ]),
        ),
      ],
    );
  }
}
