import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/app_log.dart';
import '../../data/database.dart';
import '../../data/weather_repository.dart';
import 'weather.dart';

/// Forecast state of one place.
@immutable
class PlaceWeather {
  const PlaceWeather({required this.place, this.forecast, this.error, this.loading = false});
  final WeatherPlace place;
  final Forecast? forecast;
  final String? error;
  final bool loading;

  PlaceWeather copyWith({Forecast? forecast, String? error, bool clearError = false, bool? loading}) => PlaceWeather(
        place: place,
        forecast: forecast ?? this.forecast,
        error: clearError ? null : (error ?? this.error),
        loading: loading ?? this.loading,
      );
}

/// Keeps the forecasts of the user's places: shows the cached one at once,
/// refreshes when it is older than [maxAge] (on start, every few minutes
/// while HomeOps is open, on return to the app), about 100 calls a day at
/// most - well inside Open-Meteo's free limit of 10,000.
class WeatherService {
  WeatherService({required AppDatabase db, required this.repo, OpenMeteoClient? client, this.maxAge = const Duration(minutes: 30)})
      : client = client ?? OpenMeteoClient(),
        _db = db;

  final AppDatabase _db;
  final WeatherRepository repo;
  final OpenMeteoClient client;
  final Duration maxAge;

  final ValueNotifier<List<PlaceWeather>> state = ValueNotifier(const []);
  Timer? _timer;
  StreamSubscription<String>? _sub;
  bool _refreshing = false;

  /// The first place is the main one (start page, rain messages).
  PlaceWeather? get main => state.value.firstOrNull;

  void start() {
    _load();
    _sub ??= _db.changes.where((t) => t == 'weather_places').listen((_) {
      _load();
      unawaited(refresh());
    });
    _timer ??= Timer.periodic(const Duration(minutes: 5), (_) => unawaited(refresh()));
    unawaited(refresh());
  }

  void _load() {
    final old = {for (final p in state.value) p.place.id: p};
    state.value = [
      for (final p in repo.places())
        PlaceWeather(place: p, forecast: old[p.id]?.forecast ?? repo.cached(p.id), error: old[p.id]?.error),
    ];
  }

  /// Shows the cached forecasts without fetching (background check).
  void loadCached() => _load();

  /// Fetches forecasts that are older than [maxAge] (all of them with
  /// [force]; only the main place with [mainOnly]).
  Future<void> refresh({bool force = false, bool mainOnly = false}) async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      for (final pw in List.of(state.value).take(mainOnly ? 1 : 1 << 20)) {
        final f = pw.forecast;
        if (!force && f != null && DateTime.now().difference(f.fetchedAt) < maxAge) continue;
        _update(pw.place.id, (p) => p.copyWith(loading: true));
        try {
          final fresh = await client.forecast(pw.place.latitude, pw.place.longitude);
          repo.putCache(pw.place.id, fresh);
          _update(pw.place.id, (p) => p.copyWith(forecast: fresh, clearError: true, loading: false));
        } catch (e) {
          log.w('weather', 'Forecast for a place failed', e);
          _update(pw.place.id, (p) => p.copyWith(error: '$e', loading: false));
        }
      }
    } finally {
      _refreshing = false;
    }
  }

  void _update(String id, PlaceWeather Function(PlaceWeather) f) {
    state.value = [for (final p in state.value) p.place.id == id ? f(p) : p];
  }

  void dispose() {
    _timer?.cancel();
    unawaited(_sub?.cancel());
    client.close();
    state.dispose();
  }
}
