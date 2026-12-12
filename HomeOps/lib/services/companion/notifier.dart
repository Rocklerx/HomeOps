import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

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

  /// Asks for the permission to notify (Android 13+, the iPhone).
  Future<bool> requestPermission();

  /// 1.8.0: whether HomeOps' notifications come on this device, and with
  /// a sound.
  Future<NoteSound> soundState();

  /// 1.8.0: a notification now, with sound, to try it.
  Future<bool> test();

  /// 1.8.0: opens the phone's own notification settings for HomeOps.
  Future<bool> openSettings();
}

/// What this device does with HomeOps' notifications (1.8.0).
enum NoteSound {
  /// Allowed, with sound.
  on,

  /// Allowed, but the phone keeps them silent (its own setting for HomeOps).
  silent,

  /// Not allowed at all.
  blocked,

  /// Not known (a device without HomeOps notifications).
  unknown,
}

/// For tests, Windows and devices that should stay quiet.
class SilentNotifier implements MessageNotifier {
  final shown = <String>[];
  final planned = <ScheduledNote>[];
  final cancelled = <String>[];
  int tests = 0;

  @override
  Future<NoteSound> soundState() async => NoteSound.unknown;

  @override
  Future<bool> test() async {
    tests++;
    return false;
  }

  @override
  Future<bool> openSettings() async => false;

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

  /// The iPhone's group of these buttons (a notification category).
  static const category = 'homeops.reminder';
}

/// Android notification channels. 1.8.0 (owner: "notifications are coming
/// in silence, it must have a sound"): new channels with sound. Android
/// keeps a channel's sound setting for good once the person or the phone
/// turned it off, so the 1.0-1.7 channels are removed and these start with
/// the sound on.
abstract final class NoteChannels {
  static const reminders = 'reminders_sound';
  static const messages = 'messages_sound';
  static const old = ['reminders_important', 'messages'];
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

  /// Phones and tablets: Android, and since 1.8.0 the iPhone (owner: "i do
  /// not receive notifications in the iphone"; before, HomeOps set them up
  /// on Android only).
  static bool get supported => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static final _iosSettings = DarwinInitializationSettings(
    // Asked once, by [requestPermission], when the companion starts.
    requestAlertPermission: false,
    requestBadgePermission: false,
    requestSoundPermission: false,
    notificationCategories: [
      DarwinNotificationCategory(NoteActions.category, actions: [
        DarwinNotificationAction.plain(NoteActions.done, 'Done'),
        DarwinNotificationAction.plain(NoteActions.snooze, 'Snooze'),
        DarwinNotificationAction.plain(NoteActions.skip, 'Skip'),
      ]),
    ],
  );

  static final initSettings = InitializationSettings(android: const AndroidInitializationSettings('ic_stat_homeops'), iOS: _iosSettings);

