import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Weather from Open-Meteo (https://open-meteo.com): free for personal,
/// non-commercial use, no account or key; data under CC BY 4.0, so the app
/// shows "Weather data by Open-Meteo.com" where it displays it.

/// A place on the weather page, typed in by the user.
@immutable
class WeatherPlace {
  const WeatherPlace({
    required this.id,
    required this.name,
    this.region = '',
    required this.latitude,
    required this.longitude,
    this.sortOrder = 0,
    this.rainAlerts = true,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;

  /// State / country shown under the name.
  final String region;
  final double latitude;
  final double longitude;
  final int sortOrder;

  /// Send "Rain is expected soon" for this place.
  final bool rainAlerts;
  final DateTime createdAt;
  final DateTime updatedAt;

  WeatherPlace copyWith({String? name, int? sortOrder, bool? rainAlerts}) => WeatherPlace(
        id: id,
        name: name ?? this.name,
        region: region,
        latitude: latitude,
        longitude: longitude,
        sortOrder: sortOrder ?? this.sortOrder,
        rainAlerts: rainAlerts ?? this.rainAlerts,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'name': name,
        'region': region,
        'latitude': latitude,
        'longitude': longitude,
        'sort_order': sortOrder,
        'rain_alerts': rainAlerts ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory WeatherPlace.fromRow(Map<String, Object?> r) => WeatherPlace(
        id: r['id']! as String,
        name: r['name']! as String,
        region: (r['region'] as String?) ?? '',
        latitude: (r['latitude']! as num).toDouble(),
        longitude: (r['longitude']! as num).toDouble(),
        sortOrder: (r['sort_order'] as int?) ?? 0,
        rainAlerts: (r['rain_alerts'] as int? ?? 1) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
      );
}

/// A place found by the place search.
@immutable
class GeoResult {
  const GeoResult({required this.name, required this.region, required this.latitude, required this.longitude});
  final String name;
  final String region;
  final double latitude;
  final double longitude;
}

/// WMO weather code (as used by Open-Meteo) in words, and whether it is
/// wet.
abstract final class WeatherCode {
  static String describe(int? code) => switch (code) {
        null => 'Unknown',
        0 => 'Clear sky',
        1 => 'Mainly clear',
        2 => 'Partly cloudy',
        3 => 'Overcast',
        45 || 48 => 'Fog',
        51 || 53 || 55 => 'Drizzle',
        56 || 57 => 'Freezing drizzle',
        61 => 'Light rain',
        63 => 'Rain',
        65 => 'Heavy rain',
        66 || 67 => 'Freezing rain',
        71 || 73 || 75 || 77 => 'Snow',
        80 => 'Rain showers',
        81 => 'Heavy showers',
        82 => 'Violent showers',
        85 || 86 => 'Snow showers',
        95 => 'Thunderstorm',
        96 || 99 => 'Thunderstorm with hail',
        _ => 'Unknown',
      };

  static bool isWet(int? code) => code != null && (code >= 51 && code <= 67 || code >= 80 && code <= 82 || code >= 95);
}

@immutable
class CurrentWeather {
  const CurrentWeather({
    required this.time,
    this.temperature,
    this.feelsLike,
    this.humidity,
    this.precipitation,
    this.windSpeed,
    this.code,
    this.isDay = true,
  });
  final DateTime time;
  final double? temperature;
  final double? feelsLike;
  final double? humidity;

  /// Millimetres in the last 15 minutes.
  final double? precipitation;

  /// km/h.
  final double? windSpeed;
  final int? code;
  final bool isDay;
}

/// One forecast step: an hour, or 15 minutes for the short-term rain.
@immutable
class WeatherStep {
  const WeatherStep({required this.time, this.temperature, this.rainChance, this.rainMm, this.code});
  final DateTime time;
  final double? temperature;

  /// Probability of precipitation, 0..100.
  final int? rainChance;

  /// Expected precipitation in millimetres for this step.
  final double? rainMm;
  final int? code;
}

@immutable
class WeatherDay {
  const WeatherDay({required this.date, this.code, this.tempMax, this.tempMin, this.rainChance, this.rainMm, this.sunrise, this.sunset});
  final DateTime date;
  final int? code;
  final double? tempMax;
  final double? tempMin;
  final int? rainChance;
  final double? rainMm;
  final DateTime? sunrise;
  final DateTime? sunset;
}

/// When rain is expected next (from the 15-minute steps, else the hourly
/// ones).
@immutable
class RainOutlook {
  const RainOutlook({required this.start, required this.chance, required this.amountMm, this.raining = false});

  /// Start of the first wet step.
  final DateTime start;
  final int chance;

  /// Expected millimetres from [start] until the steps turn dry.
  final double amountMm;

  /// It is raining now.
  final bool raining;
}

/// A forecast for one place, in the place's local time.
@immutable
class Forecast {
  const Forecast({
    required this.fetchedAt,
    required this.utcOffsetSeconds,
    this.current,
    this.quarters = const [],
    this.hourly = const [],
    this.daily = const [],
    required this.raw,
  });

  final DateTime fetchedAt;

  /// Offset of the place's time zone; times below are wall-clock times of
  /// the place.
  final int utcOffsetSeconds;
  final CurrentWeather? current;

  /// 15-minute steps for the next two hours.
  final List<WeatherStep> quarters;
  final List<WeatherStep> hourly;
  final List<WeatherDay> daily;

  /// The API answer (kept for the cache).
  final Map<String, Object?> raw;

  /// The place's wall-clock time for a moment ([at] defaults to now).
  DateTime placeTime([DateTime? at]) {
    final u = (at ?? DateTime.now()).toUtc().add(Duration(seconds: utcOffsetSeconds));
    return DateTime(u.year, u.month, u.day, u.hour, u.minute, u.second);
  }

  /// Hours from the current hour on.
  List<WeatherStep> hoursFrom(DateTime placeNow, {int count = 24}) {
    final start = DateTime(placeNow.year, placeNow.month, placeNow.day, placeNow.hour);
    return hourly.where((h) => !h.time.isBefore(start)).take(count).toList();
  }

  /// The next rain within [within] of [placeNow], or null. A step counts as
  /// wet when its chance is at least [minChance] % and some rain is
  /// expected (or, without a chance, at least 0.2 mm).
  RainOutlook? rainOutlook(DateTime placeNow, {Duration within = const Duration(hours: 2), int minChance = 60}) {
    final raining = (current?.precipitation ?? 0) >= 0.1 || WeatherCode.isWet(current?.code);
    final end = placeNow.add(within);
    final steps = quarters.isNotEmpty
        ? quarters
        : hourly.where((h) => !h.time.isBefore(DateTime(placeNow.year, placeNow.month, placeNow.day, placeNow.hour))).toList();
    bool wet(WeatherStep s) {
      final mm = s.rainMm ?? 0;
      final chance = s.rainChance;
      if (chance == null) return mm >= 0.2;
      return chance >= minChance && (mm > 0 || s.rainMm == null);
    }

    for (var i = 0; i < steps.length; i++) {
      final s = steps[i];
      final stepLength = steps == quarters ? const Duration(minutes: 15) : const Duration(hours: 1);
      if (s.time.add(stepLength).isBefore(placeNow) || s.time.isAfter(end)) continue;
      if (!wet(s)) continue;
      var mm = 0.0;
      var chance = 0;
      for (var j = i; j < steps.length && wet(steps[j]); j++) {
        mm += steps[j].rainMm ?? 0;
        chance = math.max(chance, steps[j].rainChance ?? 0);
      }
      return RainOutlook(start: s.time.isBefore(placeNow) ? placeNow : s.time, chance: chance, amountMm: mm, raining: raining);
    }
    return null;
  }

  static List<T> _zip<T>(Map<String, Object?>? block, T Function(Map<String, Object?> at) make) {
    if (block == null) return const [];
    final times = block['time'];
    if (times is! List) return const [];
    return [
      for (var i = 0; i < times.length; i++)
        make({for (final e in block.entries) e.key: e.value is List && i < (e.value as List).length ? (e.value as List)[i] : null}),
    ];
  }

  static double? _d(Object? v) => v is num ? v.toDouble() : null;
  static int? _i(Object? v) => v is num ? v.round() : null;
  static DateTime? _t(Object? v) => v is String ? DateTime.tryParse(v) : null;

  /// Parses an Open-Meteo `/v1/forecast` answer.
  factory Forecast.fromApi(Map<String, Object?> j, {DateTime? fetchedAt}) {
    Map<String, Object?>? block(String k) => j[k] is Map ? (j[k]! as Map).cast<String, Object?>() : null;
    final c = block('current');
    final ct = c == null ? null : _t(c['time']);
    return Forecast(
      fetchedAt: fetchedAt ?? DateTime.now(),
      utcOffsetSeconds: _i(j['utc_offset_seconds']) ?? 0,
      current: ct == null
          ? null
          : CurrentWeather(
              time: ct,
              temperature: _d(c!['temperature_2m']),
              feelsLike: _d(c['apparent_temperature']),
              humidity: _d(c['relative_humidity_2m']),
              precipitation: _d(c['precipitation']),
              windSpeed: _d(c['wind_speed_10m']),
              code: _i(c['weather_code']),
              isDay: c['is_day'] != 0,
            ),
      quarters: [
        for (final s in _zip(block('minutely_15'), (m) => m))
          if (_t(s['time']) != null)
            WeatherStep(time: _t(s['time'])!, rainChance: _i(s['precipitation_probability']), rainMm: _d(s['precipitation'])),
      ],
      hourly: [
        for (final s in _zip(block('hourly'), (m) => m))
          if (_t(s['time']) != null)
            WeatherStep(
              time: _t(s['time'])!,
              temperature: _d(s['temperature_2m']),
              rainChance: _i(s['precipitation_probability']),
              rainMm: _d(s['precipitation']),
              code: _i(s['weather_code']),
            ),
      ],
      daily: [
        for (final s in _zip(block('daily'), (m) => m))
          if (_t(s['time']) != null)
            WeatherDay(
              date: _t(s['time'])!,
              code: _i(s['weather_code']),
              tempMax: _d(s['temperature_2m_max']),
              tempMin: _d(s['temperature_2m_min']),
              rainChance: _i(s['precipitation_probability_max']),
              rainMm: _d(s['precipitation_sum']),
              sunrise: _t(s['sunrise']),
              sunset: _t(s['sunset']),
            ),
      ],
      raw: j,
    );
  }
}

class WeatherException implements Exception {
  const WeatherException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Client of the free Open-Meteo forecast and place-search APIs.
class OpenMeteoClient {
  OpenMeteoClient({http.Client? client, Uri? forecastBase, Uri? searchBase})
      : _client = client ?? http.Client(),
        _forecastBase = forecastBase ?? Uri.parse('https://api.open-meteo.com/v1/forecast'),
        _searchBase = searchBase ?? Uri.parse('https://geocoding-api.open-meteo.com/v1/search');

  final http.Client _client;
  final Uri _forecastBase;
  final Uri _searchBase;

  static const _timeout = Duration(seconds: 20);

  Future<Map<String, Object?>> _get(Uri uri) async {
    final http.Response r;
    try {
      r = await _client.get(uri, headers: const {'Accept': 'application/json'}).timeout(_timeout);
    } catch (e) {
      throw WeatherException('The weather service could not be reached ($e).');
    }
    if (r.statusCode == 429) throw const WeatherException('The weather service is busy; trying again later.');
    if (r.statusCode != 200) throw WeatherException('The weather service answered ${r.statusCode}.');
    final Object? j;
    try {
      j = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      throw const WeatherException('The weather service sent an unreadable answer.');
    }
    if (j is! Map) throw const WeatherException('The weather service sent an unexpected answer.');
    if (j['error'] == true) throw WeatherException('The weather service refused: ${j['reason'] ?? 'unknown reason'}.');
    return j.cast<String, Object?>();
  }

  /// Current weather, 15-minute rain for 2 hours, 48 hours and 7 days.
  Future<Forecast> forecast(double latitude, double longitude) async {
    final uri = _forecastBase.replace(queryParameters: {
      'latitude': latitude.toStringAsFixed(4),
      'longitude': longitude.toStringAsFixed(4),
      'current': 'temperature_2m,apparent_temperature,relative_humidity_2m,precipitation,weather_code,wind_speed_10m,is_day',
      'minutely_15': 'precipitation,precipitation_probability',
      'forecast_minutely_15': '9',
      'hourly': 'temperature_2m,precipitation_probability,precipitation,weather_code',
      'forecast_hours': '48',
      'daily': 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,precipitation_probability_max,sunrise,sunset',
      'forecast_days': '7',
      'timezone': 'auto',
    });
    return Forecast.fromApi(await _get(uri));
  }

  /// Places matching [name] (city, town or village).
  Future<List<GeoResult>> search(String name) async {
    final q = name.trim();
    if (q.length < 2) return const [];
    final j = await _get(_searchBase.replace(queryParameters: {'name': q, 'count': '8', 'language': 'en', 'format': 'json'}));
    final results = j['results'];
    if (results is! List) return const [];
    return [
      for (final r in results.whereType<Map>())
        if (r['latitude'] is num && r['longitude'] is num && r['name'] is String)
          GeoResult(
            name: r['name'] as String,
            region: [r['admin1'], r['country']].whereType<String>().where((s) => s.isNotEmpty).join(', '),
            latitude: (r['latitude'] as num).toDouble(),
            longitude: (r['longitude'] as num).toDouble(),
          ),
    ];
  }

  void close() => _client.close();
}
