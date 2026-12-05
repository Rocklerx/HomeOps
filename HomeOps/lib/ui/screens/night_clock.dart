import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/users.dart' show Perm;
import '../../services/companion/companion_engine.dart';
import '../../services/weather/weather.dart';
import '../../state/providers.dart';
import 'weather_screen.dart';
import '../../core/formatters.dart';

/// Dim red clock for the night (Good night scene): tomorrow's weather and
/// the first reminder of tomorrow. The screen stays on while it is shown
/// (Android); it moves a little every minute so nothing burns in.
class NightClockScreen extends ConsumerStatefulWidget {
  const NightClockScreen({super.key});

  @override
  ConsumerState<NightClockScreen> createState() => _NightClockScreenState();
}

class _NightClockScreenState extends ConsumerState<NightClockScreen> {
  static const _channel = MethodChannel('homeops/media');
  static const _red = Color(0xFFFF2A1A);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _keepOn(true);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  void _keepOn(bool on) {
    if (kIsWeb || !Platform.isAndroid) return;
    unawaited(_channel.invokeMethod<bool>('keepScreenOn', {'on': on}).catchError((Object _) => false));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _keepOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    // 1.6.0: the weather and the first reminder (medicines, calendar, tasks)
    // only for a user who may see them.
    final me = ref.watch(currentUserProvider);
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + (now.hour < 5 ? 0 : 1));
    final f = me.can(Perm.weather) ? services.weather.main?.forecast : null;
    final day = f?.daily.where((d) => d.date.year == tomorrow.year && d.date.month == tomorrow.month && d.date.day == tomorrow.day).firstOrNull;
    final first = !me.can(Perm.messages)
        ? null
        : CompanionEngine.plan(services.companionRepo.rules(), services.companionContext(now), tomorrow, DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 23, 59)).firstOrNull;
    // A small drift every minute against burn-in.
    final shift = Offset(((now.minute % 5) - 2) * 6.0, ((now.minute % 3) - 1) * 6.0);
    final small = TextStyle(color: _red.withValues(alpha: 0.5), fontSize: 16, fontFeatures: const [FontFeature.tabularFigures()]);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(children: [
          Center(
            child: Transform.translate(
              offset: shift,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    // 12-hour: "9:41" large, "PM" small beside it.
                    Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(
                        Fmt.use24h ? Fmt.clock(now) : DateFormat('h:mm').format(now),
                        style: TextStyle(color: _red.withValues(alpha: 0.72), fontSize: 120, fontWeight: FontWeight.w300, height: 1, fontFeatures: const [FontFeature.tabularFigures()]),
                      ),
                      if (!Fmt.use24h)
                        Padding(
                          padding: const EdgeInsets.only(left: 10, bottom: 14),
                          child: Text(DateFormat('a').format(now), style: TextStyle(color: _red.withValues(alpha: 0.55), fontSize: 30, fontWeight: FontWeight.w400)),
                        ),
                    ]),
                    const SizedBox(height: 6),
                    Text(DateFormat('EEEE d MMMM').format(now), style: small),
                    const SizedBox(height: 22),
                    if (day != null)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(weatherIcon(day.code), color: _red.withValues(alpha: 0.5), size: 22),
                        const SizedBox(width: 8),
                        Text(
                          'Tomorrow ${WeatherCode.describe(day.code)}, ${fmtTemp(day.tempMax)} / ${fmtTemp(day.tempMin)}, rain ${day.rainChance ?? '–'} %',
                          style: small,
                        ),
                      ]),
                    if (first != null) ...[
                      const SizedBox(height: 8),
                      Text('First reminder ${Fmt.clock(first.dueAt)} · ${first.title}', style: small),
                    ],
                  ]),
                ),
              ),
            ),
          ),
          Positioned(
            top: 4,
            right: 4,
            child: IconButton(
              tooltip: 'Close the night clock',
              icon: Icon(Icons.close, color: _red.withValues(alpha: 0.35)),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ]),
      ),
    );
  }
}
