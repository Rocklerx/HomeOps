import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../core/app_log.dart';
import '../../data/companion_repository.dart';
import '../../data/database.dart';
import '../../data/medication_repository.dart';
import 'companion_models.dart';

/// A system notification planned for later.
@immutable
class ScheduledNote {
  const ScheduledNote({required this.key, required this.id, required this.at, required this.title, required this.body, required this.important, this.private = false});
  final String key;
  final int id;
  final DateTime at;
  final String title;
  final String body;
  final bool important;

  /// Hide the text on the lock screen (medicine names).
  final bool private;
}

/// The system notifications of the companion (Done / Snooze / Skip).
abstract class MessageNotifier {
  /// Whether this device can show system notifications at all.
  bool get available;

  Future<void> show(AppMessage m, {int repeat = 0});

  /// Replaces every planned notification with [notes].
  Future<void> plan(List<ScheduledNote> notes);

  /// Removes the notification of [key] (also its repeats).
  Future<void> cancel(String key);

  /// Asks Android 13+ for the permission to notify.
  Future<bool> requestPermission();
}

/// For tests, Windows and devices that should stay quiet.
class SilentNotifier implements MessageNotifier {
  final shown = <String>[];
  final planned = <ScheduledNote>[];
  final cancelled = <String>[];

  @override
  bool get available => false;

  @override
  Future<void> show(AppMessage m, {int repeat = 0}) async => shown.add(m.id);

  @override
  Future<void> plan(List<ScheduledNote> notes) async => planned
    ..clear()
    ..addAll(notes);

  @override
  Future<void> cancel(String key) async => cancelled.add(key);

  @override
  Future<bool> requestPermission() async => false;
}

/// Action ids of the notification buttons.
abstract final class NoteActions {
  static const done = 'done';
  static const snooze = 'snooze';
  static const skip = 'skip';
}

/// How many times an important message rings again at most.
const maxRepeats = 8;

/// Ids of a message's notification and its repeats.
List<int> noteIds(String key) => [AppMessage.notificationIdFor(key), for (var n = 1; n <= maxRepeats; n++) AppMessage.notificationIdFor('$key#$n')];

/// Android notifications through flutter_local_notifications.
class LocalMessageNotifier implements MessageNotifier {
  LocalMessageNotifier({required this.onAction});

  /// Called for taps and buttons while HomeOps runs: (message key, action
  /// id or null for a tap).
  final void Function(String key, String? action) onAction;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  @override
  bool get available => _ready;

  Future<void> init() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(android: AndroidInitializationSettings('ic_stat_homeops')),
        onDidReceiveNotificationResponse: (r) {
          final key = r.payload;
          if (key != null && key.isNotEmpty) onAction(key, r.actionId);
        },
        onDidReceiveBackgroundNotificationResponse: companionNotificationBackground,
      );
      _ready = true;
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final key = launch?.notificationResponse?.payload;
      if ((launch?.didNotificationLaunchApp ?? false) && key != null && key.isNotEmpty) {
        scheduleMicrotask(() => onAction(key, launch!.notificationResponse!.actionId));
      }
    } catch (e) {
      log.w('companion', 'Notifications unavailable', e);
    }
  }

  @override
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    return await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission() ?? false;
  }

  static NotificationDetails details({required bool important, bool private = false}) => NotificationDetails(
        android: AndroidNotificationDetails(
          important ? 'reminders_important' : 'messages',
          important ? 'Important reminders' : 'Messages',
          channelDescription: important ? 'Medicine, server and backup reminders that stay until you answer' : 'Rain, calendar events, tasks, drives and scene times',
          importance: important ? Importance.high : Importance.defaultImportance,
          priority: important ? Priority.high : Priority.defaultPriority,
          ongoing: important,
          autoCancel: !important,
          visibility: private ? NotificationVisibility.private : NotificationVisibility.public,
          category: important ? AndroidNotificationCategory.reminder : AndroidNotificationCategory.status,
          actions: const [
            AndroidNotificationAction(NoteActions.done, 'Done'),
            AndroidNotificationAction(NoteActions.snooze, 'Snooze'),
            AndroidNotificationAction(NoteActions.skip, 'Skip'),
          ],
        ),
      );

  @override
  Future<void> show(AppMessage m, {int repeat = 0}) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: m.notificationId,
        title: m.title,
        body: m.body.isEmpty ? null : m.body,
        notificationDetails: details(important: m.important, private: m.kind == RuleKind.medicine),
        payload: m.id,
      );
    } catch (e) {
      log.w('companion', 'Notification failed', e);
    }
  }

  @override
  Future<void> plan(List<ScheduledNote> notes) async {
    if (!_ready) return;
    try {
      final keep = {for (final n in notes) n.id};
      for (final pending in await _plugin.pendingNotificationRequests()) {
        if (!keep.contains(pending.id)) await _plugin.cancel(id: pending.id);
      }
      for (final n in notes) {
        await _plugin.zonedSchedule(
          id: n.id,
          scheduledDate: tz.TZDateTime.from(n.at.toUtc(), tz.UTC),
          notificationDetails: details(important: n.important, private: n.private),
          // Inexact: may come a few minutes late in deep sleep, needs no
          // "exact alarm" permission.
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          title: n.title,
          body: n.body.isEmpty ? null : n.body,
          payload: n.key,
        );
      }
    } catch (e) {
      log.w('companion', 'Planning notifications failed', e);
    }
  }

  @override
  Future<void> cancel(String key) async {
    if (!_ready) return;
    for (final id in noteIds(key)) {
      try {
        await _plugin.cancel(id: id);
      } catch (_) {}
    }
  }
}

