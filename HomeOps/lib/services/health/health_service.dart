import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/app_log.dart';
import '../../data/companion_repository.dart';
import '../../data/medication_repository.dart';
import '../../data/repositories.dart';
import 'signing_check.dart';

/// Apple Health's sleep stages (HKCategoryValueSleepAnalysis raw values).
enum SleepStage {
  inBed(0),
  asleep(1),
  awake(2),
  core(3),
  deep(4),
  rem(5);

  const SleepStage(this.value);
  final int value;

  static SleepStage? of(Object? v) => SleepStage.values.where((s) => s.value == v).firstOrNull;

  /// A stage of sleep (Apple Watch); [asleep] is sleep without stages.
  bool get isStage => this == core || this == deep || this == rem;
  bool get isSleep => this == asleep || isStage;
}

@immutable
class SleepSample {
  const SleepSample({required this.start, required this.end, required this.stage, this.source = ''});
  final DateTime start;
  final DateTime end;
  final SleepStage stage;
  final String source;
}

/// One night (as Apple Health shows it), named after the morning it ended.
@immutable
class SleepNight {
  const SleepNight({
    required this.day,
    required this.start,
    required this.end,
    required this.asleep,
    this.inBed = 0,
    this.awake = 0,
    this.core = 0,
    this.deep = 0,
    this.rem = 0,
  });

  /// `yyyy-MM-dd` of the morning.
  final String day;

  /// Fell asleep / woke up (first and last sleep; in bed when no sleep).
  final DateTime start;
  final DateTime end;

  /// Minutes.
  final int asleep;
  final int inBed;
  final int awake;
  final int core;
  final int deep;
  final int rem;

  /// The night has sleep stages (from an Apple Watch).
  bool get staged => core + deep + rem > 0;

  Map<String, Object?> toJson() => {
        'day': day,
        'start': start.millisecondsSinceEpoch,
        'end': end.millisecondsSinceEpoch,
        'asleep': asleep,
        if (inBed > 0) 'inBed': inBed,
        if (awake > 0) 'awake': awake,
        if (core > 0) 'core': core,
        if (deep > 0) 'deep': deep,
        if (rem > 0) 'rem': rem,
      };

  static SleepNight? fromJson(Object? j) {
    if (j is! Map) return null;
    final day = j['day'], start = j['start'], end = j['end'], asleep = j['asleep'];
    if (day is! String || start is! int || end is! int || asleep is! int) return null;
    int m(String k) => j[k] is int ? j[k] as int : 0;
    return SleepNight(
      day: day,
      start: DateTime.fromMillisecondsSinceEpoch(start),
      end: DateTime.fromMillisecondsSinceEpoch(end),
      asleep: asleep,
      inBed: m('inBed'),
      awake: m('awake'),
      core: m('core'),
      deep: m('deep'),
      rem: m('rem'),
    );
  }
}

/// A dose logged in the Health app's Medications (iOS 26).
@immutable
class HealthDose {
  const HealthDose({required this.name, this.nickname, required this.status, required this.at, this.scheduled});

  /// The medication's name in Health.
  final String name;
  final String? nickname;

  /// `taken`, `skipped`, `snoozed`, `notLogged`, ...
  final String status;
  final DateTime at;
  final DateTime? scheduled;

  /// How the owner calls it in Health.
  String get label => (nickname ?? '').trim().isNotEmpty ? nickname!.trim() : name;
}

@immutable
class HealthStatus {
  const HealthStatus({
    this.supported = false,
    this.available = false,
    this.medications = false,
    this.entitled = 'unknown',
    this.signing,
    this.skipMedications = false,
    this.on = false,
    this.busy = false,
    this.lastRead,
    this.error,
  });

  /// This device can have Apple Health (an iPhone or iPad).
  final bool supported;

  /// Apple Health is there (checked on the device).
  final bool available;

  /// The Medications part (iOS 26 or later).
  final bool medications;

