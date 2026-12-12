import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../core/app_log.dart';
import '../core/formatters.dart';
import '../data/app_settings.dart';
import '../data/backup_repository.dart';
import '../data/database.dart';
import '../data/companion_repository.dart';
import '../data/home_repository.dart';
import '../data/medication_repository.dart';
import '../data/repositories.dart';
import '../data/secret_store.dart';
import '../data/weather_repository.dart';
import '../models/activity.dart';
import '../models/connection.dart';
import '../models/metrics.dart';
import '../models/server.dart';
import '../ssh/connection_manager.dart';
import '../ssh/host_key_verifier.dart';
import 'activity_log.dart';
import 'backup/backup_service.dart';
import 'companion/background.dart';
import 'companion/companion_engine.dart';
import 'companion/companion_service.dart';
import 'companion/notifier.dart';
import 'credential_service.dart';
import 'discovery/discovery_service.dart';
import 'docker/docker_service.dart';
import 'files/sftp_service.dart';
import 'files/transfer_manager.dart';
import 'google/google_data.dart';
import 'health/health_service.dart';
import 'home/ha_client.dart';
import 'home/home_service.dart';
import 'home/scene_runner.dart';
import 'media/media_service.dart';
import 'monitoring/disk_meters.dart';
import 'monitoring/monitor_service.dart';
import 'music/audio_out.dart';
import 'music/music_downloads.dart';
import 'music/music_service.dart';
import 'update/update_service.dart';
import 'app_icon.dart';
import 'web/web_link_service.dart';
import '../webapp/relay_socket.dart';
import '../webapp/web_page.dart';
import '../webapp/web_site.dart';
import 'storage/drive_service.dart';
import 'sync/google_auth.dart';
import 'sync/sync_engine.dart';
import '../data/users.dart' show AppUser, Perm;
import 'sync/sync_service.dart';
import 'sync/sync_store.dart' show SyncStore;
import 'systemd/systemd_service.dart';
import 'users/user_service.dart';
import 'terminal/terminal_manager.dart';
import 'weather/weather.dart';
import 'weather/weather_service.dart';
import 'wol/wol_service.dart';

