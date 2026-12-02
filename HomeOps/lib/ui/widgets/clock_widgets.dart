import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../screens/night_clock.dart';

/// Small clock and calendar for the "Today" card, in the style of Apple's
/// Clock and Calendar widgets: a clock face with a sweeping second hand,
/// and the weekday in red over the date. Tapping the clock opens the night
/// clock; tapping the calendar opens the Calendar page (1.5.0).

/// Apple's clock widget face.
class AnalogClockFace extends StatefulWidget {
  const AnalogClockFace({super.key, this.size = 58, this.onTap});
  final double size;
  final VoidCallback? onTap;

  @override
  State<AnalogClockFace> createState() => _AnalogClockFaceState();
}

class _AnalogClockFaceState extends State<AnalogClockFace> with SingleTickerProviderStateMixin {
  // The second hand sweeps smoothly (1.5.0, owner: "smooth movement rather
  // than tick tick"): the face repaints on every frame, through the painter's
  // repaint notifier (no rebuilds). The ticker stops by itself while the page
  // is not on screen (TickerMode). With "reduce motion" it ticks once a
  // second.
  late final ValueNotifier<DateTime> _now = ValueNotifier(DateTime.now());
  late final Ticker _ticker = createTicker(_onTick);
  Timer? _second;
  int _lastMinute = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      if (_ticker.isActive) _ticker.stop();
      _second ??= Timer.periodic(const Duration(seconds: 1), (_) => _set(DateTime.now()));
    } else {
      _second?.cancel();
      _second = null;
      if (!_ticker.isActive) _ticker.start();
    }
  }

  void _onTick(Duration _) => _set(DateTime.now());

  void _set(DateTime t) {
    _now.value = t;
    // The screen-reader label changes once a minute.
    if (t.minute != _lastMinute && mounted) {
      _lastMinute = t.minute;
      setState(() {});
    }
  }

  @override
  void dispose() {
    _second?.cancel();
    _ticker.dispose();
    _now.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final smooth = !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    return Semantics(
      button: widget.onTap != null,
      label: 'Clock, ${Fmt.clock(_now.value)}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: widget.onTap,
        child: RepaintBoundary(
          child: CustomPaint(size: Size.square(widget.size), painter: _ClockPainter(_now, dark, smooth: smooth)),
        ),
      ),
    );
  }
}

class _ClockPainter extends CustomPainter {
  _ClockPainter(this.now, this.dark, {this.smooth = true}) : super(repaint: now);
  final ValueNotifier<DateTime> now;
  final bool dark;
  final bool smooth;
  DateTime get t => now.value;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final face = dark ? const Color(0xFF1C1C1E) : Colors.white;
    final ink = dark ? Colors.white : const Color(0xFF1C1C1E);
    canvas.drawCircle(c, r, Paint()..color = face);
    canvas.drawCircle(c, r - 0.5, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = ink.withValues(alpha: 0.12));
    // Hour marks; 12, 3, 6 and 9 a little longer.
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      final major = i % 3 == 0;
      final d = Offset(math.sin(a), -math.cos(a));
      canvas.drawLine(
        c + d * (r * (major ? 0.74 : 0.8)),
        c + d * (r * 0.9),
        Paint()
          ..color = ink.withValues(alpha: major ? 0.9 : 0.45)
          ..strokeWidth = major ? r * 0.06 : r * 0.035
          ..strokeCap = StrokeCap.round,
      );
    }
    void hand(double turns, double length, double width, Color color) {
      final a = turns * 2 * math.pi;
      final d = Offset(math.sin(a), -math.cos(a));
      canvas.drawLine(c - d * (r * 0.1), c + d * (r * length), Paint()
        ..color = color
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round);
    }

    final sec = smooth ? t.second + t.millisecond / 1000 : t.second.toDouble();
    final min = t.minute + sec / 60;
    final hour = (t.hour % 12) + min / 60;
    hand(hour / 12, 0.5, r * 0.09, ink);
    hand(min / 60, 0.74, r * 0.065, ink);
    const orange = Color(0xFFFF9500);
    hand(sec / 60, 0.82, r * 0.03, orange);
    canvas.drawCircle(c, r * 0.07, Paint()..color = orange);
    canvas.drawCircle(c, r * 0.03, Paint()..color = face);
  }

  @override
  bool shouldRepaint(_ClockPainter old) => old.now != now || old.dark != dark || old.smooth != smooth;
}

/// Apple's calendar widget: weekday in red, the date below.
class CalendarTile extends StatelessWidget {
  const CalendarTile({super.key, required this.date, this.size = 58, this.onTap});
  final DateTime date;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final face = dark ? const Color(0xFF1C1C1E) : Colors.white;
    final ink = dark ? Colors.white : const Color(0xFF1C1C1E);
    return Semantics(
      button: onTap != null,
      label: 'Calendar, ${DateFormat('EEEE d MMMM').format(date)}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: face, borderRadius: BorderRadius.circular(size * 0.24)),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(DateFormat('EEE').format(date).toUpperCase(), style: TextStyle(fontSize: size * 0.18, fontWeight: FontWeight.w700, color: const Color(0xFFFF3B30), height: 1.1, letterSpacing: 0.5)),
              Text('${date.day}', style: TextStyle(fontSize: size * 0.46, fontWeight: FontWeight.w300, color: ink, height: 1.05)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the night clock over the whole app (1.6.0, owner: "in this view
/// the nav bar is also seen ... remove the the nav bar in this full clock
/// view screen, there is already a x button we can use to exit"): on the
/// root navigator, above the tab bar and the sidebar, as the Good night
/// scene already did.
void openNightClock(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const NightClockScreen()));

