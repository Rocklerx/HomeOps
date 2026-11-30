import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../neon/neon.dart';
import '../theme.dart';

class ChartSeries {
  const ChartSeries({required this.label, required this.color, required this.points});
  final String label;
  final Color color;

  /// (time, value) pairs; null values create a gap.
  final List<(DateTime, double?)> points;
}

/// Neon line graph over time: value labels on the left, times below, gaps
/// for missing data, and a read-out of the values under the finger or mouse.
class TimeSeriesChart extends StatefulWidget {
  const TimeSeriesChart({
    super.key,
    required this.series,
    required this.formatValue,
    this.minY = 0,
    this.maxY,
    this.height = 200,
    this.from,
    this.to,
    this.emptyMessage = 'No data for this period',
  });

  final List<ChartSeries> series;
  final String Function(double v) formatValue;
  final double minY;
  final double? maxY;
  final double height;
  final DateTime? from;
  final DateTime? to;
  final String emptyMessage;

  @override
  State<TimeSeriesChart> createState() => _TimeSeriesChartState();
}

class _TimeSeriesChartState extends State<TimeSeriesChart> {
  double? _cursor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = widget.series.expand((s) => s.points).where((p) => p.$2 != null).toList();
    if (all.length < 2) {
      return SizedBox(
        height: widget.height,
        child: Center(child: Text(widget.emptyMessage, style: Neon.muted(context), textAlign: TextAlign.center)),
      );
    }
    final start = widget.from ?? all.map((p) => p.$1).reduce((a, b) => a.isBefore(b) ? a : b);
    var end = widget.to ?? all.map((p) => p.$1).reduce((a, b) => a.isAfter(b) ? a : b);
    if (!end.isAfter(start)) end = start.add(const Duration(seconds: 1));
    final dataMax = all.map((p) => p.$2!).reduce(math.max);
    final top = widget.maxY ?? (dataMax <= widget.minY ? widget.minY + 1 : widget.minY + (dataMax - widget.minY) * 1.15);
    final span = end.difference(start);
    final showDate = span > const Duration(hours: 20);
    final gridColor = widget.series.first.color;

    List<(String, Color)>? readout;
    if (_cursor != null) {
      final t = start.add(Duration(milliseconds: (span.inMilliseconds * _cursor!).round()));
      readout = [(showDate ? Fmt.dateTimeShort(t) : Fmt.time(t), Colors.white)];
      for (final s in widget.series) {
        (DateTime, double?)? best;
        var bestD = 1 << 62;
        for (final p in s.points) {
          final d = (p.$1.difference(t).inMilliseconds).abs();
          if (d < bestD) {
            bestD = d;
            best = p;
          }
        }
        final v = best?.$2;
        readout.add(('${s.label}: ${v == null ? Fmt.unknown : widget.formatValue(v)}', s.color));
      }
    }

    final labelStyle = TextStyle(fontSize: 10.5, color: theme.colorScheme.onSurfaceVariant, fontFeatures: tabularFigures);
    String timeLabel(double f) {
      final t = start.add(Duration(milliseconds: (span.inMilliseconds * f).round()));
      return showDate ? Fmt.dayHourMinute(t) : Fmt.hourMinute(t);
    }

    void setCursor(Offset local, double width) {
      if (width <= 0) return;
      setState(() => _cursor = (local.dx / width).clamp(0.0, 1.0));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.series.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: NeonLegend(items: [for (final s in widget.series) (s.label, s.color)]),
          ),
        SizedBox(
          height: widget.height,
          child: LayoutBuilder(
            builder: (context, c) => MouseRegion(
              onHover: (e) => setCursor(e.localPosition, c.maxWidth),
              onExit: (_) => setState(() => _cursor = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => setCursor(d.localPosition, c.maxWidth),
                onHorizontalDragUpdate: (d) => setCursor(d.localPosition, c.maxWidth),
                onHorizontalDragEnd: (_) => setState(() => _cursor = null),
                onTapUp: (_) => Future<void>.delayed(const Duration(seconds: 2), () {
                  if (mounted) setState(() => _cursor = null);
                }),
                child: ScopeGraph(
                  color: gridColor,
                  from: start,
                  to: end,
                  maxY: top,
                  minY: widget.minY,
                  leftLabels: [widget.formatValue(top), widget.formatValue(widget.minY + (top - widget.minY) / 2), widget.formatValue(widget.minY)],
                  series: [
                    for (final s in widget.series)
                      ScopeSeries(color: s.color, points: s.points, label: s.label, fill: widget.series.length == 1),
                  ],
                  cursorX: _cursor,
                  cursorText: readout,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Text(timeLabel(0), style: labelStyle),
            const Spacer(),
            Text(timeLabel(0.5), style: labelStyle),
            const Spacer(),
            Text(timeLabel(1), style: labelStyle),
          ],
        ),
      ],
    );
  }
}

/// Chart panel with title and current value.
class ChartCard extends StatelessWidget {
  const ChartCard({super.key, required this.title, this.value, required this.chart, this.icon, this.color});

  final String title;
  final String? value;
  final Widget chart;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return NeonCard(
      title: title,
      metric: true,
      icon: icon,
      color: color ?? Neon.cyan,
      value: value,
      titleSize: 14,
      child: chart,
    );
  }
}