/// Composition root: owns the database, repositories and long-lived services.
class AppServices {
  AppServices._({
    required this.db,
    required this.secrets,
    required this.dataDirectory,
    this.googleConfig,
    OpenMeteoClient? weatherClient,
    http.Client? googleClient,
    HaConnector? haConnector,
    http.Client? musicClient,
    AudioOut Function()? audioOut,
    this.webSession,
    SyncStore Function(GoogleAuth auth)? syncStore,
    bool musicDownloads = true,
    http.Client? updateClient,
  })  : servers = ServerRepository(db),
        weatherRepo = WeatherRepository(db),
        keys = KeyRepository(db),
        knownHosts = KnownHostRepository(db),
        metricsRepo = MetricsRepository(db),
        snapshots = SnapshotRepository(db),
        inventory = InventoryRepository(db),
        activityRepo = ActivityRepository(db),
        discoveryRepo = DiscoveryRepository(db),
        settingsRepo = SettingsRepository(db),
        webLinks = WebLinkRepository(db),
        medications = MedicationRepository(db),
        backupRepo = BackupRepository(db) {
    settings = ValueNotifier(AppSettings.load(settingsRepo));
    Fmt.use24h = settings.value.use24h;
    weather = WeatherService(db: db, repo: weatherRepo, client: weatherClient);
    shared = SharedSettings(db);
    users = UserService(shared: shared, local: settingsRepo);
    homeRepo = HomeRepository(db, shared);
    home = HomeService(
      db: db,
      secrets: secrets,
      shared: shared,
      repo: homeRepo,
      connector: haConnector,
      onTokenChanged: () => unawaited(sync.secretChanged()),
    );
    scenes = SceneRunner(home);
    companionRepo = CompanionRepository(db, shared);
    companion = CompanionService(
      db: db,
      repo: companionRepo,
      meds: medications,
      context: companionContext,
      ringHere: () => ringsHere,
    );
    activity = ActivityLog(activityRepo);
    credentials = CredentialService(secrets, keys);
    hostKeys = HostKeyVerifier(knownHosts, activity);
    final site = WebSite.current;
    connections = ConnectionManager(
      servers: servers,
      credentials: credentials,
      verifier: hostKeys,
      activity: activity,
      connectTimeout: () => Duration(seconds: settings.value.connectTimeoutSec),
      // HomeOps Web (1.7.0): SSH through the website's core (the browser
      // cannot open TCP connections).
      socketFactory: site == null ? null : (host, port, timeout) => RelaySocket.connect(site, host, port, timeout),
    );
    monitor = MonitorService(
      connections: connections,
      servers: servers,
      metrics: metricsRepo,
      snapshots: snapshots,
      settings: () => settings.value,
      onSample: _onSample,
    );
    docker = DockerService(connections: connections, inventory: inventory, snapshots: snapshots, activity: activity);
    drives = DriveService(connections: connections, docker: docker, activity: activity);
    wol = WolService(
      connections: connections,
      servers: servers,
      activity: activity,
      refreshNow: (id) => unawaited(monitor.refreshNow(id)),
    );
    systemd = SystemdService(connections: connections, inventory: inventory, snapshots: snapshots, activity: activity);
    backups = BackupService(connections: connections, servers: servers, repo: backupRepo);
    files = SftpService(connections: connections, activity: activity);
    media = MediaService(files: files, activity: activity);
    transfers = TransferManager(connections: connections, activity: activity);
    terminals = TerminalManager(
      connections: connections,
      activity: activity,
      scrollback: () => settings.value.terminalScrollback,
    );
    discovery = DiscoveryService(
      repo: discoveryRepo,
      servers: servers,
      knownHosts: knownHosts,
      secrets: secrets,
      settings: () => settings.value,
      activity: activity,
    );
    syncEngine = SyncEngine(
      db: db,
      secrets: secrets,
      callbacks: SyncCallbacks(
        serverChanged: connections.serverUpdated,
        serverRemoved: (id) async {
          final s = servers.get(id);
          if (s != null) await deleteServer(s, viaSync: true);
        },
        serverRekeyed: (oldId, newId) {
          terminals.closeAllFor(oldId);
          connections.remove(oldId);
          monitor.forget(oldId);
        },
      ),
    );
    final oauth = googleConfig;
    final web = webSession;
    googleAuth = oauth == null
        ? null
        : GoogleAuth(
            config: oauth,
            secrets: secrets,
            client: googleClient,
            // HomeOps Web: tokens from the website's core.
            webTokens: site == null || web == null ? null : site.googleToken,
            webEmail: web?.email,
            webScopes: web?.scopes ?? '',
            // iPhone (1.5.0): the sign-in page opens in Safari inside HomeOps
            // (SFSafariViewController, which Google allows), so HomeOps stays
            // in front and its one-time 127.0.0.1 answer can arrive; iOS
            // pauses apps in the background, which broke it in Safari itself.
            openBrowser: (u) => launchUrl(u, mode: !kIsWeb && Platform.isIOS ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication),
            onWaiting: (waiting) async {
              if (waiting) {
                await media.launcher.hold('signin', headline: 'HomeOps is waiting for Google', text: 'Finish the sign-in in the browser, then come back.');
                return;
              }
              await media.launcher.release('signin');
              if (!kIsWeb && Platform.isIOS) {
                try {
                  await closeInAppWebView();
                } catch (_) {}
              }
            },
          );
    sync = SyncService(
      db: db,
      secrets: secrets,
      settings: settingsRepo,
      engine: syncEngine,
      auth: googleAuth,
      storeFactory: syncStore,
      deviceName: _deviceName,
    );
    google = GoogleDataService(db: db, settings: settingsRepo, auth: googleAuth, client: googleClient);
    health = HealthService(shared: shared, settings: settingsRepo, meds: medications);
    // 1.7.0: on Android and the iPhone the system's own player plays the
    // queue (its media session keeps HomeOps running, with the song on the
    // lock screen and in the notification), so no notification of HomeOps'
    // own is held for the music any more.
    music = MusicService(
      shared: shared,
      local: settingsRepo,
      secrets: secrets,
      audio: audioOut,
      httpClient: musicClient,
      onSecretChanged: () => unawaited(sync.secretChanged()),
      // 1.8.0: downloads in HomeOps' own data folder (not in the browser).
      downloads: kIsWeb || dataDirectory.isEmpty || !musicDownloads
          ? null
          : MusicDownloads(directory: p.join(dataDirectory, 'music'), local: settingsRepo, httpClient: musicClient),
    );
    webLink = WebLinkService(services: this);
    updates = UpdateService(local: settingsRepo, downloadDir: dataDirectory.isEmpty ? '' : p.join(dataDirectory, 'updates'), httpClient: updateClient);
    // A server or password from another device (sync).
    _musicChanges = db.changes.where((t) => t == 'shared_settings' || t == 'secrets').listen((_) => unawaited(music.reload()));
    // A user who may not use the music: it stops.
    users.ticks.listen((_) {
      if (!users.can(Perm.music)) unawaited(music.stop());
    });
  }

