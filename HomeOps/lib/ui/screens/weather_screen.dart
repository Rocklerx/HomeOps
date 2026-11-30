import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_services.dart';
import '../../services/weather/weather.dart';
import '../../services/weather/weather_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart' show hiddenPageBack;
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import '../../core/formatters.dart';

/// Material icon for a WMO weather code.
IconData weatherIcon(int? code, {bool day = true}) => switch (code) {
      0 || 1 => day ? Icons.wb_sunny : Icons.nights_stay,
      2 => Icons.wb_cloudy,
      3 => Icons.cloud,
      45 || 48 => Icons.foggy,
      51 || 53 || 55 || 56 || 57 => Icons.grain,
      61 || 63 || 65 || 66 || 67 || 80 || 81 || 82 => Icons.water_drop,
      71 || 73 || 75 || 77 || 85 || 86 => Icons.ac_unit,
      95 || 96 || 99 => Icons.thunderstorm,
      _ => Icons.cloud_outlined,
    };

Color weatherColor(int? code, {bool day = true}) => switch (code) {
      0 || 1 => day ? Neon.load : Neon.cyan,
      2 || 3 || 45 || 48 => const Color(0xFFB8C2D1),
      71 || 73 || 75 || 77 || 85 || 86 => Colors.white,
      95 || 96 || 99 => Neon.memory,
      null => AppColors.neutral,
      _ => Neon.network,
    };

String fmtTemp(double? t) => t == null ? '–' : '${t.round()}°';

String fmtMm(double? mm) {
  if (mm == null) return '–';
  if (mm == 0) return '0 mm';
  return mm < 10 ? '${mm.toStringAsFixed(1)} mm' : '${mm.round()} mm';
}

/// "Rain 70 % from about 15:40, about 2 mm" (or null when dry).
String? rainLine(Forecast f, {DateTime? now}) {
  final placeNow = f.placeTime(now);
  final r = f.rainOutlook(placeNow);
  if (r == null) return null;
  final mm = r.amountMm >= 0.1 ? ', about ${fmtMm(r.amountMm)}' : '';
  if (r.raining || !r.start.isAfter(placeNow.add(const Duration(minutes: 5)))) return 'Raining now (${r.chance} %)$mm';
  return 'Rain ${r.chance} % from about ${Fmt.clock(r.start)}$mm';
}

/// Weather of the user's places: now, next two hours, hourly, seven days.
class WeatherScreen extends ConsumerStatefulWidget {
  const WeatherScreen({super.key});

  @override
  ConsumerState<WeatherScreen> createState() => _WeatherScreenState();
}

class _WeatherScreenState extends ConsumerState<WeatherScreen> {
  String? _placeId;

  @override
  Widget build(BuildContext context) {
    final weather = ref.watch(servicesProvider).weather;
    return ValueListenableBuilder<List<PlaceWeather>>(
      valueListenable: weather.state,
      builder: (context, places, _) {
        final current = places.where((p) => p.place.id == _placeId).firstOrNull ?? places.firstOrNull;
        return PageScaffold(
          scrollUnderBar: true,
          leading: hiddenPageBack(context),
          title: 'Weather',
          subtitle: current == null ? 'Your places' : [current.place.name, if (current.place.region.isNotEmpty) current.place.region].join(' · '),
          actions: [
            if (places.isNotEmpty)
              IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: () => weather.refresh(force: true)),
            IconButton(
              tooltip: 'Places',
              icon: const Icon(Icons.edit_location_alt_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WeatherPlacesScreen())),
            ),
          ],
          body: places.isEmpty
              ? EmptyState(
                  icon: Icons.wb_sunny_outlined,
                  title: 'No places yet',
                  message: 'Add up to a few places to see their weather and get rain alerts.',
                  action: FilledButton.icon(
                    onPressed: () => showAddPlaceDialog(context, ref),
                    icon: const Icon(Icons.add_location_alt_outlined),
                    label: const Text('Add a place'),
                  ),
                )
              : ListView(
                  padding: pagePadding(context),
                  children: [
                    if (places.length > 1) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final p in places)
                            ChoiceChip(
                              label: Text(p.place.name),
                              selected: p.place.id == current!.place.id,
                              onSelected: (_) => setState(() => _placeId = p.place.id),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    _PlaceWeatherView(weather: current!),
                  ],
                ),
        );
      },
    );
  }
}

class _PlaceWeatherView extends StatelessWidget {
  const _PlaceWeatherView({required this.weather});
  final PlaceWeather weather;

