import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';

import '../../core/app_log.dart';
import '../../data/backup_repository.dart';
import '../../data/companion_repository.dart';
import '../../data/database.dart';
import '../../data/medication_repository.dart';
import '../../data/repositories.dart';
import '../../data/secret_store.dart';
import '../../data/weather_repository.dart';
import '../google/google_data.dart';
import '../sync/google_auth.dart';
import '../weather/weather_service.dart';
import 'companion_engine.dart';
import 'companion_service.dart';
import 'notifier.dart';

const _uniqueName = 'homeops-companion';
const _taskName = 'homeops.companion.check';

/// Android only, on devices that ring: every 30 minutes (with a network,
/// when Android allows it) HomeOps reads the weather and Calendar/Tasks and
/// runs the message rules while it is closed, so rain, event and task
/// messages come in time. Servers and backups are not checked from the
/// background (that needs the app open); the time-based reminders are
/// planned ahead anyway.
abstract final class BackgroundCheck {
  static Future<void> update({required bool ringsHere}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final wm = Workmanager();
      if (!ringsHere) {
        await wm.cancelByUniqueName(_uniqueName);
        return;
      }
      await wm.initialize(backgroundDispatcher);
      await wm.registerPeriodicTask(
        _uniqueName,
        _taskName,
        frequency: const Duration(minutes: 30),
        initialDelay: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } catch (e) {
      log.w('companion', 'Background check not available', e);
    }
  }
}

@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      await runBackgroundCheck();
    } catch (e) {
      log.w('companion', 'Background check failed', e);
    }
    return true;
  });
}

/// One background run (also called by tests with an open [db]).
Future<void> runBackgroundCheck({AppDatabase? db, MessageNotifier? notifier, SecretStore? secrets, GoogleOAuthConfig? google, DateTime Function()? clock}) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final now = (clock ?? DateTime.now)();
  final own = db == null;
  final database = db ?? AppDatabase.open(p.join((await getApplicationSupportDirectory()).path, 'homeops.db'));
  try {
    final settings = SettingsRepository(database);
    // HomeOps is open and running the rules itself.
    final last = int.tryParse(settings.all()[CompanionService.lastRunKey] ?? '');
    if (last != null && now.millisecondsSinceEpoch - last < const Duration(minutes: 5).inMilliseconds) return;

    final weather = WeatherService(db: database, repo: WeatherRepository(database))..loadCached();
    await weather.refresh(mainOnly: true);
    final store = secrets ?? OsSecretStore();
    final config = google ?? GoogleOAuthConfig.fromEnvironment();
    final data = GoogleDataService(db: database, settings: settings, auth: config == null ? null : GoogleAuth(config: config, secrets: store), clock: clock);
    await data.refresh();

    final shared = SharedSettings(database);
    final meds = MedicationRepository(database);
    final repo = CompanionRepository(database, shared);
    final backups = BackupRepository(database);
    final note = notifier ?? LocalMessageNotifier(onAction: (_, _) {});
    if (note is LocalMessageNotifier) await note.init();
    CompanionContext context(DateTime at) {
      final main = weather.main;
      return CompanionContext(
        now: at,
        quiet: shared.quietHours,
        medicines: meds.all(includeInactive: false),
        dosesToday: meds.entryIdsAround(at),
        forecast: main?.forecast,
        placeId: main?.place.id,
        placeName: main?.place.name,
        rainAlerts: main?.place.rainAlerts ?? false,
        calendarConnected: data.calendarConnected,
        events: data.events(),
        tasksConnected: data.tasksConnected,
        tasks: data.openTasks(),
        // Not checked from the background: no news about servers or drives.
        backups: backups.statuses(),
      );
    }

    final companion = CompanionService(db: database, repo: repo, meds: meds, context: context, ringHere: () => true, notifier: note, clock: clock)..foreground = false;
    await companion.run(background: true);
    companion.dispose();
    weather.dispose();
    data.dispose();
  } finally {
    if (own) database.close();
  }
}
