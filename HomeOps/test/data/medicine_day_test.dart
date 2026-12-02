import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/companion_repository.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/medication_repository.dart';
import 'package:homeops/services/companion/companion_engine.dart';
import 'package:homeops/services/companion/companion_models.dart';

/// Saturday 28 November 2026 (and the night after with day: 29).
DateTime at(int h, int m, {int s = 0, int day = 28}) => DateTime(2026, 11, day, h, m, s);

/// 1.6.0 (owner): "only show the unlogged medications 3 hours before the log
/// time, show morning medication from 6am ... night medication show it up in
/// overview only after 7pm, after logging it make it disappear ... do not
/// reset the current day's medications at 11:59PM. make it reset at 2:00am
/// next day".
void main() {
  late AppDatabase db;
  late MedicationRepository meds;
  setUp(() {
    db = AppDatabase.inMemory();
    meds = MedicationRepository(db);
  });
  tearDown(() => db.close());

  test('the medicine day starts at 2:00 AM', () {
    expect(MedicationRepository.doseDay(at(23, 59)), '2026-11-28');
    expect(MedicationRepository.doseDay(at(0, 40, day: 29)), '2026-11-28');
    expect(MedicationRepository.doseDay(at(1, 59, s: 59, day: 29)), '2026-11-28');
    expect(MedicationRepository.doseDay(at(2, 0, day: 29)), '2026-11-29');
    expect(MedicationRepository.doseDate(at(1, 30, day: 29)), DateTime(2026, 11, 28));
  });

  test('a dose logged after midnight counts for the evening before; entryIdsAround sees it', () {
    final m = meds.create(name: 'Test medicine', slots: const [DoseSlot.night]);
    meds.logDose(m.id, DoseSlot.night, at: at(0, 40, day: 29));
    final id = DoseEntry.entryId(m.id, '2026-11-28', DoseSlot.night);
    expect(meds.day('2026-11-28').keys, [id]);
    expect(meds.day('2026-11-29'), isEmpty);
    expect(meds.entryIdsAround(at(0, 41, day: 29)), contains(id));
    expect(meds.entryIdsAround(at(23, 0)), contains(id));
    expect(meds.entryIdsAround(at(12, 0, day: 30)), isNot(contains(id)), reason: 'only the day before to the day after');
  });

  test('a show time before 2:00 AM is the night after', () {
    expect(doseShowTime(DateTime(2026, 11, 28), '19:00'), at(19, 0));
    expect(doseShowTime(DateTime(2026, 11, 28), '01:00'), at(1, 0, day: 29));
  });

  group('"Today" shows a dose', () {
    late Medication m;
    setUp(() => m = meds.create(name: 'Test medicine', slots: const [DoseSlot.morning, DoseSlot.night]));

    List<DoseSlot> shown(DateTime now, {Map<DoseSlot, String> showFrom = const {}}) => [
          for (final (_, slot) in dosesShownAt(
            meds.all(),
            meds.day(MedicationRepository.doseDay(now)),
            day: MedicationRepository.doseDay(now),
            dayDate: MedicationRepository.doseDate(now),
            now: now,
            showFrom: showFrom,
          ))
            slot,
        ];

    test('morning from 06:00, night from 19:00, the night one until 2:00 AM', () {
      expect(shown(at(5, 59)), isEmpty);
      expect(shown(at(6, 0)), [DoseSlot.morning]);
      expect(shown(at(18, 59)), [DoseSlot.morning], reason: 'not logged yet: still there');
      expect(shown(at(19, 0)), [DoseSlot.morning, DoseSlot.night]);
      expect(shown(at(1, 30, day: 29)), [DoseSlot.morning, DoseSlot.night], reason: 'still the 28th');
      expect(shown(at(2, 0, day: 29)), isEmpty, reason: 'a new medicine day, before 06:00');
    });

    test('a logged dose stays 4 seconds, then goes', () {
      meds.logDose(m.id, DoseSlot.morning, at: at(6, 10));
      expect(shown(at(6, 10, s: 3)), [DoseSlot.morning]);
      expect(shown(at(6, 10, s: 4)), isEmpty);
      expect(shown(at(20, 0)), [DoseSlot.night]);
      meds.logDose(m.id, DoseSlot.night, at: at(0, 20, day: 29));
      expect(shown(at(0, 20, s: 5, day: 29)), isEmpty);
    });

    test('his own show times (synced setting)', () {
      expect(shown(at(7, 0), showFrom: const {DoseSlot.morning: '07:30'}), isEmpty);
      expect(shown(at(7, 30), showFrom: const {DoseSlot.morning: '07:30'}), [DoseSlot.morning]);
    });

    test('the next change: a show time, a logged dose leaving, or 2:00 AM', () {
      DateTime next(DateTime now) => nextDoseChange(
            meds.all(),
            meds.day(MedicationRepository.doseDay(now)),
            day: MedicationRepository.doseDay(now),
            dayDate: MedicationRepository.doseDate(now),
            now: now,
            showFrom: const {},
          );
      expect(next(at(5, 0)), at(6, 0));
      expect(next(at(6, 5)), at(19, 0));
      meds.logDose(m.id, DoseSlot.morning, at: at(6, 10));
      expect(next(at(6, 10, s: 1)), at(6, 10, s: 4));
      expect(next(at(20, 0)), at(2, 0, day: 29));
    });
  });

  group('the night reminder', () {
    late SharedSettings shared;
    late CompanionRepository repo;
    late Medication m;
    setUp(() {
      shared = SharedSettings(db);
      repo = CompanionRepository(db, shared)..ensureDefaults(now: at(6, 0));
      m = meds.create(name: 'Test medicine', slots: const [DoseSlot.night]);
    });

    CompanionDecision step(DateTime now) {
      final ctx = CompanionContext(now: now, quiet: shared.quietHours, medicines: meds.all(includeInactive: false), dosesToday: meds.entryIdsAround(now));
      final existing = {for (final x in repo.history(since: now.subtract(const Duration(days: 3)))) x.id: x};
      final d = CompanionEngine.decide(repo.rules(), ctx, existing);
      for (final p in d.create) {
        repo.upsertMessage(p.toMessage(now));
      }
      for (final e in d.resolve.entries) {
        repo.upsertMessage(repo.message(e.key)!.copyWith(state: MessageState.resolved, stateAt: now));
      }
      return d;
    }

    String nightReminder() => step(at(21, 31)).create.where((p) => p.rule.kind == RuleKind.medicine).single.key;

    test('stays open after midnight and goes when the dose is logged at 00:40', () {
      final id = nightReminder();
      expect(step(at(0, 40, day: 29)).resolve, isNot(contains(id)));
      expect(repo.message(id)!.state.open, isTrue);
      meds.logDose(m.id, DoseSlot.night, at: at(0, 40, day: 29));
      expect(step(at(0, 41, day: 29)).resolve[id], 'Logged');
    });

    test('ends at 2:00 AM when nothing was logged', () {
      final id = nightReminder();
      expect(step(at(1, 59, day: 29)).resolve, isNot(contains(id)));
      expect(step(at(2, 1, day: 29)).resolve[id], 'Day over');
    });
  });
}
