import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/app_settings.dart';
import '../data/layout_prefs.dart';
import '../data/medication_repository.dart';
import '../data/users.dart';
import '../services/users/user_service.dart';
import '../models/activity.dart';
import '../models/server.dart';
import '../services/app_services.dart';
import '../services/companion/companion_models.dart';
import '../services/home/home_models.dart';

/// The composition root. Overridden in `main()` (and in tests).
final servicesProvider = Provider<AppServices>((ref) => throw UnimplementedError('servicesProvider must be overridden'));

/// Emits the current value of a database-backed list and re-emits whenever
/// the given [table] changes.
Stream<T> _watchTable<T>(Ref ref, String table, T Function(AppServices s) read) {
  final s = ref.watch(servicesProvider);
  final controller = StreamController<T>();
  controller.add(read(s));
  final sub = s.db.changes.where((t) => t == table).listen((_) {
    if (!controller.isClosed) controller.add(read(s));
  });
  ref.onDispose(() {
    sub.cancel();
    controller.close();
  });
  return controller.stream;
}

final serversProvider = StreamProvider<List<ServerConfig>>((ref) => _watchTable(ref, 'servers', (s) => s.servers.all()));

final medicationsProvider =
    StreamProvider<List<Medication>>((ref) => _watchTable(ref, 'medications', (s) => s.medications.all()));

/// Ticks whenever a dose is logged or removed (on this or, via sync, another device).
final medicationLogTickProvider = StreamProvider<int>((ref) {
  var n = 0;
  return _watchTable(ref, 'medication_log', (_) => n++);
});

final sshKeysProvider = StreamProvider<List<SshKeyInfo>>((ref) => _watchTable(ref, 'ssh_keys', (s) => s.keys.all()));

/// Reminder rules of the companion (synced).
final reminderRulesProvider =
    StreamProvider<List<ReminderRule>>((ref) => _watchTable(ref, 'reminder_rules', (s) => s.companionRepo.rules()));

/// Ticks when a setting shared by all devices changes (quiet hours, ...).
final sharedSettingsProvider = StreamProvider<int>((ref) {
  var n = 0;
  return _watchTable(ref, 'shared_settings', (_) => n++);
});

/// The owner's order of the sections and of each page's parts (1.6.0,
/// synced to his other devices).
final layoutProvider = Provider<LayoutPrefs>((ref) {
  ref.watch(sharedSettingsProvider);
  return LayoutPrefs.decode(ref.watch(servicesProvider).shared.get(LayoutPrefs.key));
});

/// Saves [layout] (all devices get it with the sync).
void saveLayout(WidgetRef ref, LayoutPrefs layout) => ref.read(servicesProvider).shared.set(LayoutPrefs.key, layout.encode());

final _userTicks = StreamProvider<int>((ref) => ref.watch(servicesProvider).users.ticks);

/// The users and who uses this device now (1.6.0).
final usersProvider = Provider<UsersState>((ref) {
  ref.watch(sharedSettingsProvider);
  ref.watch(_userTicks);
  return ref.watch(servicesProvider).users.read();
});

/// The user on this device now (without users set up: the admin).
final currentUserProvider = Provider<AppUser>((ref) => ref.watch(usersProvider).current);

/// Whether the user on this device may [p] (rebuilds when that changes).
bool canDo(WidgetRef ref, Perm p) => ref.watch(currentUserProvider).can(p);

/// Devices picked for the Home page (synced).
final homeDevicesProvider = StreamProvider<List<HomeDevice>>((ref) => _watchTable(ref, 'home_devices', (s) => s.homeRepo.devices()));

final homeGroupsProvider = StreamProvider<List<HomeGroup>>((ref) => _watchTable(ref, 'home_groups', (s) => s.homeRepo.groups()));

final scenesProvider = StreamProvider<List<Scene>>((ref) => _watchTable(ref, 'scenes', (s) => s.homeRepo.scenes()));

/// Ticks when watched backup jobs or their last check change.
final backupsTickProvider = StreamProvider<int>((ref) {
  final s = ref.watch(servicesProvider);
  final controller = StreamController<int>();
  var n = 0;
  controller.add(n);
  final sub = s.db.changes.where((t) => t == 'backup_jobs' || t == 'backup_state').listen((_) {
    if (!controller.isClosed) controller.add(++n);
  });
  ref.onDispose(() {
    sub.cancel();
    controller.close();
  });
  return controller.stream;
});

/// Ticks when Calendar / Tasks were read again.
final googleCacheTickProvider = StreamProvider<int>((ref) {
  var n = 0;
  return _watchTable(ref, 'google_cache', (_) => n++);
});

final recentActivityProvider =
    StreamProvider<List<ActivityEntry>>((ref) => _watchTable(ref, 'activity', (s) => s.activity.list(limit: 12)));

final knownHostsTickProvider = StreamProvider<int>((ref) {
  var n = 0;
  return _watchTable(ref, 'known_hosts', (_) => n++);
});

final discoveryTickProvider = StreamProvider<int>((ref) {
  var n = 0;
  return _watchTable(ref, 'discovered_hosts', (_) => n++);
});

/// Current settings; updates when changed anywhere.
final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() {
    final s = ref.watch(servicesProvider);
    void listener() => state = s.settings.value;
    s.settings.addListener(listener);
    ref.onDispose(() => s.settings.removeListener(listener));
    return s.settings.value;
  }

  void save(AppSettings value) => ref.read(servicesProvider).updateSettings(value);
}

/// Ticks (throttled) whenever any live state changes: connections,
/// monitoring, Docker and systemd inventories. Dashboards watch this to
/// rebuild aggregated views without rebuilding on every single event.
final liveTickProvider = StreamProvider<int>((ref) {
  final s = ref.watch(servicesProvider);
  final controller = StreamController<int>();
  var tick = 0;
  Timer? pending;
  void bump(Object? _) {
    if (pending != null) return;
    pending = Timer(const Duration(milliseconds: 400), () {
      pending = null;
      if (!controller.isClosed) controller.add(++tick);
    });
  }

  controller.add(tick);
  final subs = [
    s.connections.changes.listen(bump),
    s.monitor.updates.listen(bump),
    s.docker.changes.listen(bump),
    s.systemd.changes.listen(bump),
  ];
  ref.onDispose(() {
    pending?.cancel();
    for (final sub in subs) {
      sub.cancel();
    }
    controller.close();
  });
  return controller.stream;
});
