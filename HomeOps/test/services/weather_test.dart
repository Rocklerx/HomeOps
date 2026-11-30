import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/data/weather_repository.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/sync/sync_crypto.dart';
import 'package:homeops/services/sync/sync_store.dart';
import 'package:homeops/services/weather/weather.dart';
import 'package:homeops/services/weather/weather_service.dart';
import 'package:homeops/ui/screens/today_card.dart';
import 'package:homeops/ui/screens/weather_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// An Open-Meteo answer shaped like the real one (timezone=auto: local times
/// without offset). Rain starts at 12:30 with 70-80 %.
Map<String, Object?> _answer() => {
      'latitude': 10.0,
      'longitude': 20.0,
      'utc_offset_seconds': 19800,
      'timezone': 'Asia/Kolkata',
      'current': {
        'time': '2026-11-28T12:00',
        'temperature_2m': 27.4,
        'apparent_temperature': 30.1,
        'relative_humidity_2m': 70,
        'precipitation': 0.0,
        'weather_code': 2,
        'wind_speed_10m': 12.3,
        'is_day': 1,
      },
      'minutely_15': {
        'time': ['2026-11-28T12:00', '2026-11-28T12:15', '2026-11-28T12:30', '2026-11-28T12:45', '2026-11-28T13:00', '2026-11-28T13:15'],
        'precipitation': [0.0, 0.0, 0.4, 0.8, 0.0, 0.0],
        'precipitation_probability': [5, 20, 70, 80, 30, 10],
      },
      'hourly': {
        'time': ['2026-11-28T11:00', '2026-11-28T12:00', '2026-11-28T13:00', '2026-11-28T14:00'],
        'temperature_2m': [26.0, 27.4, 28.0, 27.0],
        'precipitation_probability': [0, 10, 75, 40],
        'precipitation': [0.0, 0.0, 1.2, 0.2],
        'weather_code': [1, 2, 61, 3],
      },
      'daily': {
        'time': ['2026-11-28', '2026-11-29'],
        'weather_code': [61, 3],
        'temperature_2m_max': [31.0, 30.0],
        'temperature_2m_min': [24.0, 23.5],
        'precipitation_sum': [3.4, 0.0],
        'precipitation_probability_max': [80, 10],
        'sunrise': ['2026-11-28T06:31', '2026-11-29T06:32'],
        'sunset': ['2026-11-28T17:52', '2026-11-29T17:52'],
      },
    };