  /// Whether the installed copy has the Health permission: `yes`, `no` or
  /// `unknown`. 1.6.0: from its own signature (what iOS grants), else its
  /// provisioning profile ([SigningCheck]).
  final String entitled;

  /// 1.6.0: what the signing check found, in words (null before it ran).
  final String? signing;

  /// 1.5.1: medications are left out on this device, because asking for or
  /// reading them closed HomeOps before.
  final bool skipMedications;

  /// The owner connected it on this device.
  final bool on;
  final bool busy;
  final DateTime? lastRead;
  final String? error;

  HealthStatus copyWith({
    bool? available,
    bool? medications,
    String? entitled,
    String? signing,
    bool? skipMedications,
    bool? on,
    bool? busy,
    DateTime? lastRead,
    String? error,
    bool clearError = false,
  }) =>
      HealthStatus(
        supported: supported,
        available: available ?? this.available,
        medications: medications ?? this.medications,
        entitled: entitled ?? this.entitled,
        signing: signing ?? this.signing,
        skipMedications: skipMedications ?? this.skipMedications,
        on: on ?? this.on,
        busy: busy ?? this.busy,
        lastRead: lastRead ?? this.lastRead,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Apple Health (1.5.0, experimental, iPhone only): reads the sleep of the
/// last nights and the doses logged in the Health app's Medications, read
/// only (HomeOps never writes to Health).
///
/// The nights are kept as a shared setting and the doses go into the
/// medicine log, so both reach the other devices with the encrypted sync:
/// the Health app's log becomes HomeOps' medicine log. A Health medicine is
/// imported only after the owner chose which HomeOps medicine it is.
class HealthService {
  HealthService({
    required SharedSettings shared,
    required SettingsRepository settings,
    required MedicationRepository meds,
    MethodChannel? channel,
    bool? supported,
    DateTime Function()? clock,
    Future<SigningCheck> Function()? signing,
  })  : _shared = shared,
        _settings = settings,
        _meds = meds,
        _channel = channel ?? const MethodChannel('homeops/health'),
        _clock = clock ?? DateTime.now,
        // Only an installed iPhone copy has a signature to read.
        _signing = signing ?? (!kIsWeb && Platform.isIOS ? SigningCheck.read : _noSigning),
        status = ValueNotifier(HealthStatus(supported: supported ?? (!kIsWeb && Platform.isIOS)));

  final SharedSettings _shared;
  final SettingsRepository _settings;
  final MedicationRepository _meds;
  final MethodChannel _channel;
  final DateTime Function() _clock;
  final Future<SigningCheck> Function() _signing;
  final ValueNotifier<HealthStatus> status;

  static Future<SigningCheck> _noSigning() async => const SigningCheck();

  /// Local (this device): Apple Health connected here.
  static const onKey = 'health.on';

  /// Local (1.5.1): the Health step that is running ([stepText]). Written
  /// before the step and cleared after it, so when HomeOps closed in the
  /// middle (as on the owner's iPhone in 1.5.0) the next start knows where,
  /// and does not do it again by itself.
  static const stepKey = 'health.step';

  /// Local (1.5.1): '1' = leave medications out on this device.
  static const noMedsKey = 'health.noMeds';

  /// What a step was doing, for the message after HomeOps closed in it.
  static String stepText(String step) => switch (step) {
        'sleep-permission' => 'asking Apple Health for your sleep',
        'medications-permission' => 'asking Apple Health which medications it may read',
        'reading-sleep' => 'reading your sleep from Apple Health',
        'reading-medications' => 'reading your medication doses from Apple Health',
        _ => 'talking to Apple Health',
      };

  /// Shared (synced): the last nights, the Health medicine names seen, and
  /// which HomeOps medicine each one is.
  static const sleepKey = 'health.sleep';
  static const namesKey = 'health.medNames';
  static const mapKey = 'health.medMap';

  /// How many nights are kept.
  static const keepNights = 30;

  Future<void>? _running;

  Future<void> start() async {
    if (!status.value.supported) return;
    final all = _settings.all();
    var on = all[onKey] == '1';
    var skip = all[noMedsKey] == '1';
    String? note;
    final step = all[stepKey] ?? '';
    if (step.isNotEmpty) {
      // HomeOps closed while it was in this step last time: not again by
      // itself. Medications are left out if they were the step; reading the
      // sleep is switched off.
      _settings.set(stepKey, '');
      final meds = step.contains('medications');
      if (meds) {
        skip = true;
        _settings.set(noMedsKey, '1');
      } else if (step == 'reading-sleep') {
        on = false;
        _settings.set(onKey, '0');
      }
      note = 'HomeOps closed last time while ${stepText(step)}. '
          '${meds ? 'Medications are now left out on this iPhone; sleep still works.' : (step == 'reading-sleep' ? 'Apple Health is now off on this iPhone, so it does not happen again.' : 'Nothing was changed.')}';
      log.w('health', 'HomeOps closed during the Health step "$step" last time');
    }
    _note = note;
    status.value = status.value.copyWith(on: on, skipMedications: skip, error: note);
    if (!await _check()) return;
    if (status.value.on) unawaited(refresh());
  }

  bool _checked = false;

  /// What happened last time (HomeOps closed in a step): shown until the
  /// owner connects again or stops.
  String? _note;

  /// Asks the iPhone once whether Apple Health (and Medications) is there,
  /// and whether this copy has the Health permission.
  Future<bool> _check() async {
    if (_checked) return status.value.available;
    try {
      final a = await _channel.invokeMapMethod<String, Object?>('available');
      final swift = a?['entitled'];
      // 1.6.0: the app's own signature decides (what iOS grants); the
      // profile as read by the iPhone side is the fallback.
      final signing = await _signing();
      final fromSigning = signing.entitled;
      final entitled = fromSigning != 'unknown' ? fromSigning : (swift is String && const {'yes', 'no'}.contains(swift) ? swift : 'unknown');
      if (entitled == 'no') log.w('health', 'This copy is signed without Apple Health: ${signing.describe()}');
      status.value = status.value.copyWith(
        available: a?['health'] == true,
        medications: a?['medications'] == true,
        entitled: entitled,
        signing: signing.describe(),
      );
      _checked = true;
      return status.value.available;
    } catch (e) {
      status.value = status.value.copyWith(available: false, error: 'Apple Health is not reachable from this copy of HomeOps ($e).');
      return false;
    }
  }

  /// Runs [f] as the Health step [step] (see [stepKey]).
  Future<T> _step<T>(String step, Future<T> Function() f) async {
    _settings.set(stepKey, step);
    try {
      return await f();
    } finally {
      _settings.set(stepKey, '');
    }
  }

  /// Back in front: read again when the last read is older than 15 minutes.
  void onResume() {
    final s = status.value;
    if (!s.on || !s.available) return;
    if (s.lastRead == null || _clock().difference(s.lastRead!) > const Duration(minutes: 15)) unawaited(refresh());
  }

  /// Asks Apple Health for permission, then reads. 1.5.1: two steps, each
  /// on its own: the sleep (the usual Health sheet), then on iOS 26 which
  /// medications HomeOps may read (unless they are left out here). Sleep is
  /// connected even when the medications step fails.
  Future<void> connect() async {
    _note = null;
    status.value = status.value.copyWith(busy: true, clearError: true);
    if (!await _check()) {
      status.value = status.value.copyWith(busy: false);
      return;
    }
    // 1.6.0: also without the permission in the signature, Apple Health is
    // asked: it then answers itself ("missing entitlement", an error, not a
    // crash), and the owner sees that answer instead of HomeOps' guess.
    // The step breadcrumbs still guard against a crash.
    try {
      final r = await _step('sleep-permission', () => _channel.invokeMapMethod<String, Object?>('authorize'));
      if (r?['ok'] != true) {
        status.value = status.value.copyWith(busy: false, error: _plain('${r?['error'] ?? 'Apple Health did not allow it.'}'));
        return;
      }
      _settings.set(onKey, '1');
      status.value = status.value.copyWith(on: true);
      String? medError;
      if (status.value.medications && !status.value.skipMedications) {
        try {
          final m = await _step('medications-permission', () => _channel.invokeMapMethod<String, Object?>('authorizeMedications'));
          if (m?['error'] is String) {
            medError = 'Medications: ${_plain(m!['error']! as String)}';
          } else if (m?['ok'] != true) {
            medError = 'Medications: Apple Health did not allow it.';
          }
        } catch (e) {
          medError = 'Medications: ${_plain('$e')}';
        }
      }
      status.value = status.value.copyWith(busy: false, error: medError, clearError: medError == null);
      await refresh();
      if (medError != null && status.value.error == null) status.value = status.value.copyWith(error: medError);
    } catch (e) {
      status.value = status.value.copyWith(busy: false, error: _plain('$e'));
    }
  }

  /// Medications again after they were left out ([HealthStatus.skipMedications]).
  Future<void> retryMedications() async {
    _settings.set(noMedsKey, '0');
    status.value = status.value.copyWith(skipMedications: false, clearError: true);
    await connect();
  }

  /// Stops reading on this device (what was read stays; Apple Health's own
  /// permission is changed in the Health app).
  void disconnect() {
    _note = null;
    _settings.set(onKey, '0');
    status.value = status.value.copyWith(on: false, clearError: true);
  }

  static String _plain(String e) {
    final t = e.toLowerCase();
    if (t.contains('entitlement')) {
      // 1.7.0: confirmed. Apple gives the Health permission only to apps
      // signed with a paid Apple Developer account; Sideloadly signs with
      // the owner's free Apple ID, so the signature cannot carry it.
      return 'Apple Health answered that this copy has no Health permission. Apple gives it only to apps signed with a paid '
          'Apple Developer account; Sideloadly signs HomeOps with your free Apple ID, which cannot include it. '
          'HomeOps\' own medicine log works without it.';
    }
    if (t.contains('missingplugin') || t.contains('no implementation')) return 'Apple Health is only on the iPhone app.';
    return e;
  }

  /// Reads the last 14 nights and 14 days of doses.
  Future<void> refresh() {
    final r = _running;
    if (r != null) return r;
    final f = _refresh();
    _running = f;
    return f.whenComplete(() => _running = null);
  }

  Future<void> _refresh() async {
    if (!status.value.on) return;
    final now = _clock();
    status.value = status.value.copyWith(busy: true);
    final errors = <String>[];
    try {
      final from = DateTime(now.year, now.month, now.day - 14, 18);
      final raw = await _step('reading-sleep', () => _channel.invokeListMethod<Object?>('sleep', {'from': from.millisecondsSinceEpoch, 'to': now.millisecondsSinceEpoch}));
      final samples = parseSleep(raw ?? const []);
      final nights = [
        for (var i = 0; i <= 14; i++) ?summarize(DateTime(now.year, now.month, now.day - i), samples),
      ];
      saveNights(nights);
    } catch (e) {
      errors.add('Sleep: ${_plain('$e')}');
    }
    if (status.value.medications && !status.value.skipMedications) {
      try {
        final raw = await _step('reading-medications', () => _channel.invokeListMethod<Object?>('doses', {
              'from': DateTime(now.year, now.month, now.day - 14).millisecondsSinceEpoch,
              'to': now.millisecondsSinceEpoch,
            }));
        final doses = parseDoses(raw ?? const []);
        rememberNames(doses);
        final n = importDoses(doses);
        if (n > 0) log.i('health', 'Imported $n doses from Apple Health');
      } catch (e) {
        errors.add('Medications: ${_plain('$e')}');
      }
    }
    final error = [?_note, ...errors].join(' ');
    status.value = status.value.copyWith(busy: false, lastRead: _clock(), error: error.isEmpty ? null : error, clearError: error.isEmpty);
  }

  // ---- sleep ----------------------------------------------------------------

  @visibleForTesting
  static List<SleepSample> parseSleep(List<Object?> raw) => [
        for (final r in raw.whereType<Map>())
          if (r['start'] is int && r['end'] is int && SleepStage.of(r['value']) != null)
            SleepSample(
              start: DateTime.fromMillisecondsSinceEpoch(r['start']! as int),
              end: DateTime.fromMillisecondsSinceEpoch(r['end']! as int),
              stage: SleepStage.of(r['value'])!,
              source: '${r['source'] ?? ''}',
            ),
      ];

  /// The night that ended on the morning of [day]: what was recorded from
  /// 6 PM the evening before until 2 PM that day. With sleep stages (an
  /// Apple Watch) those count; otherwise "asleep" (the iPhone). Overlaps
  /// (two sources) count once.
  static SleepNight? summarize(DateTime day, List<SleepSample> samples) {
    final from = DateTime(day.year, day.month, day.day - 1, 18);
    final to = DateTime(day.year, day.month, day.day, 14);
    final inside = [
      for (final s in samples)
        if (s.end.isAfter(from) && s.start.isBefore(to) && s.end.isAfter(s.start))
          SleepSample(start: s.start.isBefore(from) ? from : s.start, end: s.end.isAfter(to) ? to : s.end, stage: s.stage, source: s.source),
    ];
    if (inside.isEmpty) return null;
    final staged = inside.any((s) => s.stage.isStage);
    final sleep = [for (final s in inside) if (staged ? s.stage.isStage : s.stage.isSleep) s];
    final bed = [for (final s in inside) if (s.stage == SleepStage.inBed) s];
    if (sleep.isEmpty && bed.isEmpty) return null;
    final span = sleep.isEmpty ? bed : sleep;
    final start = span.map((s) => s.start).reduce((a, b) => a.isBefore(b) ? a : b);
    final end = span.map((s) => s.end).reduce((a, b) => a.isAfter(b) ? a : b);
    int minutes(Iterable<SleepSample> list) => _union(list).fold(0, (a, r) => a + r.$2.difference(r.$1).inMinutes);
    return SleepNight(
      day: MedicationRepository.dayOf(day),
      start: start,
      end: end,
      asleep: minutes(sleep),
      inBed: minutes(bed),
      awake: minutes(inside.where((s) => s.stage == SleepStage.awake)),
      core: minutes(inside.where((s) => s.stage == SleepStage.core)),
      deep: minutes(inside.where((s) => s.stage == SleepStage.deep)),
      rem: minutes(inside.where((s) => s.stage == SleepStage.rem)),
    );
  }

  static List<(DateTime, DateTime)> _union(Iterable<SleepSample> list) {
    final spans = [for (final s in list) (s.start, s.end)]..sort((a, b) => a.$1.compareTo(b.$1));
    final out = <(DateTime, DateTime)>[];
    for (final s in spans) {
      if (out.isNotEmpty && !s.$1.isAfter(out.last.$2)) {
        if (s.$2.isAfter(out.last.$2)) out[out.length - 1] = (out.last.$1, s.$2);
      } else {
        out.add(s);
      }
    }
    return out;
  }

  /// The kept nights, newest first (also on the devices that got them by sync).
  List<SleepNight> nights() {
    try {
      final v = jsonDecode(_shared.get(sleepKey) ?? '[]');
      return [if (v is List) for (final n in v) ?SleepNight.fromJson(n)]..sort((a, b) => b.day.compareTo(a.day));
    } catch (_) {
      return const [];
    }
  }

  /// Last night, if recorded (the morning of today, or of yesterday before
  /// today's night was recorded).
  SleepNight? lastNight() {
    final now = _clock();
    final today = MedicationRepository.dayOf(now);
    final yesterday = MedicationRepository.dayOf(DateTime(now.year, now.month, now.day - 1));
    return nights().where((n) => n.day == today || n.day == yesterday).firstOrNull;
  }

  /// Keeps [fresh] (replacing the same mornings) and the older nights, at
  /// most [keepNights].
  void saveNights(List<SleepNight> fresh) {
    if (fresh.isEmpty) return;
    final byDay = {for (final n in nights()) n.day: n, for (final n in fresh) n.day: n};
    final list = byDay.values.toList()..sort((a, b) => b.day.compareTo(a.day));
    _shared.set(sleepKey, jsonEncode([for (final n in list.take(keepNights)) n.toJson()]));
  }

  // ---- medications --------------------------------------------------------

  @visibleForTesting
  static List<HealthDose> parseDoses(List<Object?> raw) => [
        for (final r in raw.whereType<Map>())
          if (r['start'] is int && r['status'] is String)
            HealthDose(
              name: '${r['name'] ?? ''}'.trim(),
              nickname: r['nickname'] is String ? r['nickname'] as String : null,
              status: r['status']! as String,
              at: DateTime.fromMillisecondsSinceEpoch(r['start']! as int),
              scheduled: r['scheduled'] is int ? DateTime.fromMillisecondsSinceEpoch(r['scheduled']! as int) : null,
            ),
      ];

  /// Health medicine names seen so far (for the "which medicine is it" list).
  List<String> healthNames() {
    try {
      final v = jsonDecode(_shared.get(namesKey) ?? '[]');
      return v is List ? [for (final x in v) if (x is String && x.isNotEmpty) x] : const [];
    } catch (_) {
      return const [];
    }
  }

  void rememberNames(List<HealthDose> doses) {
    final names = {...healthNames(), for (final d in doses) if (d.label.isNotEmpty) d.label}.toList()..sort();
    _shared.set(namesKey, jsonEncode(names));
  }

  /// Health name -> HomeOps medicine id.
  Map<String, String> medMap() {
    try {
      final v = jsonDecode(_shared.get(mapKey) ?? '{}');
      return v is Map ? {for (final e in v.entries) if (e.value is String) '${e.key}': e.value as String} : const {};
    } catch (_) {
      return const {};
    }
  }

  /// Links the Health medicine [name] to the HomeOps medicine [medicationId]
  /// (null: not imported).
  void link(String name, String? medicationId) {
    final m = {...medMap()};
    if (medicationId == null) {
      m.remove(name);
    } else {
      m[name] = medicationId;
    }
    _shared.set(mapKey, jsonEncode(m));
  }

  /// Logs the "taken" doses of linked medicines that the log does not have
  /// yet: morning before 3 PM, night from 3 PM (a night dose after midnight
  /// belongs to the day before). Existing entries are never changed.
  /// Returns how many were added.
  int importDoses(List<HealthDose> doses) {
    final map = medMap();
    var added = 0;
    for (final d in doses) {
      if (d.status != 'taken') continue;
      final id = map[d.label];
      final med = id == null ? null : _meds.get(id);
      if (med == null || med.slots.isEmpty) continue;
      final t = d.scheduled ?? d.at;
      var slot = t.hour < 4 || t.hour >= 15 ? DoseSlot.night : DoseSlot.morning;
      if (!med.slots.contains(slot)) {
        if (med.slots.length != 1) continue;
        slot = med.slots.single;
      }
      final day = MedicationRepository.dayOf(t.hour < 4 ? DateTime(t.year, t.month, t.day - 1) : t);
      if (_meds.day(day).containsKey(DoseEntry.entryId(med.id, day, slot))) continue;
      _meds.logDose(med.id, slot, at: d.at, day: day);
      added++;
    }
    return added;
  }

  void dispose() => status.dispose();
}
