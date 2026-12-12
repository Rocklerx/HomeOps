import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/app_log.dart';
import '../../data/companion_repository.dart';
import '../../data/database.dart';
import '../../data/medication_repository.dart';
import 'companion_engine.dart';
import 'companion_models.dart';
import 'notifier.dart';

/// The personal companion: runs the rules every minute (and right after
/// relevant changes), keeps the messages, shows system notifications on
/// devices that should ring, and plans the time-based ones 36 hours ahead
/// so they also ring while HomeOps is closed.
class CompanionService {
  CompanionService({
    required this.db,
    required this.repo,
    required this.meds,
    required this.context,
    required this.ringHere,
    MessageNotifier? notifier,
    DateTime Function()? clock,
  })  : notifier = notifier ?? SilentNotifier(),
        _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final CompanionRepository repo;
  final MedicationRepository meds;

  /// Collects the current situation (weather, calendar, servers, ...).
  final CompanionContext Function(DateTime now) context;

  /// Whether this device shows system notifications (Settings: phones yes,
  /// tablets and computers no, unless changed).
  final bool Function() ringHere;
  MessageNotifier notifier;
  final DateTime Function() _clock;

  /// Messages waiting for the user, newest first (bell, "Needs you").
  final ValueNotifier<List<AppMessage>> open = ValueNotifier(const []);

  /// The greeting of "Today" (1.5.1), updated with every run of the rules
  /// (each minute and after changes).
  final ValueNotifier<GreetingLine?> greeting = ValueNotifier(null);

  /// New messages while HomeOps is in front (shown in the app).
  final StreamController<AppMessage> _fresh = StreamController.broadcast();
  Stream<AppMessage> get fresh => _fresh.stream;

  /// Section the user is looking at; its own messages do not ring.
  String? visibleSection;
  bool foreground = true;

  Timer? _timer;
  Timer? _debounce;
  StreamSubscription<String>? _sub;
  String? _planHash;
  bool _running = false;
  bool _again = false;
  DateTime? _lastPurge;

  static const _watched = {'reminder_rules', 'medication_log', 'medications', 'shared_settings', 'google_cache', 'messages', 'backup_state'};

  /// Local setting: when HomeOps last ran the rules in the foreground.
  static const lastRunKey = 'companion.lastRun';

  void start() {
    repo.ensureDefaults(now: _clock());
    _refreshOpen();
    _timer ??= Timer.periodic(const Duration(minutes: 1), (_) => unawaited(run()));
    _sub ??= db.changes.where(_watched.contains).listen((_) {
      _debounce?.cancel();
      _debounce = Timer(const Duration(seconds: 2), () => unawaited(run()));
    });
    unawaited(run());
  }

