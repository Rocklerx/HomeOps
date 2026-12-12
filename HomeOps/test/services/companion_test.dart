import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/companion_repository.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/home_repository.dart';
import 'package:homeops/data/medication_repository.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/companion/background.dart';
import 'package:homeops/services/companion/companion_engine.dart';
import 'package:homeops/services/companion/companion_models.dart';
import 'package:homeops/services/companion/companion_service.dart';
import 'package:homeops/services/companion/notifier.dart';
import 'package:homeops/services/home/home_models.dart';
import 'package:homeops/services/home/home_service.dart';
import 'package:homeops/services/weather/weather.dart';

import '../support/fake_ha.dart';

/// A day for the tests: Saturday 28 November 2026.
DateTime at(int h, int m, {int day = 28}) => DateTime(2026, 11, day, h, m);

class _World {
  _World() : db = AppDatabase.inMemory() {
    shared = SharedSettings(db);
    repo = CompanionRepository(db, shared);
    meds = MedicationRepository(db);
    repo.ensureDefaults(now: at(6, 0));
  }
  final AppDatabase db;
  late final SharedSettings shared;
  late final CompanionRepository repo;
  late final MedicationRepository meds;

  CompanionContext ctx(DateTime now, {Forecast? forecast, List<ServerHealth> servers = const [], List<DriveStatus> drives = const [], List<HomeDeviceHealth>? home}) => CompanionContext(
        now: now,
        quiet: shared.quietHours,
        medicines: meds.all(includeInactive: false),
        dosesToday: meds.day(MedicationRepository.dayOf(now)).keys.toSet(),
        forecast: forecast,
        placeId: forecast == null ? null : 'p1',
        placeName: 'Place A',
        servers: servers,
        drives: drives,
        homeReachable: home != null,
        homeDevices: home ?? const [],
      );

  Map<String, AppMessage> existing(DateTime now) => {for (final m in repo.history(since: now.subtract(const Duration(days: 3)))) m.id: m};

  /// Runs the rules once the way the service does (create + resolve).
  /// [home]: the Home page's devices (null: Home Assistant not reachable).
  CompanionDecision step(DateTime now, {Forecast? forecast, List<ServerHealth> servers = const [], List<DriveStatus> drives = const [], List<HomeDeviceHealth>? home}) {
    final d = CompanionEngine.decide(repo.rules(), ctx(now, forecast: forecast, servers: servers, drives: drives, home: home), existing(now));
    for (final p in d.create) {
      repo.upsertMessage(p.toMessage(now));
    }
    for (final e in d.resolve.entries) {
      repo.upsertMessage(repo.message(e.key)!.copyWith(state: MessageState.resolved, stateAt: now));
    }
    return d;
  }
}

Forecast _rainAt(String start, {int chance = 80, bool rainingNow = false}) => Forecast.fromApi({
      'utc_offset_seconds': DateTime(2026, 11, 28).timeZoneOffset.inSeconds,
      'current': {'time': '2026-11-28T12:00', 'temperature_2m': 25, 'precipitation': rainingNow ? 1.0 : 0.0, 'weather_code': rainingNow ? 63 : 2, 'is_day': 1},
      'minutely_15': {
        'time': ['2026-11-28T12:00', '2026-11-28T12:15', '2026-11-28T12:30', '2026-11-28T12:45'],
        'precipitation': [for (final t in ['12:00', '12:15', '12:30', '12:45']) t == start ? 1.5 : 0.0],
        'precipitation_probability': [for (final t in ['12:00', '12:15', '12:30', '12:45']) t == start ? chance : 5],
      },
      'daily': {
        'time': ['2026-11-28', '2026-11-29'],
        'weather_code': [61, 3],
        'temperature_2m_max': [31.0, 30.0],
        'temperature_2m_min': [24.0, 23.0],
        'precipitation_probability_max': [80, 10],
      },
    });

