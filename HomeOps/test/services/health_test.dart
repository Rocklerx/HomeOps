import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/companion_repository.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/medication_repository.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/services/health/health_service.dart';
import 'package:homeops/services/health/signing_check.dart';

/// Waits (real time) until [ok].
Future<void> _until(bool Function() ok) async {
  for (var i = 0; i < 200 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// 1.5.0: Apple Health (sleep and Medications) as HomeOps reads it; the
/// iPhone side is a stand-in channel with made-up records.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime(2026, 12, 1);
  SleepSample s(int h1, int m1, int h2, int m2, SleepStage st, {int startDay = 0, int endDay = 0}) =>
      SleepSample(start: DateTime(2026, 11, 30 + startDay, h1, m1), end: DateTime(2026, 11, 30 + endDay, h2, m2), stage: st);

  test('a night with stages (Apple Watch): stages count, overlaps once, the window is 6 PM to 2 PM', () {
    final samples = [
      s(23, 0, 7, 30, SleepStage.inBed, endDay: 1),
      s(23, 20, 1, 0, SleepStage.core, endDay: 1),
      s(0, 30, 1, 30, SleepStage.core, startDay: 1, endDay: 1), // overlaps the core above
      s(1, 30, 2, 30, SleepStage.deep, startDay: 1, endDay: 1),
      s(2, 30, 3, 0, SleepStage.awake, startDay: 1, endDay: 1),
      s(3, 0, 4, 0, SleepStage.rem, startDay: 1, endDay: 1),
      s(4, 0, 7, 0, SleepStage.core, startDay: 1, endDay: 1),
      // The iPhone's own "asleep" for the same time does not count twice.
      s(23, 30, 7, 0, SleepStage.asleep, endDay: 1),
      // The evening before 6 PM belongs to another night.
      s(15, 0, 16, 0, SleepStage.core),
    ];
    final n = HealthService.summarize(day, samples)!;
    expect(n.day, '2026-12-01');
    expect(n.start, DateTime(2026, 11, 30, 23, 20));
    expect(n.end, DateTime(2026, 12, 1, 7));
    expect(n.core, 130 + 180); // 23:20-01:30 and 04:00-07:00
    expect(n.deep, 60);
    expect(n.rem, 60);
    expect(n.awake, 30);
    expect(n.asleep, 130 + 60 + 60 + 180);
    expect(n.inBed, 8 * 60 + 30);
    expect(n.staged, isTrue);
    // Saved and read back.
    expect(SleepNight.fromJson(n.toJson())!.asleep, n.asleep);
  });

  test('a night from the iPhone alone (no stages)', () {
    final n = HealthService.summarize(day, [s(23, 45, 6, 50, SleepStage.asleep, endDay: 1), s(23, 30, 7, 0, SleepStage.inBed, endDay: 1)])!;
    expect(n.asleep, 7 * 60 + 5);
    expect(n.staged, isFalse);
    expect(HealthService.summarize(DateTime(2026, 12, 5), [s(23, 45, 6, 50, SleepStage.asleep, endDay: 1)]), isNull);
  });

  group('the service', () {
    late AppDatabase db;
    late MedicationRepository meds;
    late HealthService h;
    final calls = <MethodCall>[];
    const channel = MethodChannel('test/health');
    var doses = <Map<String, Object?>>[];
    var entitled = 'yes';
    Map<String, Object?> medsAnswer = {'ok': true};

    setUp(() {
      db = AppDatabase.inMemory();
      meds = MedicationRepository(db);
      calls.clear();
      doses = [];
      entitled = 'yes';
      medsAnswer = {'ok': true};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c);
        switch (c.method) {
          case 'available':
            return {'health': true, 'medications': true, 'entitled': entitled};
          case 'authorize':
            return {'ok': true};
          case 'authorizeMedications':
            return medsAnswer;
          case 'sleep':
            return [
              {'start': DateTime(2026, 11, 30, 23, 10).millisecondsSinceEpoch, 'end': DateTime(2026, 12, 1, 6, 40).millisecondsSinceEpoch, 'value': 1, 'source': 'iPhone'},
            ];
          case 'doses':
            return doses;
        }
        return null;
      });
      h = HealthService(shared: SharedSettings(db), settings: SettingsRepository(db), meds: meds, channel: channel, supported: true, clock: () => DateTime(2026, 12, 1, 9));
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      h.dispose();
      db.close();
    });

    test('connect reads the nights; they are kept as a synced setting', () async {
      await h.start();
      expect(h.status.value.available, isTrue);
      expect(h.status.value.on, isFalse, reason: 'nothing is read before the owner connects');
      expect(calls.map((c) => c.method), ['available']);
      await h.connect();
      expect(h.status.value.on, isTrue);
      expect(h.status.value.error, isNull);
      // 1.5.1: sleep first, then the medications, each on its own.
      expect(calls.map((c) => c.method), ['available', 'authorize', 'authorizeMedications', 'sleep', 'doses']);
      expect(SettingsRepository(db).all()[HealthService.stepKey], '', reason: 'every step finished');
      final last = h.lastNight()!;
      expect(last.day, '2026-12-01');
      expect(last.asleep, 7 * 60 + 30);
      expect(SharedSettings(db).get(HealthService.sleepKey), contains('2026-12-01'));
    });

    // 1.6.0: "its showing 'the copy of homeops was installed without the
    // apple health permission ...' but infact i installed the -health-test
    // ipa only". The signature decides; Apple Health is asked anyway and its
    // own answer is shown.
    test('without the permission in the signature, Connect still asks Apple Health and shows its answer', () async {
      entitled = 'yes'; // the profile as the iPhone side read it
      h.dispose();
      h = HealthService(
        shared: SharedSettings(db),
        settings: SettingsRepository(db),
        meds: meds,
        channel: channel,
        supported: true,
        clock: () => DateTime(2026, 12, 1, 9),
        signing: () async => const SigningCheck(profileFound: true, profile: false, signature: false),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c);
        if (c.method == 'authorize') return {'ok': false, 'error': 'Missing com.apple.developer.healthkit entitlement.'};
        return {'health': true, 'medications': true, 'entitled': entitled};
      });
      await h.start();
      expect(h.status.value.entitled, 'no', reason: 'the signature wins over the profile answer');
      expect(h.status.value.signing, contains('no Apple Health'));
      await h.connect();
      expect(calls.map((c) => c.method), ['available', 'authorize']);
      expect(h.status.value.on, isFalse);
      expect(h.status.value.error, contains('Sideloadly'));
      expect(SettingsRepository(db).all()[HealthService.stepKey], '', reason: 'the step finished');
    });

    test('a signature with Apple Health is "yes" whatever the profile reading said', () async {
      entitled = 'no';
      h.dispose();
      h = HealthService(
        shared: SharedSettings(db),
        settings: SettingsRepository(db),
        meds: meds,
        channel: channel,
        supported: true,
        clock: () => DateTime(2026, 12, 1, 9),
        signing: () async => const SigningCheck(profileFound: true, profile: true, signature: true),
      );
      await h.start();
      expect(h.status.value.entitled, 'yes');
      await h.connect();
      expect(h.status.value.on, isTrue);
    });

    test('the medications step failing still connects the sleep', () async {
      medsAnswer = {'ok': false, 'error': 'The user canceled.'};
      await h.start();
      await h.connect();
      expect(h.status.value.on, isTrue);
      expect(h.status.value.error, contains('Medications:'));
      expect(h.lastNight(), isNotNull);
    });

    test('HomeOps closed in the middle of a Health step: the next start says where, and does not do it again', () async {
      final settings = SettingsRepository(db);
      // Closed while asking which medications it may read.
      settings.set(HealthService.onKey, '1');
      settings.set(HealthService.stepKey, 'medications-permission');
      await h.start();
      await _until(() => calls.any((c) => c.method == 'sleep'));
      expect(h.status.value.skipMedications, isTrue);
      expect(h.status.value.error, contains('which medications'));
      expect(settings.all()[HealthService.noMedsKey], '1');
      expect(calls.map((c) => c.method), isNot(contains('doses')), reason: 'medications are left out');
      expect(calls.map((c) => c.method), isNot(contains('authorizeMedications')));
      // He tries them again on purpose.
      await h.retryMedications();
      expect(h.status.value.skipMedications, isFalse);
      expect(calls.map((c) => c.method), contains('authorizeMedications'));

      // Closed while reading the sleep: off, nothing read by itself.
      final db2 = AppDatabase.inMemory();
      addTearDown(db2.close);
      final s2 = SettingsRepository(db2)
        ..set(HealthService.onKey, '1')
        ..set(HealthService.stepKey, 'reading-sleep');
      final h2 = HealthService(shared: SharedSettings(db2), settings: s2, meds: MedicationRepository(db2), channel: channel, supported: true, clock: () => DateTime(2026, 12, 1, 9));
      addTearDown(h2.dispose);
      calls.clear();
      await h2.start();
      expect(h2.status.value.on, isFalse);
      expect(h2.status.value.error, contains('reading your sleep'));
      expect(s2.all()[HealthService.onKey], '0');
      expect(calls.map((c) => c.method), ['available']);
    });

    test('taken doses of linked medicines go into the medicine log, once, in the right slot', () async {
      final a = meds.create(name: 'Medicine A', slots: [DoseSlot.morning, DoseSlot.night]);
      final b = meds.create(name: 'Medicine B', slots: [DoseSlot.night]);
      doses = [
        {'name': 'Medicine A', 'status': 'taken', 'start': DateTime(2026, 11, 30, 9, 5).millisecondsSinceEpoch, 'scheduled': DateTime(2026, 11, 30, 9).millisecondsSinceEpoch},
        {'name': 'Medicine A', 'status': 'skipped', 'start': DateTime(2026, 11, 30, 21).millisecondsSinceEpoch},
        // A night dose after midnight belongs to the day before.
        {'name': 'Generic name', 'nickname': 'Medicine B', 'status': 'taken', 'start': DateTime(2026, 12, 1, 0, 40).millisecondsSinceEpoch},
        {'name': 'Not linked', 'status': 'taken', 'start': DateTime(2026, 11, 30, 9).millisecondsSinceEpoch},
      ];
      await h.connect();
      expect(h.healthNames(), ['Medicine A', 'Medicine B', 'Not linked']);
      expect(meds.entries(fromDay: '2026-11-01', toDay: '2026-12-31'), isEmpty, reason: 'nothing before the owner links them');

      h.link('Medicine A', a.id);
      h.link('Medicine B', b.id);
      await h.refresh();
      final log = {for (final e in meds.entries(fromDay: '2026-11-01', toDay: '2026-12-31')) e.id: e};
      expect(log.keys.toSet(), {'${a.id}:2026-11-30:morning', '${b.id}:2026-11-30:night'});
      expect(log['${a.id}:2026-11-30:morning']!.takenAt, DateTime(2026, 11, 30, 9, 5));

      // Read again: nothing twice, and the owner's own entries stay.
      meds.logDose(a.id, DoseSlot.night, at: DateTime(2026, 11, 30, 22), day: '2026-11-30');
      await h.refresh();
      expect(meds.entries(fromDay: '2026-11-01', toDay: '2026-12-31'), hasLength(3));
      expect(h.importDoses(HealthService.parseDoses(doses)), 0);
    });

    test('without the Health permission it says why, in plain words', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        if (c.method == 'authorize') return {'ok': false, 'error': 'Missing com.apple.developer.healthkit entitlement.'};
        return {'health': true, 'medications': false};
      });
      await h.start();
      await h.connect();
      expect(h.status.value.on, isFalse);
      expect(h.status.value.error, contains('Health permission'));
    });
  });
}