  @override
  Widget build(BuildContext context) {
    final f = weather.forecast;
    if (f == null) {
      return weather.loading
          ? const Padding(padding: EdgeInsets.all(32), child: LoadingState(message: 'Loading the forecast…'))
          : ErrorState(message: weather.error ?? 'No forecast yet.');
    }
    final placeNow = f.placeTime();
    final hours = f.hoursFrom(placeNow);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final now = _NowCard(forecast: f, error: weather.error, loading: weather.loading);
    final next = f.quarters.isEmpty ? null : _NextTwoHours(forecast: f, placeNow: placeNow);
    final hourly = _HourlyCard(hours: hours);
    final daily = _DailyCard(days: f.daily);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: now),
              if (next != null) ...[const SizedBox(width: 12), Expanded(child: next)],
            ],
          )
        else ...[
          now,
          if (next != null) ...[const SizedBox(height: 12), next],
        ],
        const SizedBox(height: 12),
        hourly,
        const SizedBox(height: 12),
        daily,
        const SizedBox(height: 12),
        _Footer(forecast: f),
      ],
    );
  }
}

class _NowCard extends StatelessWidget {
  const _NowCard({required this.forecast, this.error, this.loading = false});
  final Forecast forecast;
  final String? error;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final c = forecast.current;
    final today = forecast.daily.firstOrNull;
    final rain = rainLine(forecast);
    final age = DateTime.now().difference(forecast.fetchedAt);
    return NeonCard(
      title: 'Now',
      icon: Icons.thermostat,
      color: weatherColor(c?.code, day: c?.isDay ?? true),
      tint: 0.05,
      actions: [if (loading) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(weatherIcon(c?.code, day: c?.isDay ?? true), size: 52, color: weatherColor(c?.code, day: c?.isDay ?? true)),
              const SizedBox(width: 14),
              Text(fmtTemp(c?.temperature), style: Neon.value(context, size: 48, weight: FontWeight.w600)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(WeatherCode.describe(c?.code), style: Neon.heading(context, size: 16)),
                    Text('Feels like ${fmtTemp(c?.feelsLike)}', style: Neon.muted(context, size: 13)),
                    if (today != null) Text('Today ${fmtTemp(today.tempMax)} / ${fmtTemp(today.tempMin)}', style: Neon.muted(context, size: 13)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 18,
            runSpacing: 4,
            children: [
              if (c?.humidity != null) Text('Humidity ${c!.humidity!.round()} %', style: Neon.muted(context, size: 13)),
              if (c?.windSpeed != null) Text('Wind ${c!.windSpeed!.round()} km/h', style: Neon.muted(context, size: 13)),
              if (today?.rainChance != null) Text('Rain today ${today!.rainChance} %, ${fmtMm(today.rainMm)}', style: Neon.muted(context, size: 13)),
            ],
          ),
          if (rain != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.umbrella, size: 18, color: Neon.network),
                const SizedBox(width: 8),
                Expanded(child: Text(rain, style: Neon.heading(context, size: 14, color: Neon.network))),
              ],
            ),
          ],
          if (age > const Duration(hours: 1) || error != null) ...[
            const SizedBox(height: 8),
            Text(
              'Forecast from ${Fmt.dateClock('d MMM,', forecast.fetchedAt)}${error != null ? ' · $error' : ''}',
              style: Neon.muted(context, size: 11.5),
            ),
          ],
        ],
      ),
    );
  }
}

/// Fifteen-minute rain bars for the next two hours.
class _NextTwoHours extends StatelessWidget {
  const _NextTwoHours({required this.forecast, required this.placeNow});
  final Forecast forecast;
  final DateTime placeNow;