void main() {
  test('default rules are added once with fixed ids, and a deleted one stays deleted', () {
    final w = _World();
    addTearDown(w.db.close);
    final rules = w.repo.rules();
    expect(rules.length, 13);
    expect(rules.first.id, 'default.good_morning');
    // 1.8.0: home devices that go offline.
    expect(w.repo.rule('default.home_device')!.kind, RuleKind.homeDevice);
    expect(rules.where((r) => r.important).map((r) => r.kind), containsAll([RuleKind.medicine, RuleKind.serverOffline, RuleKind.backup]));
    // 1.5.1 (the owner): no "Take a break"; the friendly ones are greetings.
    expect(w.repo.rule('default.break'), isNull);
    expect([for (final r in rules) if (CompanionEngine.isGreeting(r)) r.id], ['default.good_morning', 'default.nice_day', 'default.dinner', 'default.good_night']);
    w.repo.deleteRule('default.nice_day');
    w.repo.ensureDefaults();
    expect(w.repo.rule('default.nice_day'), isNull);
    expect(w.repo.rules().length, 12);
  });

  test('from 1.6 / 1.7 (defaults version 2): the new home device rule is added, his other rules stay as they are', () {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final shared = SharedSettings(db);
    final repo = CompanionRepository(db, shared);
    shared.set('companion.defaults', '2');
    final t = at(6, 0);
    // His rules as he left them: a default he deleted (nice_day) must not come back.
    repo.upsertRule(ReminderRule(id: 'default.dinner', kind: RuleKind.scheduled, title: 'Dinner at eight', times: const ['20:15'], params: const {'greeting': true}, createdAt: t, updatedAt: t));
    repo.ensureDefaults(now: at(12, 1));
    expect(shared.get('companion.defaults'), '3');
    expect(repo.rules().map((r) => r.id), ['default.dinner', 'default.home_device']);
    expect(repo.rule('default.dinner')!.title, 'Dinner at eight');
    final home = repo.rule('default.home_device')!;
    expect(home.param('after', 0), 5);
    expect(home.important, isFalse);
  });

  // 1.8.0 (owner): "push notification for home assistant devices going
  // offline must be introduced".
  test('home device offline: after 5 minutes, one message per device, the same key on every device, resolved when back', () {
    final w = _World();
    addTearDown(w.db.close);
    HomeDeviceHealth dev(String id, bool? up, {DateTime? since}) => HomeDeviceHealth(entityId: id, name: id == 'light.bulb' ? 'Bulb' : 'Socket 3', available: up, since: since);
    // Unavailable for 3 minutes: a short drop does not ring.
    expect(w.step(at(13, 43), home: [dev('light.bulb', false, since: at(13, 40)), dev('switch.socket_3', true)]).create, isEmpty);
    final d = w.step(at(13, 46), home: [dev('light.bulb', false, since: at(13, 40)), dev('switch.socket_3', true)]);
    final msg = d.create.single;
    expect(msg.title, 'Bulb is offline');
    expect(msg.body, 'Home Assistant has not reached it since 1:40 PM.');
    expect(msg.key, 'homedev:off:light.bulb:${at(13, 40).millisecondsSinceEpoch ~/ 60000}', reason: 'Home Assistant\'s time: the same on every device');
    expect(msg.important, isFalse);
    expect(msg.action['open'], 'home');
    // Once only.
    expect(w.step(at(13, 50), home: [dev('light.bulb', false, since: at(13, 40)), dev('switch.socket_3', true)]).create, isEmpty);
    // Home Assistant not reachable from this device: no news, the message stays.
    final away = w.step(at(14, 0));
    expect(away.create, isEmpty);
    expect(away.resolve, isEmpty);
    // A device with no state yet is not offline.
    expect(w.step(at(14, 5), home: [dev('light.bulb', false, since: at(13, 40)), dev('switch.socket_3', null)]).create, isEmpty);
    // Back: resolved, no "back online" message by default.
    final back = w.step(at(14, 20), home: [dev('light.bulb', true, since: at(14, 18)), dev('switch.socket_3', true)]);
    expect(back.resolve.values.single, 'Back online');
    expect(back.create, isEmpty);
    expect(w.repo.open(), isEmpty);

    // With "also when it is back" and a device left out.
    final rule = w.repo.rule('default.home_device')!;
    w.repo.upsertRule(rule.copyWith(params: {...rule.params, 'back': 1, 'skip': ['switch.socket_3']}));
    expect(w.step(at(15, 10), home: [dev('light.bulb', false, since: at(15, 0)), dev('switch.socket_3', false, since: at(15, 0))]).create.single.title, 'Bulb is offline');
    final again = w.step(at(15, 30), home: [dev('light.bulb', true, since: at(15, 29)), dev('switch.socket_3', false, since: at(15, 0))]);
    expect(again.create.single.title, 'Bulb is back online');
    expect(again.create.single.important, isFalse);
  });

  // 1.5.1: the owner does not want Good morning, Take a break, Good night,
  // Remember to eat dinner "and all" as notifications.
  test('from 1.5.0: Take a break goes, the friendly messages become greetings, an automatic scene time stays', () {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final shared = SharedSettings(db);
    final repo = CompanionRepository(db, shared);
    shared.set('companion.defaults', '1');
    final t = at(6, 0);
    ReminderRule r(String id, RuleKind kind, String title, {List<String> times = const [], Map<String, Object?> params = const {}, bool important = false}) =>
        ReminderRule(id: id, kind: kind, title: title, times: times, params: params, important: important, createdAt: t, updatedAt: t);
    repo.upsertRule(r('default.good_morning', RuleKind.scheduled, 'Good morning', times: ['07:30'], params: {'context': 'morning', 'scene': 'good-morning'}));
    repo.upsertRule(r('default.nice_day', RuleKind.scheduled, 'Have a nice day', times: ['09:00']));
    repo.upsertRule(r('default.dinner', RuleKind.scheduled, 'Dinner at eight', times: ['20:15'], important: true));
    repo.upsertRule(r('default.break', RuleKind.breaks, 'Take a break', params: {'every': 120, 'from': '10:00', 'to': '18:00'}));
    repo.upsertRule(r('default.good_night', RuleKind.scheduled, 'Good night', times: ['22:30'], params: {'context': 'night', 'scene': 'good-night', 'auto': true}));
    repo.upsertRule(r('default.medicine_night', RuleKind.medicine, 'Night tablets?', times: ['21:30'], important: true, params: {'slot': 'night'}));
    // An open "Take a break" from before the update.
    repo.upsertMessage(AppMessage(id: 'default.break:20261128:1200', ruleId: 'default.break', kind: RuleKind.breaks, title: 'Take a break', dueAt: at(12, 0), state: MessageState.active, createdAt: at(12, 0), updatedAt: at(12, 0)));

    repo.ensureDefaults(now: at(12, 1));
    expect(shared.get('companion.defaults'), '3');
    expect(repo.rule('default.break'), isNull);
    for (final id in ['default.good_morning', 'default.nice_day', 'default.dinner', 'default.good_night']) {
      final g = repo.rule(id)!;
      expect(CompanionEngine.isGreeting(g), isTrue, reason: id);
      expect(g.paramText('scene', ''), isEmpty, reason: '$id offers no scene any more');
      expect(g.important, isFalse);
    }
    // His own changes stay (title, time).
    expect(repo.rule('default.dinner')!.title, 'Dinner at eight');
    expect(repo.rule('default.dinner')!.times, ['20:15']);
    expect(repo.rule('default.good_morning')!.paramText('context', ''), 'morning');
    // "Run it by itself" was automation, not a notification: kept.
    final auto = repo.rule('default.good_night.scene')!;
    expect(auto.paramText('scene', ''), 'good-night');
    expect(auto.paramFlag('auto', false), isTrue);
    expect(auto.times, ['22:30']);
    expect(repo.rule('default.good_morning.scene'), isNull, reason: 'it only reminded');
    expect(repo.rule('default.medicine_night')!.important, isTrue, reason: 'other rules unchanged');
    // 1.8.0: plus the new "home device offline".
    expect(repo.rules().length, 7);
    expect(repo.rule('default.home_device'), isNotNull);
    // No second run.
    repo.ensureDefaults(now: at(12, 2));
    expect(repo.rules().length, 7);
    // The open "Take a break" goes with its rule.
    final existing = {for (final m in repo.history(since: at(0, 0))) m.id: m};
    final d = CompanionEngine.decide(repo.rules(), CompanionContext(now: at(12, 3)), existing);
    expect(d.resolve['default.break:20261128:1200'], 'Rule removed');
  });

  // 1.4.0: scenes can run at a time or at sunrise / sunset.
  test('a scene time can follow sunset; "run by itself" travels with the message', () {
    final w = _World();
    addTearDown(w.db.close);
    final f = Forecast.fromApi({
      'utc_offset_seconds': DateTime(2026, 11, 28).timeZoneOffset.inSeconds,
      'current': {'time': '2026-11-28T12:00', 'temperature_2m': 25, 'precipitation': 0.0, 'weather_code': 2, 'is_day': 1},
      'daily': {
        'time': ['2026-11-28', '2026-11-29'],
        'weather_code': [3, 3],
        'temperature_2m_max': [30.0, 30.0],
        'temperature_2m_min': [24.0, 24.0],
        'precipitation_probability_max': [10, 10],
        'sunrise': ['2026-11-28T06:12', '2026-11-29T06:13'],
        'sunset': ['2026-11-28T17:41', '2026-11-29T17:41'],
      },
    });
    final r = ReminderRule(
      id: 'scene.1',
      kind: RuleKind.scheduled,
      title: 'Evening lights',
      params: const {'scene': 'evening', 'sun': 'sunset', 'offset': -15, 'auto': true},
      createdAt: at(6, 0),
      updatedAt: at(6, 0),
    );
    final planned = CompanionEngine.plan([r], w.ctx(at(12, 0), forecast: f), at(12, 0), at(23, 59));
    expect(planned.single.dueAt, at(17, 26));
    expect(planned.single.action, {'scene': 'evening', 'auto': true});
    // Without a weather place there is no sunset time, so nothing is planned.
    expect(CompanionEngine.plan([r], w.ctx(at(12, 0)), at(12, 0), at(23, 59)), isEmpty);
    expect(CompanionEngine.sunTime(f, at(0, 0, day: 29), 'sunrise', 30), '06:43');
    // A time that would move to another day is not used.
    expect(CompanionEngine.sunTime(f, at(0, 0), 'sunrise', -400), isNull);
    // 1.5.1: the default Good night is a greeting, not a message.
    expect(CompanionEngine.plan(w.repo.rules(), w.ctx(at(12, 0)), at(22, 0), at(23, 0)).where((p) => p.rule.id == 'default.good_night'), isEmpty);
  });

  test('quiet hours across midnight', () {
    const q = QuietHours(start: '23:00', end: '07:00');
    expect(q.contains(at(23, 30)), isTrue);
    expect(q.contains(at(3, 0)), isTrue);
    expect(q.contains(at(7, 0)), isFalse);
    expect(q.contains(at(12, 0)), isFalse);
    expect(q.endAfter(at(23, 30)), at(7, 0, day: 29));
    expect(q.endAfter(at(3, 0)), at(7, 0));
    expect(q.endAfter(at(12, 0)), at(12, 0));
    expect(const QuietHours(enabled: false).contains(at(3, 0)), isFalse);
  });

  test('medicine reminder: only while a dose is open; logging it resolves the message', () {
    final w = _World();
    addTearDown(w.db.close);
    // No medicines: nothing.
    expect(w.step(at(9, 31)).create, isEmpty);
    final m = w.meds.create(name: 'Medicine A', dose: '1 tablet', slots: [DoseSlot.morning]);
    final d = w.step(at(9, 31));
    expect(d.create.single.key, 'default.medicine_morning:20261128:0930');
    expect(d.create.single.body, 'Medicine A · 1 tablet');
    expect(d.create.single.important, isTrue);
    expect(d.create.single.repeatMinutes, 15);
    // The same minute again: no second message.
    expect(w.step(at(9, 32)).create, isEmpty);
    // The dose is logged (on any device): the message is resolved.
    w.meds.logDose(m.id, DoseSlot.morning, at: at(9, 40));
    final after = w.step(at(9, 41));
    expect(after.resolve.keys, ['default.medicine_morning:20261128:0930']);
    expect(w.repo.open(), isEmpty);
  });

  test('"Done" on a medicine notification logs the open doses of that slot', () async {
    final w = _World();
    addTearDown(w.db.close);
    final a = w.meds.create(name: 'A', slots: [DoseSlot.night]);
    final b = w.meds.create(name: 'B', slots: [DoseSlot.night]);
    w.meds.logDose(a.id, DoseSlot.night, at: at(21, 0));
    w.step(at(21, 31));
    String medicineKey() => w.repo.open().where((m) => m.kind == RuleKind.medicine).single.id;
    final key = medicineKey();
    await applyNoteAction(w.repo, w.meds, key, NoteActions.done, at(21, 35));
    final today = w.meds.day('2026-11-28');
    expect(today.keys, containsAll([DoseEntry.entryId(a.id, '2026-11-28', DoseSlot.night), DoseEntry.entryId(b.id, '2026-11-28', DoseSlot.night)]));
    expect(today[DoseEntry.entryId(a.id, '2026-11-28', DoseSlot.night)]!.takenAt, at(21, 0), reason: 'already logged doses keep their time');
    expect(w.repo.message(key)!.state, MessageState.done);
    // Snooze and skip.
    w.step(at(21, 31, day: 29));
    final next = medicineKey();
    final until = await applyNoteAction(w.repo, w.meds, next, NoteActions.snooze, at(21, 40, day: 29));
    expect(until, at(21, 50, day: 29));
    expect(w.repo.message(next)!.state, MessageState.snoozed);
    final woke = CompanionEngine.decide(w.repo.rules(), w.ctx(at(21, 51, day: 29)), w.existing(at(21, 51, day: 29)));
    expect(woke.wake.single.id, next, reason: 'a snoozed message rings again');
  });

  test('a message at a set time appears once, only near its time', () {
    final w = _World();
    addTearDown(w.db.close);
    w.repo.upsertRule(ReminderRule(id: 'custom.1', kind: RuleKind.scheduled, title: 'Water the plants', times: const ['07:30'], createdAt: at(6, 0), updatedAt: at(6, 0)));
    final d = w.step(at(7, 31));
    expect(d.create.map((p) => p.rule.id), ['custom.1'], reason: 'the greetings make no messages');
    expect(w.step(at(7, 40)).create, isEmpty);
    // Opening the app at 10:00 does not show an old message.
    final w2 = _World();
    addTearDown(w2.db.close);
    w2.repo.upsertRule(ReminderRule(id: 'custom.1', kind: RuleKind.scheduled, title: 'Water the plants', times: const ['07:30'], createdAt: at(6, 0), updatedAt: at(6, 0)));
    expect(w2.step(at(10, 0)).create, isEmpty);
  });

  // 1.5.1: shown "below Good afternoon greeting or instead of" it.
  test('greetings: the friendly messages are the greeting of "Today", for 3 hours or until the next one', () {
    final w = _World();
    addTearDown(w.db.close);
    final f = _rainAt('12:30');
    GreetingLine? g(DateTime now, {Forecast? forecast}) => CompanionEngine.greetingAt(w.repo.rules(), w.ctx(now, forecast: forecast));
    // Saturday 28 November.
    expect(g(at(7, 0)), isNull, reason: 'none yet: "Good morning" from the clock');
    final morning = g(at(7, 31), forecast: f)!;
    expect(morning.title, 'Good morning');
    expect(morning.at, at(7, 30));
    expect(morning.body, contains('31° / 24°'), reason: 'with what the day brings');
    expect(g(at(10, 29))!.title, 'Good morning', reason: 'no "Have a nice day" on Saturdays');
    expect(g(at(10, 31)), isNull, reason: 'three hours later: "Good morning" from the clock again');
    // Monday 30 November: "Have a nice day" takes over at 09:00.
    expect(g(at(9, 5, day: 30))!.title, 'Have a nice day');
    expect(g(at(20, 10))!.title, 'Remember to eat dinner');
    final night = g(at(22, 40), forecast: f)!;
    expect(night.title, 'Good night');
    expect(night.body, contains('Tomorrow:'));
    expect(g(at(0, 40, day: 29))!.title, 'Good night', reason: 'still after midnight');
    expect(g(at(1, 31, day: 29)), isNull);
    // A greeting of his own, with its own text; switched off = not shown.
    w.repo.upsertRule(ReminderRule(id: 'custom.g', kind: RuleKind.scheduled, title: 'Time for a walk', body: 'Before it gets dark', times: const ['16:00'], params: const {'greeting': true}, createdAt: at(6, 0), updatedAt: at(6, 0)));
    expect(g(at(16, 5))!.body, 'Before it gets dark');
    w.repo.upsertRule(w.repo.rule('custom.g')!.copyWith(enabled: false));
    expect(g(at(16, 5)), isNull);
    // Never a message or a planned notification, and an old open one goes.
    expect(w.step(at(7, 31), forecast: f).create, isEmpty);
    expect(CompanionEngine.plan(w.repo.rules(), w.ctx(at(6, 0)), at(6, 0), at(23, 59)).where((p) => CompanionEngine.isGreeting(p.rule)), isEmpty);
    w.repo.upsertMessage(AppMessage(id: 'default.dinner:20261128:2000', ruleId: 'default.dinner', kind: RuleKind.scheduled, title: 'Remember to eat dinner', dueAt: at(20, 0), state: MessageState.active, createdAt: at(20, 0), updatedAt: at(20, 0)));
    expect(w.step(at(20, 5)).resolve.keys, contains('default.dinner:20261128:2000'));
  });

  test('take a break (a rule kind for his own rules): every two hours inside the window, on weekdays only', () {
    final w = _World();
    addTearDown(w.db.close);
    final breaks = ReminderRule(
      id: 'custom.break',
      kind: RuleKind.breaks,
      title: 'Stretch',
      days: const [1, 2, 3, 4, 5],
      params: const {'every': 120, 'from': '10:00', 'to': '18:00'},
      createdAt: at(6, 0),
      updatedAt: at(6, 0),
    );
    final monday = DateTime(2026, 11, 30);
    final planned = CompanionEngine.plan([breaks], w.ctx(monday), monday, DateTime(2026, 11, 30, 23, 59));
    expect(planned.map((p) => p.dueAt.hour), [12, 14, 16, 18]);
    expect(CompanionEngine.plan([breaks], w.ctx(at(0, 0)), at(0, 0), at(23, 59)), isEmpty, reason: 'Saturday');
  });

  test('rain: one message per rain spell, resolved when it rains or the rain is gone', () {
    final w = _World();
    addTearDown(w.db.close);
    final f = _rainAt('12:30');
    final d = w.step(at(12, 5), forecast: f);
    final rain = d.create.where((p) => p.rule.kind == RuleKind.rain).single;
    expect(rain.title, 'Rain is expected soon');
    // 1.5.0: messages use the 12-hour clock (the default).
    expect(rain.body, 'Place A: 80 % from about 12:30 PM, about 1.5 mm');
    expect(w.step(at(12, 6), forecast: f).create.where((p) => p.rule.kind == RuleKind.rain), isEmpty, reason: 'same spell');
    // It starts raining: the warning is no longer needed.
    final raining = w.step(at(12, 31), forecast: _rainAt('12:30', rainingNow: true));
    expect(raining.resolve.keys.single, startsWith('rain:p1:'));
    // A new spell within three hours does not ring again.
    expect(w.step(at(12, 40), forecast: _rainAt('12:45')).create.where((p) => p.rule.kind == RuleKind.rain), isEmpty);
    // Below the chance asked for: nothing.
    final w2 = _World();
    addTearDown(w2.db.close);
    expect(w2.step(at(12, 5), forecast: _rainAt('12:30', chance: 40)).create.where((p) => p.rule.kind == RuleKind.rain), isEmpty);
  });

  test('server offline: after 10 minutes, merged, never when nothing is reachable, resolved when back', () {
    final w = _World();
    addTearDown(w.db.close);
    ServerHealth s(String id, bool? online, {DateTime? since}) => ServerHealth(id: id, name: id.toUpperCase(), online: online, since: since);
    // Offline for 5 minutes: not yet.
    expect(w.step(at(13, 45), servers: [s('a', true), s('c1', false, since: at(13, 40))]).create, isEmpty);
    final d = w.step(at(13, 51), servers: [s('a', true), s('c1', false, since: at(13, 40))]);
    final msg = d.create.single;
    expect(msg.title, 'C1 is offline');
    expect(msg.body, 'C1 · since 1:40 PM');
    expect(msg.important, isTrue);
    // A second server goes down: one message for both replaces the first.
    final two = w.step(at(14, 10), servers: [s('a', false, since: at(13, 58)), s('b', true), s('c1', false, since: at(13, 40))]);
    expect(two.create.single.title, '2 servers are offline');
    expect(two.resolve.keys.single, msg.key);
    // Every server unreachable: this device is offline, no alarm.
    final none = w.step(at(14, 30), servers: [s('a', false, since: at(13, 58)), s('b', false, since: at(14, 15)), s('c1', false, since: at(13, 40))]);
    expect(none.create, isEmpty);
    expect(none.resolve, isNotEmpty);
    // Back online.
    w.step(at(14, 40), servers: [s('a', false, since: at(13, 58)), s('b', true), s('c1', true)]);
    final back = w.step(at(15, 0), servers: [s('a', true), s('b', true), s('c1', true)]);
    expect(back.resolve.values, contains('Back online'));
    expect(w.repo.open(), isEmpty);
  });

  test('the background check (Android, the iPhone) reads Home Assistant\'s devices and tells of one that is offline', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final shared = SharedSettings(db);
    CompanionRepository(db, shared).ensureDefaults(now: DateTime.now());
    shared.quietHours = const QuietHours(enabled: false);
    final ha = FakeHomeAssistant(token: 'tok');
    await ha.start();
    addTearDown(ha.stop);
    ha.put('light.bulb', 'unavailable');
    ha.put('switch.socket_3', 'on');
    shared.set(HomeService.homeUrlKey, '127.0.0.1:${ha.port}');
    final secrets = MemorySecretStore();
    await secrets.write(SecretKeys.homeAssistantToken, 'tok');
    final home = HomeRepository(db, shared);
    home.saveDevice(const HomeDevice(entityId: 'light.bulb', name: 'Bulb'));
    home.saveDevice(const HomeDevice(entityId: 'switch.socket_3'));
    final n = SilentNotifier();
    // Ten minutes later (it went offline "now" in the stand-in).
    await runBackgroundCheck(db: db, notifier: n, secrets: secrets, clock: () => DateTime.now().add(const Duration(minutes: 10)));
    expect(n.shown, [startsWith('homedev:off:light.bulb:')]);
    expect(CompanionRepository(db, shared).open().single.title, 'Bulb is offline');
  });

  test('external drive: not connected and nearly full, once a day, resolved when fine again', () {
    final w = _World();
    addTearDown(w.db.close);
    DriveStatus d(bool connected, [double? pct]) => DriveStatus(serverId: 's2', serverName: 'storage', label: 'External HDD', mount: '/mnt/hdd', connected: connected, percent: pct);
    final nc = w.step(at(10, 0), drives: [d(false)]);
    expect(nc.create.single.title, 'External HDD is not connected');
    expect(w.step(at(11, 0), drives: [d(false)]).create, isEmpty);
    expect(w.step(at(11, 5), drives: [d(true, 40)]).resolve.values.single, 'Connected again');
    expect(w.step(at(11, 10), drives: [d(true, 93)]).create.single.title, 'External HDD is 93 % full');
  });

  test('the service plans system notifications ahead, with repeats and quiet hours', () async {
    final w = _World();
    addTearDown(w.db.close);
    w.meds.create(name: 'Medicine A', slots: [DoseSlot.morning]);
    // A message of his own in the quiet hours: it waits until 07:00.
    w.repo.upsertRule(ReminderRule(id: 'custom.1', kind: RuleKind.scheduled, title: 'Water the plants', times: const ['06:30'], createdAt: at(4, 0), updatedAt: at(4, 0)));
    var now = at(5, 0);
    final n = SilentNotifier();
    final s = CompanionService(db: w.db, repo: w.repo, meds: w.meds, context: (t) => w.ctx(t), ringHere: () => true, notifier: n, clock: () => now);
    addTearDown(s.dispose);
    await s.run();
    final morning = n.planned.where((x) => x.key.startsWith('custom.1:20261128')).single;
    expect(morning.at, at(7, 0), reason: 'quiet hours end at 07:00');
    expect(n.planned.where((x) => x.key.startsWith('custom.1:20261129')).single.at, at(7, 0, day: 29), reason: '36 hours ahead');
    // 1.5.1: greetings are never notifications.
    expect(n.planned.where((x) => x.key.startsWith('default.good_morning') || x.key.startsWith('default.good_night') || x.key.startsWith('default.dinner')), isEmpty);
    final med = n.planned.where((x) => x.key == 'default.medicine_morning:20261128:0930').toList();
    expect(med.first.at, at(9, 30));
    expect(med.length, 9, reason: 'first + 8 repeats every 15 minutes');
    expect(med.last.at, at(11, 30));
    expect(med.every((x) => x.private), isTrue, reason: 'medicine names are hidden on the lock screen');
    // A device that does not ring plans nothing.
    final quiet = SilentNotifier();
    final t = CompanionService(db: w.db, repo: w.repo, meds: w.meds, context: (t) => w.ctx(t), ringHere: () => false, notifier: quiet, clock: () => now);
    addTearDown(t.dispose);
    await t.run();
    expect(quiet.planned, isEmpty);
    expect(quiet.shown, isEmpty);
    // At 09:31 the message exists; answering Done removes the reminder.
    now = at(9, 31);
    await s.run();
    final key = w.repo.open().single.id;
    await s.answer(key, NoteActions.done);
    expect(n.cancelled, contains(key));
    expect(w.repo.open(), isEmpty);
    expect(n.planned.where((x) => x.key == key), isEmpty);
  });

  test('notification numbers are stable and positive', () {
    expect(AppMessage.notificationIdFor('a'), AppMessage.notificationIdFor('a'));
    expect(AppMessage.notificationIdFor('a'), isNot(AppMessage.notificationIdFor('b')));
    expect(AppMessage.notificationIdFor('default.medicine_morning:20261128:0930'), greaterThan(0));
    expect(noteIds('x').toSet().length, maxRepeats + 1);
  });
}