  StreamSubscription<String>? _musicChanges;

  /// Google sign-in client of this build (null: sync not available).
  final GoogleOAuthConfig? googleConfig;

  static Future<String> _deviceName() async {
    if (kIsWeb) return 'HomeOps Web';
    if (Platform.isAndroid) {
      try {
        final n = await const MethodChannel('homeops/media').invokeMethod<String>('deviceName');
        if (n != null && n.trim().isNotEmpty) return n.trim();
      } catch (_) {}
      return 'Android device';
    }
    try {
      return Platform.localHostname;
    } catch (_) {
      return Platform.operatingSystem;
    }
  }

  /// Opens the on-device database in the platform's private app data
  /// directory and wires all services.
  static Future<AppServices> create() async {
    if (kIsWeb) return _createInBrowser();
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final dbPath = p.join(dir.path, 'homeops.db');
    final services = AppServices._(
      db: AppDatabase.open(dbPath),
      secrets: OsSecretStore(),
      dataDirectory: dir.path,
      googleConfig: GoogleOAuthConfig.fromEnvironment(),
    );
    log.i('app', 'Database at $dbPath');
    services._startHousekeeping();
    services.wol.start();
    services.weather.start();
    unawaited(services.sync.start());
    unawaited(services.google.start());
    unawaited(services.health.start());
    services.home.start();
    final notifier = LocalMessageNotifier(onAction: (key, action) => unawaited(services.companion.answer(key, action)));
    await notifier.init();
    services.companion.notifier = notifier;
    services.companion.start();
    // 1.8.0: a phone that rings asks once for the permission to notify (the
    // iPhone shows nothing without it, nor does Android 13 and later). Later
    // the Message rules page shows the state and the phone's settings.
    const askedKey = 'notify.permission.asked';
    if (services.ringsHere && services.settingsRepo.all()[askedKey] != '1') {
      services.settingsRepo.set(askedKey, '1');
      unawaited(notifier.requestPermission());
    }
    unawaited(BackgroundCheck.update(ringsHere: services.ringsHere));
    unawaited(services.music.start());
    services.webLink.start();
    // 1.8.0: updates from GitHub, looked for once a day.
    unawaited(services.updates.start().then((_) => services.updates.checkDaily()));
    // 1.6.0: another user on this device: notifications on or off.
    services.users.ticks.listen((_) {
      unawaited(BackgroundCheck.update(ringsHere: services.ringsHere));
      unawaited(services.companion.run());
    });
    return services;
  }

  /// HomeOps Web (1.7.0): the app in a browser, served by the core on C1.
  /// The core already checked the admin's password; the browser keeps no
  /// data of its own: the encrypted sync brings everything, as on a new
  /// device, with the key the core gives to the signed-in admin.
  static Future<AppServices> _createInBrowser() async {
    final origin = pageOrigin();
    if (origin == null) throw StateError('No web page.');
    final site = WebSite(origin);
    WebSite.current = site;
    final session = await site.session();
    if (session == null) {
      goToSignIn();
      throw const WebSiteException('Signed out of HomeOps Web.', signedOut: true);
    }
    await prepareDatabase();
    final secrets = MemorySecretStore();
    await secrets.write(SyncService.dataKeyName, session.key);
    final services = AppServices._(
      db: AppDatabase.inMemory(),
      secrets: secrets,
      dataDirectory: '',
      // Only to switch the sync on: the tokens come from the core.
      googleConfig: GoogleOAuthConfig(clientId: 'homeops-web', clientSecret: ''),
      webSession: session,
    );
    services.settingsRepo.set('sync.deviceId', session.deviceId);
    if (session.email != null) services.settingsRepo.set('sync.account', session.email!);
    // The admin signed in on the website.
    services.settingsRepo.set(UserService.currentKey, AppUser.adminId);
    services._startHousekeeping();
    services.weather.start();
    await services.sync.start();
    await services.sync.syncNow();
    unawaited(services.google.start());
    services.home.start();
    services.companion.start();
    unawaited(services.music.start());
    log.i('app', 'HomeOps Web started');
    return services;
  }

