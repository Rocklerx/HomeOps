import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/companion/companion_engine.dart' show CalendarEvent;
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../screens/night_clock.dart';

/// Small clock and calendar for the "Today" card, in the style of Apple's
/// Clock and Calendar widgets: a clock face with a ticking second hand, and
/// the weekday in red over the date. Tapping the clock opens the night
/// clock; tapping the calendar shows the month (and your events, when Google
/// Calendar is connected).

/// Apple's clock widget face.
class AnalogClockFace extends StatefulWidget {
  const AnalogClockFace({super.key, this.size = 58, this.onTap});
  final double size;
  final VoidCallback? onTap;

  @override
  State<AnalogClockFace> createState() => _AnalogClockFaceState();
}

class _AnalogClockFaceState extends State<AnalogClockFace> {
  Timer? _timer;
  DateTime _now = DateTime.now();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Ticks only while the page is on screen.
    if (TickerMode.valuesOf(context).enabled) {
      _start();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _start() {
    if (_timer != null) return;
    _now = DateTime.now();
    _timer = Timer(Duration(milliseconds: 1000 - _now.millisecond), () {
      _tick();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    });
  }

  void _tick() {
    if (mounted) setState(() => _now = DateTime.now());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      button: widget.onTap != null,
      label: 'Clock, ${DateFormat.Hm().format(_now)}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: widget.onTap,
        child: RepaintBoundary(
          child: CustomPaint(size: Size.square(widget.size), painter: _ClockPainter(_now, dark)),
        ),
      ),
    );
  }
}

class _ClockPainter extends CustomPainter {
  _ClockPainter(this.t, this.dark);
  final DateTime t;
  final bool dark;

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

    final sec = t.second;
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
  bool shouldRepaint(_ClockPainter old) => old.t.second != t.second || old.t.minute != t.minute || old.dark != dark;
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

/// Opens the night clock.
void openNightClock(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const NightClockScreen()));

/// The month, with your events for the day you tap (when Google Calendar is
/// connected).
Future<void> showMonthSheet(BuildContext context, WidgetRef ref) {
  final google = ref.read(servicesProvider).google;
  final now = DateTime.now();
  var day = DateTime(now.year, now.month, now.day);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final events = [
          for (final e in google.events())
            if (_sameDay(e.start, day) || (e.end != null && e.start.isBefore(day) && e.end!.isAfter(day))) e,
        ]..sort((a, b) => a.start.compareTo(b.start));
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              CalendarDatePicker(
                initialDate: day,
                firstDate: DateTime(now.year - 1),
                lastDate: DateTime(now.year + 2, 12, 31),
                currentDate: now,
                onDateChanged: (d) => setState(() => day = d),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(DateFormat('EEEE d MMMM').format(day), style: Neon.heading(ctx, size: 15)),
                  const SizedBox(height: 6),
                  if (!google.calendarConnected)
                    Text('Connect Google Calendar (Settings → Accounts) to see your events here.', style: Neon.muted(ctx, size: 13))
                  else if (events.isEmpty)
                    Text('No events', style: Neon.muted(ctx, size: 13))
                  else
                    for (final e in events) _EventLine(e),
                ]),
              ),
            ]),
          ),
        );
      },
    ),
  );
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

class _EventLine extends StatelessWidget {
  const _EventLine(this.e);
  final CalendarEvent e;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 56, child: Text(e.allDay ? 'All day' : DateFormat.Hm().format(e.start), style: Neon.muted(context, size: 13))),
          Expanded(child: Text(e.title.isEmpty ? '(no title)' : e.title, style: const TextStyle(fontSize: 13.5))),
        ]),
      );
}
