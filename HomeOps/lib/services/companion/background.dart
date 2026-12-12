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
import '../../data/home_repository.dart';
import '../google/google_data.dart';
import '../home/ha_client.dart';
import '../home/home_service.dart';
import '../sync/google_auth.dart';
import '../weather/weather_service.dart';
import 'companion_engine.dart';
import 'companion_models.dart';
import 'companion_service.dart';
import 'notifier.dart';

const _uniqueName = 'homeops-companion';
const _taskName = 'homeops.companion.check';

/// The iPhone's background task: the same name as in Info.plist
/// (BGTaskSchedulerPermittedIdentifiers) and AppDelegate.swift.
const iosBackgroundTask = 'homeops.companion.check';

/// On phones that ring, while HomeOps is closed: HomeOps reads the weather,
/// Calendar/Tasks and (1.8.0) Home Assistant's devices and runs the message
/// rules, so rain, event, task and "device offline" messages come in time.
/// Android: every 15 minutes (with a network, when Android allows it; 30
/// before 1.8.0). 1.8.0, the iPhone: when iOS lets it run (iOS decides,
/// often less often). Servers and backups are not checked from the
/// background (that needs the app open); the time-based reminders are
/// planned ahead anyway.
abstract final class BackgroundCheck {
  static Future<void> update({required bool ringsHere}) async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      final wm = Workmanager();
      final name = Platform.isIOS ? iosBackgroundTask : _uniqueName;
      if (!ringsHere) {
        await wm.cancelByUniqueName(name);
        return;
      }
      await wm.initialize(backgroundDispatcher);
      await wm.registerPeriodicTask(
        name,
        _taskName,
        frequency: Platform.isIOS ? const Duration(minutes: 20) : const Duration(minutes: 15),
        initialDelay: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        // Update: the task of 1.7.0 (every 30 minutes) gets the new spacing,
        // and its timing is kept.
        existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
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
Future<void> runBackgroundCheck({AppDatabase? db, MessageNotifier? notifier, SecretStore? secrets, GoogleOAuthConfig? google, DateTime Function()? clock, HaConnector? haConnector}) async {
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
    // 1.8.0: the devices of the Home page, as Home Assistant reports them
    // now (only while the "home device offline" rule is on).
    final devices = [for (final d in HomeRepository(database, shared).devices()) if (!d.hidden) d];
    final watching = repo.rules().any((r) => r.enabled && r.kind == RuleKind.homeDevice);
    final states = devices.isNotEmpty && watching ? await HomeService.fetchStates(shared: shared, secrets: store, connector: haConnector) : null;
    final byId = {for (final e in states ?? const <HaEntity>[]) e.entityId: e};
    final homeDevices = [
      for (final d in devices)
        if (byId[d.entityId] case final e?)
          HomeDeviceHealth(entityId: d.entityId, name: d.name.isNotEmpty ? d.name : e.name, available: !e.unavailable, since: e.lastChanged)
        else
          HomeDeviceHealth(entityId: d.entityId, name: d.name.isNotEmpty ? d.name : d.entityId, available: null),
    ];
    CompanionContext context(DateTime at) {
      final main = weather.main;
      return CompanionContext(
        now: at,
        quiet: shared.quietHours,
        homeReachable: states != null,
        homeDevices: homeDevices,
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