  /// In-memory services for tests (nothing is fetched from the internet
  /// unless a [weatherClient] stand-in is given and started).
  @visibleForTesting
  factory AppServices.forTesting({
    SecretStore? secrets,
    GoogleOAuthConfig? googleConfig,
    OpenMeteoClient? weatherClient,
    http.Client? googleClient,
    HaConnector? haConnector,
    http.Client? musicClient,
    AudioOut Function()? audioOut,
    WebSession? webSession,
    SyncStore Function(GoogleAuth auth)? syncStore,
    String? dataDirectory,
    http.Client? updateClient,
  }) =>
      AppServices._(
        db: AppDatabase.inMemory(),
        secrets: secrets ?? MemorySecretStore(),
        // A test that saves files (music downloads) gives its own folder.
        dataDirectory: dataDirectory ?? Directory.systemTemp.path,
        googleConfig: googleConfig,
        weatherClient: weatherClient,
        googleClient: googleClient,
        haConnector: haConnector,
        musicClient: musicClient,
        // Tests never play sound.
        audioOut: audioOut ?? SilentAudioOut.new,
        webSession: webSession,
        // A stand-in for Google Drive (never the real one in tests).
        syncStore: syncStore,
        // Downloads only in a folder of the test's own (never in the shared
        // temporary folder).
        musicDownloads: dataDirectory != null,
        // GitHub's stand-in; without one, a test that checks gets an error
        // (no test reaches GitHub).
        updateClient: updateClient ?? _NoNetworkClient(),
      );

  final AppDatabase db;
  final SecretStore secrets;
  final String dataDirectory;

  final ServerRepository servers;
  final KeyRepository keys;
  final KnownHostRepository knownHosts;
  final MetricsRepository metricsRepo;
  final SnapshotRepository snapshots;
  final InventoryRepository inventory;
  final ActivityRepository activityRepo;
  final DiscoveryRepository discoveryRepo;
  final SettingsRepository settingsRepo;
  final WebLinkRepository webLinks;
  final MedicationRepository medications;
  final BackupRepository backupRepo;
  late final BackupService backups;

  late final ValueNotifier<AppSettings> settings;
  late final ActivityLog activity;
  late final CredentialService credentials;
  late final HostKeyVerifier hostKeys;
  late final ConnectionManager connections;
  late final MonitorService monitor;
  late final DockerService docker;

  /// Mounting external drives as the server's /etc/fstab says (1.5.0).
  late final DriveService drives;

  /// Apple Health on the iPhone: sleep and Medications, read only (1.5.0).
  late final HealthService health;
  late final WolService wol;
  late final SystemdService systemd;
  late final SftpService files;
  late final MediaService media;
  late final TransferManager transfers;
  late final TerminalManager terminals;
  late final DiscoveryService discovery;
  late final SyncEngine syncEngine;
  late final SyncService sync;

  /// Google sign-in shared by sync and Calendar/Tasks (null: no client).
  late final GoogleAuth? googleAuth;
  late final GoogleDataService google;
  final WeatherRepository weatherRepo;
  late final WeatherService weather;
  late final SharedSettings shared;

  /// 1.6.0: who uses HomeOps on this device, and what they may do.
  late final UserService users;

  /// 1.6.0: the music server (Navidrome) and the player.
  late final MusicService music;

  /// 1.7.0: the app icon on this device's home screen.
  final AppIconService appIcon = AppIconService();

  /// 1.7.0: HomeOps Web on C1 (the app connects the website: its settings
  /// go to the server over this app's own SSH connection).
  late final WebLinkService webLink;

  /// 1.8.0: updates from GitHub (Settings > About).
  late final UpdateService updates;