  /// Evaluates the rules once. With [background] (the periodic task while
  /// HomeOps is closed) new messages always use system notifications.
  Future<void> run({bool background = false}) async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _runOnce(background: background);
      } while (_again);
    } catch (e, st) {
      log.w('companion', 'Rules failed: $e', st);
    } finally {
      _running = false;
    }
  }

  Future<void> _runOnce({required bool background}) async {
    final now = _clock();
    final rules = repo.rules();
    final ctx = context(now);
    final existing = {for (final m in repo.history(since: now.subtract(const Duration(days: 3)))) m.id: m};
    final d = CompanionEngine.decide(rules, ctx, existing);
    greeting.value = CompanionEngine.greetingAt(rules, ctx);

    for (final p in d.create) {
      final m = p.toMessage(now);
      repo.upsertMessage(m);
      existing[m.id] = m;
      await _announce(m, ctx, background: background);
    }
    for (final e in d.resolve.entries) {
      final m = existing[e.key];
      if (m == null) continue;
      final r = m.copyWith(state: MessageState.resolved, stateAt: now, clearSnooze: true, action: {...m.action, 'why': e.value});
      repo.upsertMessage(r);
      existing[r.id] = r;
      await notifier.cancel(m.id);
    }
    for (final m in d.wake) {
      final r = m.copyWith(state: MessageState.active, stateAt: now, clearSnooze: true);
      repo.upsertMessage(r);
      existing[r.id] = r;
      await _announce(r, ctx, background: background);
    }
    await _plan(rules, ctx, existing, now);
    // The Android background check skips its run while HomeOps itself runs
    // the rules (no double notifications).
    if (!background) db.db.execute('INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)', [lastRunKey, '${now.millisecondsSinceEpoch}']);
    if (_lastPurge == null || now.difference(_lastPurge!) > const Duration(hours: 6)) {
      _lastPurge = now;
      repo.purge(now: now);
    }
    _refreshOpen();
  }

  Future<void> _announce(AppMessage m, CompanionContext ctx, {required bool background}) async {
    final visible = !background && foreground && _ownSection(m) == visibleSection && visibleSection != null;
    if (!background && foreground && !_fresh.isClosed) _fresh.add(m);
    if (!ringHere() || visible) return;
    if (_quietFor(m, ctx.quiet, ctx.now)) return; // planned for the end of the quiet hours
    // Time-based messages are already planned as system notifications; only
    // the ones that appear now (rain, servers, backups, snooze) ring here.
    if (const {RuleKind.scheduled, RuleKind.medicine, RuleKind.breaks, RuleKind.tasks, RuleKind.event}.contains(m.kind) && m.state == MessageState.active && ctx.now.difference(m.dueAt) < const Duration(minutes: 2)) {
      return;
    }
    await notifier.show(m);
  }

  static String? _ownSection(AppMessage m) => switch (m.kind) {
        RuleKind.rain => 'weather',
        RuleKind.serverOffline || RuleKind.disk => 'servers',
        RuleKind.homeDevice => 'home',
        _ => null,
      };

  /// Ordinary messages wait during the quiet hours; important ones too,
  /// unless their rule allows ringing then.
  bool _quietFor(AppMessage m, QuietHours quiet, DateTime at) {
    if (!quiet.contains(at)) return false;
    final rule = m.ruleId == null ? null : repo.rule(m.ruleId!);
    return !(m.important && (rule?.paramFlag('quiet', false) ?? false));
  }

  Future<void> _plan(List<ReminderRule> rules, CompanionContext ctx, Map<String, AppMessage> existing, DateTime now) async {
    if (!ringHere()) {
      if (_planHash != '') {
        _planHash = '';
        await notifier.plan(const []);
      }
      return;
    }
    final notes = <ScheduledNote>[];
    DateTime when(DateTime t, bool important, String? ruleId) {
      if (!ctx.quiet.contains(t)) return t;
      final rule = ruleId == null ? null : repo.rule(ruleId);
      return important && (rule?.paramFlag('quiet', false) ?? false) ? t : ctx.quiet.endAfter(t);
    }

    for (final p in CompanionEngine.plan(rules, ctx, now.subtract(const Duration(minutes: 1)), now.add(const Duration(hours: 36)))) {
      final m = existing[p.key];
      if (m != null && !m.state.open) continue; // answered already
      if (m != null && m.state == MessageState.snoozed) continue; // see below
      final first = when(p.dueAt, p.important, p.rule.id);
      if (first.isAfter(now)) {
        notes.add(ScheduledNote(key: p.key, id: AppMessage.notificationIdFor(p.key), at: first, title: p.title, body: p.body, important: p.important, private: p.rule.kind == RuleKind.medicine));
      }
      if (p.repeatMinutes > 0) {
        for (var n = 1; n <= maxRepeats; n++) {
          final at = first.add(Duration(minutes: p.repeatMinutes * n));
          if (!at.isBefore(p.until)) break;
          if (at.isAfter(now)) {
            notes.add(ScheduledNote(key: p.key, id: AppMessage.notificationIdFor('${p.key}#$n'), at: at, title: p.title, body: p.body, important: true, private: p.rule.kind == RuleKind.medicine));
          }
        }
      }
    }
    // Snoozed messages ring at the end of the snooze; messages held back by
    // the quiet hours ring when they end.
    for (final m in existing.values) {
      if (m.state == MessageState.snoozed && m.snoozeUntil != null && m.snoozeUntil!.isAfter(now)) {
        notes.add(ScheduledNote(key: m.id, id: m.notificationId, at: m.snoozeUntil!, title: m.title, body: m.body, important: m.important, private: m.kind == RuleKind.medicine));
      } else if (m.state == MessageState.active && _quietFor(m, ctx.quiet, now) && now.difference(m.dueAt) < const Duration(hours: 12)) {
        notes.add(ScheduledNote(key: m.id, id: m.notificationId, at: ctx.quiet.endAfter(now), title: m.title, body: m.body, important: m.important, private: m.kind == RuleKind.medicine));
      }
    }
    notes.sort((a, b) => a.at.compareTo(b.at));
    final hash = notes.map((n) => '${n.id}@${n.at.millisecondsSinceEpoch ~/ 60000}').join(',');
    if (hash == _planHash) return;
    _planHash = hash;
    await notifier.plan(notes);
  }

  void _refreshOpen() {
    open.value = repo.open();
  }

  /// Upcoming time-based messages for the rest of today ("Upcoming today").
  List<PlannedMessage> upcomingToday() {
    final now = _clock();
    final end = DateTime(now.year, now.month, now.day, 23, 59, 59);
    final existing = {for (final m in repo.history(since: now.subtract(const Duration(days: 1)))) m.id};
    return [for (final p in CompanionEngine.plan(repo.rules(), context(now), now, end)) if (!existing.contains(p.key)) p];
  }

  /// An answer from the app or a notification: done / snooze / skip, or a
  /// tap (null).
  Future<void> answer(String key, String? action, {Duration? snooze}) async {
    final now = _clock();
    if (action == NoteActions.snooze && snooze != null) {
      final m = repo.message(key);
      if (m == null) return;
      repo.upsertMessage(m.copyWith(state: MessageState.snoozed, stateAt: now, snoozeUntil: now.add(snooze)));
    } else {
      await applyNoteAction(repo, meds, key, action, now);
    }
    if (action != null) await notifier.cancel(key);
    _planHash = null;
    await run();
  }

  /// Closes a message that is not important ("Dismiss" in the app).
  Future<void> dismiss(String key) async {
    final m = repo.message(key);
    if (m == null) return;
    repo.upsertMessage(m.copyWith(state: MessageState.dismissed, stateAt: _clock()));
    await notifier.cancel(key);
    _refreshOpen();
  }

  /// Undo after a message was swiped away (1.5.0): [before] comes back as
  /// it was. It is stamped now, so the other devices take it back too; an
  /// important one rings again at its next repeat.
  Future<void> restore(AppMessage before) async {
    if (repo.message(before.id) == null) return; // purged meanwhile
    repo.upsertMessage(before.copyWith(state: before.state));
    _planHash = null;
    await run();
  }

  void dispose() {
    _timer?.cancel();
    _debounce?.cancel();
    unawaited(_sub?.cancel());
    unawaited(_fresh.close());
    open.dispose();
    greeting.dispose();
  }
}
