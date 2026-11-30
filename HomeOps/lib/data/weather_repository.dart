import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../services/weather/weather.dart';
import 'database.dart';

/// Weather places (synced) and the last forecast per place (this device).
class WeatherRepository {
  WeatherRepository(this._db);
  final AppDatabase _db;

  List<WeatherPlace> places() => [
        for (final r in _db.db.select('SELECT * FROM weather_places ORDER BY sort_order, created_at')) WeatherPlace.fromRow(r),
      ];

  WeatherPlace? place(String id) {
    final r = _db.db.select('SELECT * FROM weather_places WHERE id = ?', [id]);
    return r.isEmpty ? null : WeatherPlace.fromRow(r.first);
  }

  WeatherPlace add(GeoResult g) {
    final now = DateTime.now();
    final next = (_db.db.select('SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM weather_places').first['n'] as int?) ?? 0;
    final p = WeatherPlace(
      id: const Uuid().v4(),
      name: g.name,
      region: g.region,
      latitude: g.latitude,
      longitude: g.longitude,
      sortOrder: next,
      createdAt: now,
      updatedAt: now,
    );
    upsert(p);
    return p;
  }

  void upsert(WeatherPlace p) {
    final row = p.toRow();
    final cols = row.keys.toList();
    _db.db.execute(
      'INSERT INTO weather_places (${cols.join(', ')}) VALUES (${List.filled(cols.length, '?').join(', ')}) '
      'ON CONFLICT(id) DO UPDATE SET ${cols.where((c) => c != 'id').map((c) => '$c = excluded.$c').join(', ')}',
      row.values.toList(),
    );
    _db.notifyChanged('weather_places');
  }

  void delete(String id) {
    _db.db.execute('DELETE FROM weather_places WHERE id = ?', [id]);
    _db.db.execute('DELETE FROM weather_cache WHERE place_id = ?', [id]);
    _db.notifyChanged('weather_places');
  }

  /// Moves [id] to the top (the first place is the "main" place).
  void makeMain(String id) {
    final list = places();
    final i = list.indexWhere((p) => p.id == id);
    if (i <= 0) return;
    final p = list.removeAt(i);
    list.insert(0, p);
    _db.transaction(() {
      for (var k = 0; k < list.length; k++) {
        _db.db.execute('UPDATE weather_places SET sort_order = ?, updated_at = ? WHERE id = ?', [k, DateTime.now().millisecondsSinceEpoch, list[k].id]);
      }
    });
    _db.notifyChanged('weather_places');
  }

  Forecast? cached(String placeId) {
    final r = _db.db.select('SELECT fetched_at, data FROM weather_cache WHERE place_id = ?', [placeId]);
    if (r.isEmpty) return null;
    try {
      final j = jsonDecode(r.first['data'] as String);
      if (j is! Map) return null;
      return Forecast.fromApi(j.cast<String, Object?>(), fetchedAt: DateTime.fromMillisecondsSinceEpoch(r.first['fetched_at'] as int));
    } catch (_) {
      return null;
    }
  }

  void putCache(String placeId, Forecast f) {
    _db.db.execute(
      'INSERT OR REPLACE INTO weather_cache (place_id, fetched_at, data) VALUES (?, ?, ?)',
      [placeId, f.fetchedAt.millisecondsSinceEpoch, jsonEncode(f.raw)],
    );
  }
}