  /// HomeOps Web (1.7.0): who signed in on the website (null in the apps).
  final WebSession? webSession;

  /// Whether this is HomeOps Web in a browser.
  bool get inBrowser => webSession != null;
  late final CompanionRepository companionRepo;
  late final CompanionService companion;
  late final HomeRepository homeRepo;
  late final HomeService home;
  late final SceneRunner scenes;

  /// Whether this device shows message notifications ([AppSettings.notifyHere]:
  /// automatic = phones yes, tablets and computers no). 1.6.0: never while
  /// a user who may not see messages uses it (the owner's medicines and
  /// calendar stay his).
  bool get ringsHere {
    if (!users.can(Perm.messages)) return false;
    switch (settings.value.notifyHere) {
      case 'on':
        return true;
      case 'off':
        return false;
    }
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return false;
    final view = PlatformDispatcher.instance.views.firstOrNull;
    if (view == null) return false;
    final size = view.physicalSize / view.devicePixelRatio;
    return size.shortestSide < 600;
  }

  /// The situation the companion's rules look at.
  CompanionContext companionContext(DateTime now) {
    final main = weather.main;
    final health = <ServerHealth>[];
    final drives = <DriveStatus>[];
    for (final s in servers.all()) {
      if (!s.monitoringEnabled) continue;
      final info = connections.info(s.id);
      final online = switch (info.status) {
        ConnectionStatus.connected => true,
        ConnectionStatus.unreachable || ConnectionStatus.failed => false,
        _ => null,
      };
      health.add(ServerHealth(id: s.id, name: s.name, online: online, since: info.since));
      final m = monitor.current(s.id).metrics;
      if (online == true && m != null) {
        for (final d in diskMetersFor(s, m)) {
          if (!d.measured) continue;
          drives.add(DriveStatus(serverId: s.id, serverName: s.name, label: d.label, mount: d.mount, connected: d.connected, percent: d.usage?.percent));
        }
      }
    }
    // 1.8.0: the devices of the Home page, as Home Assistant reports them.
    final homeDevices = [
      for (final d in home.visibleDevices())
        if (home.entity(d.entityId) case final e?)
          HomeDeviceHealth(entityId: d.entityId, name: home.nameOf(d), available: !e.unavailable, since: e.lastChanged)
        else
          HomeDeviceHealth(entityId: d.entityId, name: home.nameOf(d), available: null),
    ];
    return CompanionContext(
      now: now,
      quiet: shared.quietHours,
      homeReachable: home.status.value.phase == HomePhase.connected,
      homeDevices: homeDevices,
      medicines: medications.all(includeInactive: false),
      // 1.6.0: the medicine day starts at 2:00 AM, so around midnight two
      // calendar days count.
      dosesToday: medications.entryIdsAround(now),
      forecast: main?.forecast,
      placeId: main?.place.id,
      placeName: main?.place.name,
      rainAlerts: main?.place.rainAlerts ?? false,
      calendarConnected: google.calendarConnected,
      events: google.events(),
      tasksConnected: google.tasksConnected,
      tasks: google.openTasks(),
      servers: health,
      backups: backups.statuses(),
      drives: drives,
    );
  }

  Timer? _inventoryTimer;
  Timer? _housekeepingTimer;
  static const _uuid = Uuid();

  void updateSettings(AppSettings s) {
    final ringBefore = ringsHere;
    s.save(settingsRepo);
    Fmt.use24h = s.use24h;
    settings.value = s;
    if (ringsHere != ringBefore) unawaited(BackgroundCheck.update(ringsHere: ringsHere));
  }

  /// Starts monitoring and the slower background inventory refresh used by
  /// the overview (Docker and systemd summaries).
  void startBackground() {
    monitor.start();
    // Scheduled backups run in the apps, not in an open browser tab (they
    // would run twice).
    if (!inBrowser) backups.start();
    _inventoryTimer ??= Timer.periodic(const Duration(seconds: 60), (_) => refreshInventories());
    Timer(const Duration(seconds: 8), refreshInventories);
  }

  void pauseBackground() {
    monitor.pause();
  }

  void resumeBackground() {
    connections.resetBackoff();
    monitor.resume();
  }