  @override
  Widget build(BuildContext context) {
    final steps = forecast.quarters.where((q) => q.time.add(const Duration(minutes: 15)).isAfter(placeNow)).take(8).toList();
    final peak = steps.fold<double>(1, (a, s) => math.max(a, s.rainMm ?? 0));
    final dry = steps.every((s) => (s.rainMm ?? 0) == 0 && (s.rainChance ?? 0) < 30);
    return NeonCard(
      title: 'Next 2 hours',
      icon: Icons.umbrella,
      color: Neon.network,
      tint: 0.04,
      subtitle: dry ? 'No rain expected' : 'Bars: expected rain per 15 minutes · labels: chance',
      child: SizedBox(
        height: 110,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final s in steps)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Semantics(
                    label: '${Fmt.clock(s.time)}: rain ${s.rainChance ?? '?'} %, ${fmtMm(s.rainMm)}',
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text('${s.rainChance ?? '–'}%', style: Neon.muted(context, size: 10)),
                        const SizedBox(height: 2),
                        Container(
                          height: 4 + 56 * ((s.rainMm ?? 0) / peak).clamp(0.0, 1.0),
                          decoration: BoxDecoration(
                            color: Neon.network.withValues(alpha: 0.25 + 0.75 * ((s.rainChance ?? 0) / 100).clamp(0.0, 1.0)),
                            borderRadius: BorderRadius.circular(3),
                            boxShadow: [BoxShadow(color: Neon.network.withValues(alpha: 0.4), blurRadius: 6)],
                          ),
                        ),
                        const SizedBox(height: 4),
                        FittedBox(fit: BoxFit.scaleDown, child: Text(Fmt.clock(s.time), style: Neon.muted(context, size: 10))),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _HourlyCard extends StatelessWidget {
  const _HourlyCard({required this.hours});
  final List<WeatherStep> hours;

  @override
  Widget build(BuildContext context) {
    final temps = [for (final h in hours) h.temperature];
    final known = temps.whereType<double>();
    final lo = known.isEmpty ? 0.0 : known.reduce(math.min) - 2;
    final hi = known.isEmpty ? 1.0 : known.reduce(math.max) + 2;
    return NeonCard(
      title: 'Next 24 hours',
      icon: Icons.schedule,
      color: Neon.thermal,
      tint: 0.03,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 70,
            child: ScopeGraph(
              color: Neon.thermal,
              maxY: hi,
              minY: lo,
              capacity: hours.length,
              gridDivisions: 2,
              series: [
                ScopeSeries(color: Neon.thermal, values: temps, label: 'Temperature'),
                ScopeSeries(color: Neon.network, values: [for (final h in hours) h.rainChance == null ? null : lo + (hi - lo) * h.rainChance! / 100], fill: true, strokeWidth: 1.2, label: 'Rain chance'),
              ],
            ),
          ),
          const SizedBox(height: 4),
          NeonLegend(items: const [('Temperature', Neon.thermal), ('Rain chance', Neon.network)]),
          const SizedBox(height: 8),
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: hours.length,
              separatorBuilder: (_, _) => const SizedBox(width: 4),
              itemBuilder: (context, i) {
                final h = hours[i];
                return SizedBox(
                  width: 58,
                  child: Column(
                    children: [
                      Text(i == 0 ? 'Now' : DateFormat.H().format(h.time), style: Neon.muted(context, size: 12)),
                      const SizedBox(height: 4),
                      Icon(weatherIcon(h.code, day: h.time.hour >= 6 && h.time.hour < 19), size: 22, color: weatherColor(h.code)),
                      const SizedBox(height: 4),
                      Text(fmtTemp(h.temperature), style: Neon.value(context, size: 15, weight: FontWeight.w600)),
                      Text('${h.rainChance ?? '–'} %', style: TextStyle(fontSize: 11.5, color: Neon.network.withValues(alpha: 0.9))),
                      Text(fmtMm(h.rainMm), style: Neon.muted(context, size: 10.5)),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _DailyCard extends StatelessWidget {
  const _DailyCard({required this.days});
  final List<WeatherDay> days;

  @override
  Widget build(BuildContext context) {
    final mins = days.map((d) => d.tempMin).whereType<double>();
    final maxs = days.map((d) => d.tempMax).whereType<double>();
    final lo = mins.isEmpty ? 0.0 : mins.reduce(math.min);
    final hi = maxs.isEmpty ? 1.0 : maxs.reduce(math.max);
    return NeonCard(
      title: 'Next 7 days',
      icon: Icons.calendar_month,
      color: Neon.cyan,
      tint: 0.03,
      child: Column(
        children: [
          for (final d in days)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SizedBox(width: 44, child: Text(d == days.first ? 'Today' : DateFormat.E().format(d.date), style: Neon.heading(context, size: 13))),
                  Icon(weatherIcon(d.code), size: 20, color: weatherColor(d.code)),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 86,
                    child: Text(
                      '${d.rainChance ?? '–'} % · ${fmtMm(d.rainMm)}',
                      style: TextStyle(fontSize: 11.5, color: Neon.network.withValues(alpha: 0.9)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  SizedBox(width: 34, child: Text(fmtTemp(d.tempMin), textAlign: TextAlign.right, style: Neon.muted(context, size: 13))),
                  const SizedBox(width: 8),
                  Expanded(
                    child: LayoutBuilder(builder: (context, c) {
                      final span = math.max(hi - lo, 1);
                      final l = ((d.tempMin ?? lo) - lo) / span * c.maxWidth;
                      final r = ((d.tempMax ?? hi) - lo) / span * c.maxWidth;
                      return SizedBox(
                        height: 6,
                        child: Stack(
                          children: [
                            Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(3)))),
                            Positioned(
                              left: l,
                              width: math.max(4, r - l),
                              top: 0,
                              bottom: 0,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(colors: [Neon.cyan, Neon.load, Neon.thermal]),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(width: 34, child: Text(fmtTemp(d.tempMax), style: Neon.value(context, size: 13, weight: FontWeight.w600))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.forecast});
  final Forecast forecast;

  @override
  Widget build(BuildContext context) {
    final today = forecast.daily.firstOrNull;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      runSpacing: 6,
      spacing: 16,
      children: [
        if (today?.sunrise != null && today?.sunset != null)
          Text('Sunrise ${Fmt.clock(today!.sunrise!)} · Sunset ${Fmt.clock(today.sunset!)}', style: Neon.muted(context, size: 12)),
        InkWell(
          onTap: () => launchUrl(Uri.parse('https://open-meteo.com/'), mode: LaunchMode.externalApplication),
          child: Text('Weather data by Open-Meteo.com', style: Neon.muted(context, size: 12).copyWith(decoration: TextDecoration.underline)),
        ),
      ],
    );
  }
}

/// List of places: main place, rain alerts, remove, add.
class WeatherPlacesScreen extends ConsumerWidget {
  const WeatherPlacesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    return ValueListenableBuilder<List<PlaceWeather>>(
      valueListenable: services.weather.state,
      builder: (context, places, _) => PageScaffold(
        scrollUnderBar: true,
        title: 'Weather places',
        subtitle: 'The first place is used on the start page',
        actions: [
          FilledButton.icon(onPressed: () => showAddPlaceDialog(context, ref), icon: const Icon(Icons.add, size: 18), label: const Text('Add')),
        ],
        body: ListView(
          padding: pagePadding(context),
          children: [
            if (places.isEmpty) Text('No places yet.', style: Neon.muted(context, size: 13)),
            for (final p in places)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: NeonCard(
                  color: p == places.first ? Neon.load : Neon.cyan,
                  tint: 0.04,
                  child: Row(
                    children: [
                      Icon(p == places.first ? Icons.star : Icons.place_outlined, color: p == places.first ? Neon.load : Neon.cyan),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(p.place.name, style: Neon.heading(context, size: 15)),
                            if (p.place.region.isNotEmpty) Text(p.place.region, style: Neon.muted(context, size: 12)),
                            Row(
                              children: [
                                Text('Rain alerts', style: Neon.muted(context, size: 12.5)),
                                Switch(
                                  value: p.place.rainAlerts,
                                  onChanged: (v) => services.weatherRepo.upsert(p.place.copyWith(rainAlerts: v)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (p != places.first)
                        TextButton(onPressed: () => services.weatherRepo.makeMain(p.place.id), child: const Text('Make main')),
                      IconButton(
                        tooltip: 'Remove ${p.place.name}',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          final ok = await confirmAction(context, title: 'Remove ${p.place.name}?', message: 'Its weather and rain alerts are removed on all your devices.', confirmLabel: 'Remove', destructive: true);
                          if (ok) services.weatherRepo.delete(p.place.id);
                        },
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Searches Open-Meteo's place list and adds the chosen place.
Future<void> showAddPlaceDialog(BuildContext context, WidgetRef ref) {
  return showDialog<void>(context: context, builder: (_) => _AddPlaceDialog(services: ref.read(servicesProvider)));
}

class _AddPlaceDialog extends StatefulWidget {
  const _AddPlaceDialog({required this.services});
  final AppServices services;

  @override
  State<_AddPlaceDialog> createState() => _AddPlaceDialogState();
}

class _AddPlaceDialogState extends State<_AddPlaceDialog> {
  final _q = TextEditingController();
  List<GeoResult>? _results;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.services.weather.client.search(_q.text);
      if (mounted) setState(() => _results = r);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add a place'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _q,
                    autofocus: true,
                    decoration: const InputDecoration(labelText: 'City, town or village'),
                    onSubmitted: (_) => _search(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(onPressed: _busy ? null : _search, child: const Text('Search')),
              ],
            ),
            const SizedBox(height: 8),
            Text('The place search is Open-Meteo\'s free service; the name you type is sent to it.', style: Neon.muted(context, size: 11.5)),
            if (_busy) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
            if (_results != null && _results!.isEmpty) const Padding(padding: EdgeInsets.only(top: 8), child: Text('No place found.')),
            if (_results != null && _results!.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final g in _results!)
                      ListTile(
                        leading: const Icon(Icons.place_outlined),
                        title: Text(g.name),
                        subtitle: Text(g.region),
                        onTap: () {
                          widget.services.weatherRepo.add(g);
                          Navigator.of(context).pop();
                          showSnack(context, '${g.name} added');
                        },
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
    );
  }
}