  Future<void> init() async {
    if (!supported) return;
    try {
      await _plugin.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: (r) {
          final key = r.payload;
          if (key != null && key.isNotEmpty) onAction(key, r.actionId);
        },
        onDidReceiveBackgroundNotificationResponse: companionNotificationBackground,
      );
      _ready = true;
      if (Platform.isAndroid) await _renewChannels();
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final key = launch?.notificationResponse?.payload;
      if ((launch?.didNotificationLaunchApp ?? false) && key != null && key.isNotEmpty) {
        scheduleMicrotask(() => onAction(key, launch!.notificationResponse!.actionId));
      }
    } catch (e) {
      log.w('companion', 'Notifications unavailable', e);
    }
  }

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  IOSFlutterLocalNotificationsPlugin? get _ios => _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  /// The two channels with sound, made before the first notification; the
  /// old silent-capable ones removed.
  Future<void> _renewChannels() async {
    final a = _android;
    if (a == null) return;
    for (final important in [true, false]) {
      await a.createNotificationChannel(channel(important: important));
    }
    for (final id in NoteChannels.old) {
      try {
        await a.deleteNotificationChannel(channelId: id);
      } catch (_) {}
    }
  }

  static AndroidNotificationChannel channel({required bool important}) => AndroidNotificationChannel(
        important ? NoteChannels.reminders : NoteChannels.messages,
        important ? 'Important reminders' : 'Messages',
        description: important ? 'Medicine, server and backup reminders that stay until you answer' : 'Rain, calendar events, tasks, drives, home devices and scene times',
        // With sound; the important ones also show at the top of the screen.
        importance: important ? Importance.high : Importance.defaultImportance,
        playSound: true,
        enableVibration: true,
      );

  @override
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    if (Platform.isIOS) return await _ios?.requestPermissions(alert: true, badge: true, sound: true) ?? false;
    return await _android?.requestNotificationsPermission() ?? false;
  }

  @override
  Future<NoteSound> soundState() async {
    if (!_ready) return NoteSound.unknown;
    try {
      if (Platform.isIOS) {
        final p = await _ios?.checkPermissions();
        if (p == null) return NoteSound.unknown;
        if (!p.isEnabled) return NoteSound.blocked;
        return p.isSoundEnabled ? NoteSound.on : NoteSound.silent;
      }
      final a = _android;
      if (a == null) return NoteSound.unknown;
      if (await a.areNotificationsEnabled() == false) return NoteSound.blocked;
      final channels = await a.getNotificationChannels() ?? const [];
      final ours = [for (final c in channels) if (c.id == NoteChannels.reminders || c.id == NoteChannels.messages) c];
      if (ours.isEmpty) return NoteSound.unknown;
      if (ours.every((c) => c.importance == Importance.none)) return NoteSound.blocked;
      // A channel is silent when the phone set it below "default" or took
      // its sound away.
      final silent = ours.any((c) => c.importance.value < Importance.defaultImportance.value || !c.playSound);
      return silent ? NoteSound.silent : NoteSound.on;
    } catch (e) {
      log.d('companion', 'Notification state: $e');
      return NoteSound.unknown;
    }
  }

  @override
  Future<bool> test() async {
    if (!_ready) return false;
    try {
      await _plugin.show(
        id: AppMessage.notificationIdFor('homeops.test'),
        title: 'HomeOps',
        body: 'A test notification, with sound.',
        notificationDetails: details(important: false, buttons: false),
      );
      return true;
    } catch (e) {
      log.w('companion', 'Test notification failed', e);
      return false;
    }
  }

  static const _settingsChannel = MethodChannel('homeops/notify');

  @override
  Future<bool> openSettings() async {
    if (!supported) return false;
    try {
      if (Platform.isIOS) return await launchUrl(Uri.parse('app-settings:'));
      return await _settingsChannel.invokeMethod<bool>('openSettings') ?? false;
    } catch (e) {
      log.d('companion', 'Notification settings: $e');
      return false;
    }
  }

  static NotificationDetails details({required bool important, bool private = false, bool buttons = true}) => NotificationDetails(
        android: AndroidNotificationDetails(
          important ? NoteChannels.reminders : NoteChannels.messages,
          important ? 'Important reminders' : 'Messages',
          channelDescription: channel(important: important).description,
          importance: important ? Importance.high : Importance.defaultImportance,
          priority: important ? Priority.high : Priority.defaultPriority,
          playSound: true,
          enableVibration: true,
          ongoing: important,
          autoCancel: !important,
          visibility: private ? NotificationVisibility.private : NotificationVisibility.public,
          category: important ? AndroidNotificationCategory.reminder : AndroidNotificationCategory.status,
          actions: buttons
              ? const [
                  AndroidNotificationAction(NoteActions.done, 'Done'),
                  AndroidNotificationAction(NoteActions.snooze, 'Snooze'),
                  AndroidNotificationAction(NoteActions.skip, 'Skip'),
                ]
              : null,
        ),
        // 1.8.0: the iPhone, with its default sound, also while HomeOps is
        // open; the buttons come with the category.
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBanner: true,
          presentList: true,
          presentSound: true,
          presentBadge: false,
          categoryIdentifier: buttons ? NoteActions.category : null,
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
    // The iPhone's background engine starts without the plugin set up.
    if (Platform.isIOS) await plugin.initialize(settings: LocalMessageNotifier.initSettings);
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