  /// Refreshes Docker and systemd listings of servers that are connected.
  Future<void> refreshInventories() async {
    for (final s in servers.all()) {
      if (!s.monitoringEnabled) continue;
      final c = connections.existing(s.id);
      if (c == null || !c.isConnected) continue;
      unawaited(docker.refresh(s).then((_) {}, onError: (Object e) => log.d('inventory', 'docker ${s.name}: $e')));
      unawaited(systemd.refresh(s).then((_) {}, onError: (Object e) => log.d('inventory', 'systemd ${s.name}: $e')));
    }
  }

  void _startHousekeeping() {
    void run() {
      try {
        final n = activity.purge(Duration(days: settings.value.activityRetentionDays));
        if (n > 0) log.i('app', 'Purged $n activity entries');
      } catch (e) {
        log.w('app', 'Housekeeping failed', e);
      }
    }

    run();
    _housekeepingTimer = Timer.periodic(const Duration(hours: 6), (_) => run());
  }

  // ---- server management ------------------------------------------------

  ServerConfig newServer({
    required String name,
    required String host,
    int port = 22,
    required String username,
    AuthMethod authMethod = AuthMethod.key,
    String? keyId,
    SudoMode sudoMode = SudoMode.none,
    List<String> alternateAddresses = const [],
    String? tailscaleNodeId,
    String? tailscaleName,
    String notes = '',
    List<String> tags = const [],
  }) {
    final now = DateTime.now();
    return ServerConfig(
      id: _uuid.v4(),
      name: name.trim(),
      host: host.trim(),
      port: port,
      username: username.trim(),
      authMethod: authMethod,
      keyId: keyId,
      sudoMode: sudoMode,
      alternateAddresses: alternateAddresses,
      tailscaleNodeId: tailscaleNodeId,
      tailscaleName: tailscaleName,
      notes: notes,
      tags: tags,
      sortOrder: servers.nextSortOrder(),
      createdAt: now,
      updatedAt: now,
    );
  }

  /// Every successful measurement of a server.
  void _onSample(ServerConfig server, ServerMetrics metrics) {
    // Remember newly found USB drives, so they keep their meter (and show
    // "Not connected") when they are unplugged later.
    final current = servers.get(server.id);
    if (current == null) return;
    final remember = metersToRemember(current, metrics);
    if (remember != null) {
      final updated = current.copyWith(diskMeters: remember);
      servers.upsert(updated);
      connections.serverUpdated(updated);
      log.i('monitor', '${server.name}: meter added for ${remember.map((m) => m.mount).join(', ')}');
    }
  }

  void saveServer(ServerConfig server, {bool isNew = false}) {
    servers.upsert(server);
    if (!isNew) connections.serverUpdated(server);
    activity.record(
      category: ActivityCategory.server,
      action: isNew ? 'Server added' : 'Server updated',
      outcome: ActivityOutcome.success,
      server: server,
      target: server.displayAddress,
    );
  }

  Future<void> deleteServer(ServerConfig server, {bool viaSync = false}) async {
    terminals.closeAllFor(server.id);
    connections.remove(server.id);
    monitor.forget(server.id);
    servers.delete(server.id);
    await credentials.deleteServerSecrets(server.id);
    activity.record(
      category: ActivityCategory.server,
      action: 'Server removed',
      outcome: ActivityOutcome.info,
      server: server,
      message: viaSync
          ? 'Removed on another device (sync). Stored credentials, host key and history were deleted here too.'
          : 'Stored credentials, host key and history for this server were deleted.',
    );
  }

  void dispose() {
    _inventoryTimer?.cancel();
    _housekeepingTimer?.cancel();
    unawaited(media.dispose());
    sync.dispose();
    monitor.dispose();
    terminals.dispose();
    wol.dispose();
    weather.dispose();
    google.dispose();
    health.dispose();
    companion.dispose();
    connections.dispose();
    docker.dispose();
    systemd.dispose();
    backups.dispose();
    unawaited(_musicChanges?.cancel());
    webLink.dispose();
    updates.dispose();
    music.dispose();
    appIcon.dispose();
    home.dispose();
    users.dispose();
    db.close();
  }
}

/// Tests: nothing reaches GitHub (every request answers 503).
class _NoNetworkClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async => http.StreamedResponse(const Stream<List<int>>.empty(), 503);
}