void main() {
  group('forecast', () {
    final f = Forecast.fromApi(_answer(), fetchedAt: DateTime(2026, 11, 28, 12));

    test('the answer is read into now, 15-minute steps, hours and days', () {
      expect(f.current!.temperature, 27.4);
      expect(f.current!.code, 2);
      expect(WeatherCode.describe(f.current!.code), 'Partly cloudy');
      expect(f.quarters, hasLength(6));
      expect(f.hourly[2].rainChance, 75);
      expect(f.daily.first.rainMm, 3.4);
      expect(f.daily.first.sunset, DateTime(2026, 11, 28, 17, 52));
      // 06:30 UTC is noon at UTC+05:30.
      expect(f.placeTime(DateTime.utc(2026, 11, 28, 6, 30)), DateTime(2026, 11, 28, 12));
      expect(f.hoursFrom(DateTime(2026, 11, 28, 12, 20)).first.time, DateTime(2026, 11, 28, 12));
    });

    test('rain soon: the first wet step, its chance and the rain until it is dry again', () {
      final r = f.rainOutlook(DateTime(2026, 11, 28, 12, 5))!;
      expect(r.start, DateTime(2026, 11, 28, 12, 30));
      expect(r.chance, 80);
      expect(r.amountMm, closeTo(1.2, 1e-9));
      expect(r.raining, isFalse);
      // 1.5.0: on the 12-hour clock (the default).
      expect(rainLine(f, now: DateTime.utc(2026, 11, 28, 6, 35)), 'Rain 80 % from about 12:30 PM, about 1.2 mm');
      // Not within the window, or below the chance asked for: no rain.
      expect(f.rainOutlook(DateTime(2026, 11, 28, 12, 5), within: const Duration(minutes: 15)), isNull);
      expect(f.rainOutlook(DateTime(2026, 11, 28, 12, 5), minChance: 90), isNull);
    });

    test('without 15-minute steps the hourly forecast is used', () {
      final j = _answer()..remove('minutely_15');
      final hourly = Forecast.fromApi(j);
      final r = hourly.rainOutlook(DateTime(2026, 11, 28, 12, 10))!;
      expect(r.start, DateTime(2026, 11, 28, 13));
      expect(r.chance, 75);
    });

    test('greeting follows the time of day', () {
      expect(greetingFor(7), 'Good morning');
      expect(greetingFor(13), 'Good afternoon');
      expect(greetingFor(19), 'Good evening');
      expect(greetingFor(23), 'Good night');
      expect(greetingFor(3), 'Good night');
    });
  });

  group('Open-Meteo client', () {
    test('asks for the forecast of the place and reads it', () async {
      Uri? asked;
      final c = OpenMeteoClient(client: MockClient((req) async {
        asked = req.url;
        return http.Response(jsonEncode(_answer()), 200);
      }));
      final f = await c.forecast(10, 20);
      expect(f.current!.temperature, 27.4);
      expect(asked!.host, 'api.open-meteo.com');
      expect(asked!.queryParameters['latitude'], '10.0000');
      expect(asked!.queryParameters['timezone'], 'auto');
      expect(asked!.queryParameters['minutely_15'], contains('precipitation_probability'));
    });

    test('place search, and errors in plain words', () async {
      final c = OpenMeteoClient(client: MockClient((req) async {
        if (req.url.host.startsWith('geocoding')) {
          return http.Response(
            jsonEncode({
              'results': [
                {'name': 'Sample Town', 'latitude': 10.5, 'longitude': 20.5, 'admin1': 'Sample State', 'country': 'Sampleland'},
                {'name': 'Broken'},
              ],
            }),
            200,
          );
        }
        return http.Response('{"error":true,"reason":"Latitude must be in range"}', 400);
      }));
      final found = await c.search('Sample');
      expect(found.single.name, 'Sample Town');
      expect(found.single.region, 'Sample State, Sampleland');
      expect(await c.search('x'), isEmpty, reason: 'one letter is not searched');
      expect(() => c.forecast(999, 0), throwsA(isA<WeatherException>()));
    });
  });

  test('places, main place and the forecast cache', () async {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final repo = WeatherRepository(db);
    final a = repo.add(const GeoResult(name: 'Place A', region: 'R', latitude: 1, longitude: 2));
    final b = repo.add(const GeoResult(name: 'Place B', region: 'R', latitude: 3, longitude: 4));
    expect(repo.places().map((p) => p.name), ['Place A', 'Place B']);
    repo.makeMain(b.id);
    expect(repo.places().first.id, b.id);
    final f = Forecast.fromApi(_answer(), fetchedAt: DateTime(2026, 11, 28, 12));
    repo.putCache(a.id, f);
    expect(repo.cached(a.id)!.current!.temperature, 27.4);
    expect(repo.cached(a.id)!.fetchedAt, DateTime(2026, 11, 28, 12));
    repo.delete(a.id);
    expect(repo.cached(a.id), isNull);

    // The service shows the cache at once and refreshes an old forecast.
    var calls = 0;
    final service = WeatherService(
      db: db,
      repo: repo,
      client: OpenMeteoClient(client: MockClient((_) async {
        calls++;
        return http.Response(jsonEncode(_answer()), 200);
      })),
    );
    repo.putCache(b.id, f);
    service.start();
    expect(service.main!.forecast!.fetchedAt, DateTime(2026, 11, 28, 12), reason: 'cache first');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(calls, 1, reason: 'the cached forecast is old, so it is fetched again');
    expect(service.main!.forecast!.fetchedAt.isAfter(DateTime(2026, 11, 28, 12)), isTrue);
    await service.refresh();
    expect(calls, 1, reason: 'a fresh forecast is not fetched again');
    service.dispose();
  });

  test('weather places, disk meters and shared settings reach the other device', () async {
    final a = AppServices.forTesting(secrets: MemorySecretStore());
    final b = AppServices.forTesting(secrets: MemorySecretStore());
    addTearDown(() {
      a.dispose();
      b.dispose();
    });
    final store = MemorySyncStore();
    final key = Uint8List.fromList(SyncCrypto.randomBytes(32));
    final place = a.weatherRepo.add(const GeoResult(name: 'Place A', region: 'R', latitude: 1.25, longitude: 2.5));
    final srv = a.newServer(name: 'storage', host: '192.168.1.11', username: 'admin', authMethod: AuthMethod.password);
    a.saveServer(srv.copyWith(diskMeters: const [DiskMeter(mount: '/mnt/usb', label: 'External HDD')]), isNew: true);
    a.db.db.execute("INSERT INTO shared_settings (key, value, updated_at) VALUES ('quiet.start', '23:00', 1)");

    await a.syncEngine.run(store, key: key, deviceId: 'aaaaaaaa-0000-4000-8000-000000000001', deviceName: 'Phone', platform: 'test');
    await b.syncEngine.run(store, key: key, deviceId: 'bbbbbbbb-0000-4000-8000-000000000002', deviceName: 'PC', platform: 'test');

    final got = b.weatherRepo.place(place.id)!;
    expect(got.name, 'Place A');
    expect(got.latitude, 1.25);
    expect(b.servers.get(srv.id)!.diskMeters, [const DiskMeter(mount: '/mnt/usb', label: 'External HDD')]);
    expect(b.db.db.select("SELECT value FROM shared_settings WHERE key = 'quiet.start'").single['value'], '23:00');

    // Removing the place on one device removes it on the other.
    a.weatherRepo.delete(place.id);
    await a.syncEngine.run(store, key: key, deviceId: 'aaaaaaaa-0000-4000-8000-000000000001', deviceName: 'Phone', platform: 'test');
    await b.syncEngine.run(store, key: key, deviceId: 'bbbbbbbb-0000-4000-8000-000000000002', deviceName: 'PC', platform: 'test');
    expect(b.weatherRepo.place(place.id), isNull);
  });
}