/// Runs when a notification button is pressed while HomeOps is closed:
/// records the answer in the database (Done on a medicine reminder logs the
/// doses) and plans the snooze. Runs in its own isolate.
@pragma('vm:entry-point')
Future<void> companionNotificationBackground(NotificationResponse r) async {
  final key = r.payload;
  if (key == null || key.isEmpty) return;
  WidgetsFlutterBinding.ensureInitialized();
  AppDatabase? db;
  try {
    final dir = await getApplicationSupportDirectory();
    db = AppDatabase.open(p.join(dir.path, 'homeops.db'));
    final repo = CompanionRepository(db, SharedSettings(db));
    final until = await applyNoteAction(repo, MedicationRepository(db), key, r.actionId, DateTime.now());
    final plugin = FlutterLocalNotificationsPlugin();
    if (until != null) {
      final m = repo.message(key);
      if (m != null) {
        await plugin.zonedSchedule(
          id: m.notificationId,
          scheduledDate: tz.TZDateTime.from(until.toUtc(), tz.UTC),
          notificationDetails: LocalMessageNotifier.details(important: m.important, private: m.kind == RuleKind.medicine),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          title: m.title,
          body: m.body.isEmpty ? null : m.body,
          payload: m.id,
        );
      }
    } else {
      for (final id in noteIds(key)) {
        await plugin.cancel(id: id);
      }
    }
  } catch (e) {
    log.w('companion', 'Notification action failed', e);
  } finally {
    db?.close();
  }
}

/// Applies a notification answer to the stored message. Returns the snooze
/// time when snoozed, else null.
Future<DateTime?> applyNoteAction(CompanionRepository repo, MedicationRepository meds, String key, String? action, DateTime now) async {
  final m = repo.message(key);
  if (m == null) return null;
  switch (action) {
    case NoteActions.done:
      if (m.kind == RuleKind.medicine) logMedicineDoses(meds, m, now);
      repo.upsertMessage(m.copyWith(state: MessageState.done, stateAt: now, clearSnooze: true));
    case NoteActions.skip:
      repo.upsertMessage(m.copyWith(state: MessageState.skipped, stateAt: now, clearSnooze: true));
    case NoteActions.snooze:
      final until = now.add(Duration(minutes: repo.shared.snoozeMinutes));
      repo.upsertMessage(m.copyWith(state: MessageState.snoozed, stateAt: now, snoozeUntil: until));
      return until;
    default:
      // A tap on the notification itself: seen.
      if (!m.important && m.state == MessageState.active) repo.upsertMessage(m.copyWith(state: MessageState.dismissed, stateAt: now));
  }
  return null;
}

/// "Done" on a medicine reminder: the doses of its slot that are still
/// open are logged now.
void logMedicineDoses(MedicationRepository meds, AppMessage m, DateTime now) {
  final slot = DoseSlot.values.where((s) => s.name == m.action['slot']).firstOrNull;
  final day = m.action['day'];
  if (slot == null || day is! String) return;
  final logged = meds.day(day).keys.toSet();
  for (final med in meds.all(includeInactive: false)) {
    if (med.slots.contains(slot) && !logged.contains(DoseEntry.entryId(med.id, day, slot))) {
      meds.logDose(med.id, slot, at: now, day: day);
    }
  }
}
