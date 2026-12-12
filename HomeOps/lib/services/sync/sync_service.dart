import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_log.dart';
import '../../data/database.dart';
import '../../data/repositories.dart';
import '../../data/secret_store.dart';
import 'google_auth.dart';
import 'sync_crypto.dart';
import 'sync_engine.dart';
import 'sync_store.dart';

enum SyncPhase {
  /// This build has no Google client (see scripts\google_defines.ps1).
  notConfigured,
  signedOut,

  /// Signed in, no sync data yet: choose a passphrase.
  needsNewPassphrase,

  /// Signed in, sync data exists: enter the passphrase once on this device.
  needsPassphrase,
  ready,
}

@immutable
class SyncStatus {
  const SyncStatus({
    required this.phase,
    this.account,
    this.lastSync,
    this.busy = false,
    this.busyText,
    this.error,
    this.devices = const [],
    this.warnings = const [],
  });

  final SyncPhase phase;
  final String? account;
  final DateTime? lastSync;
  final bool busy;
  final String? busyText;
  final String? error;
  final List<SyncDevice> devices;
  final List<String> warnings;

  SyncStatus copyWith({
    SyncPhase? phase,
    String? account,
    DateTime? lastSync,
    bool? busy,
    String? busyText,
    String? error,
    bool clearError = false,
    List<SyncDevice>? devices,
    List<String>? warnings,
  }) =>
      SyncStatus(
        phase: phase ?? this.phase,
        account: account ?? this.account,
        lastSync: lastSync ?? this.lastSync,
        busy: busy ?? this.busy,
        busyText: busy == false ? null : (busyText ?? this.busyText),
        error: clearError ? null : (error ?? this.error),
        devices: devices ?? this.devices,
        warnings: warnings ?? this.warnings,
      );
}

class SyncException implements Exception {
  const SyncException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What [SyncService.checkPassphrase] found (1.8.0, forgotten admin
/// password).
enum PassphraseCheck {
  /// It is the sync passphrase.
  right,
  wrong,

  /// Google Drive could not be reached and this device has no copy of the
  /// description file to check against.
  offline,

  /// No sync here (this build has no Google sign-in, nobody is signed in,
  /// or there is no synced data): there is no passphrase to check.
  noSync,
}

/// Google Drive sync of servers, passwords, SSH keys, host keys, web
/// addresses and the medicine log, end-to-end encrypted (see
/// [SyncCrypto]). Syncs at start, when the app comes back to the
/// foreground, a few seconds after a change and every 10 minutes.
class SyncService {
  SyncService({
    required AppDatabase db,
    required SecretStore secrets,
    required SettingsRepository settings,
    required SyncEngine engine,
    GoogleAuth? auth,
    SyncStore Function(GoogleAuth auth)? storeFactory,
    Future<String> Function()? deviceName,
  })  : _db = db,
        _secrets = secrets,
        _settings = settings,
        _engine = engine,
        _auth = auth,
        _storeFactory = storeFactory ?? ((a) => DriveAppDataStore(accessToken: a.accessToken)),
        _deviceName = deviceName ?? _defaultDeviceName,
        status = ValueNotifier(SyncStatus(phase: auth == null ? SyncPhase.notConfigured : SyncPhase.signedOut));

  final AppDatabase _db;
  final SecretStore _secrets;
  final SettingsRepository _settings;
  final SyncEngine _engine;
  final GoogleAuth? _auth;
  final SyncStore Function(GoogleAuth auth) _storeFactory;
  final Future<String> Function() _deviceName;
  final ValueNotifier<SyncStatus> status;

  static const dataKeyName = 'sync.data_key';
  static const _syncedTables = {
    'servers', 'ssh_keys', 'known_hosts', 'web_links', 'medications', 'medication_log',
    // 1.3
    'weather_places', 'reminder_rules', 'messages', 'backup_jobs', 'home_devices', 'home_groups', 'scenes', 'shared_settings',
  };

  /// Call after a secret that travels to the other devices changed (the
  /// Home Assistant token): syncs a few seconds later.
  Future<void> secretChanged() async {
    if (status.value.phase != SyncPhase.ready) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 6), () => unawaited(syncNow(quiet: true)));
  }

  SyncStore? _store;
  Timer? _debounce;
  Timer? _periodic;
  StreamSubscription<String>? _changes;
  Future<SyncReport?>? _running;
  bool _applying = false;

  bool get isConfigured => _auth != null;

  static Future<String> _defaultDeviceName() async {
    if (kIsWeb) return 'HomeOps Web';
    try {
      return Platform.localHostname;
    } catch (_) {
      return Platform.operatingSystem;
    }
  }

  String get deviceId {
    final all = _settings.all();
    var id = all['sync.deviceId'];
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      _settings.set('sync.deviceId', id);
    }
    return id;
  }

  DateTime? get _lastSync => DateTime.tryParse(_settings.all()['sync.lastSync'] ?? '');

  /// Reads the saved state and starts the automatic syncs.
  Future<void> start() async {
    final auth = _auth;
    if (auth == null) return;
    if (!await auth.isSignedIn) {
      status.value = const SyncStatus(phase: SyncPhase.signedOut);
      return;
    }
    final mail = await auth.email;
    final key = await _secrets.read(dataKeyName);
    status.value = SyncStatus(
      phase: key == null ? SyncPhase.needsPassphrase : SyncPhase.ready,
      account: mail,
      lastSync: _lastSync,
    );
    if (key == null) {
      unawaited(_checkCloud());
    } else {
      _startAutomatic();
      Timer(const Duration(seconds: 4), () => unawaited(syncNow(quiet: true)));
    }
  }

  void _startAutomatic() {
    _changes ??= _db.changes.where(_syncedTables.contains).listen((_) {
      if (_applying || status.value.phase != SyncPhase.ready) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(seconds: 6), () => unawaited(syncNow(quiet: true)));
    });
    _periodic ??= Timer.periodic(const Duration(minutes: 10), (_) => unawaited(syncNow(quiet: true)));
  }

  void _stopAutomatic() {
    _debounce?.cancel();
    _periodic?.cancel();
    _periodic = null;
    unawaited(_changes?.cancel());
    _changes = null;
  }

  /// Back in the foreground: catch up with the other devices.
  void onResume() {
    final last = status.value.lastSync;
    if (status.value.phase == SyncPhase.ready && (last == null || DateTime.now().difference(last) > const Duration(minutes: 1))) {
      unawaited(syncNow(quiet: true));
    }
  }

  SyncStore _storeFor(GoogleAuth a) => _store ??= _storeFactory(a);

  void _busy(String text) => status.value = status.value.copyWith(busy: true, busyText: text, clearError: true);

  void _fail(Object e) {
    final msg = e is GoogleAuthException
        ? e.message
        : e is SyncStoreException
            ? e.message
            : e is SyncDecryptError
                ? e.message
                : e is SyncException
                    ? e.message
                    : '$e';
    if (e is GoogleAuthException && e.needsSignIn) {
      _stopAutomatic();
      status.value = SyncStatus(phase: SyncPhase.signedOut, error: msg);
    } else {
      status.value = status.value.copyWith(busy: false, error: msg);
    }
    log.w('sync', 'Sync problem: $msg');
  }

  /// Opens the browser to sign in, then checks Google Drive for sync data.
  Future<void> signIn() async {
    final auth = _auth;
    if (auth == null) return;
    _busy('Waiting for the Google sign-in in your browser…');
    try {
      final mail = await auth.signIn();
      final previous = _settings.all()['sync.account'];
      if (previous != null && previous != mail) {
        // Another account: start over.
        await _secrets.delete(dataKeyName);
        await _secrets.delete(metaCopyName);
        _engine.resetState();
      }
      _settings.set('sync.account', mail);
      _store = null;
      status.value = SyncStatus(phase: SyncPhase.needsPassphrase, account: mail, busy: true, busyText: 'Looking for synced data…');
      await _checkCloud();
    } catch (e) {
      if (e is GoogleAuthException && e.cancelled) {
        status.value = status.value.copyWith(busy: false, error: e.message);
        return;
      }
      _fail(e);
    }
  }

  /// Decides between "create a passphrase" and "enter your passphrase".
  Future<void> _checkCloud() async {
    final auth = _auth;
    if (auth == null) return;
    try {
      final meta = await _readMeta(auth);
      final cached = await _secrets.read(dataKeyName);
      if (meta == null) {
        if (cached != null) await _secrets.delete(dataKeyName);
        status.value = status.value.copyWith(phase: SyncPhase.needsNewPassphrase, busy: false);
        return;
      }
      if (cached != null && SyncCrypto.keyId(base64.decode(cached)) == meta.$1.keyId) {
        status.value = status.value.copyWith(phase: SyncPhase.ready, busy: false);
        _startAutomatic();
        unawaited(syncNow());
        return;
      }
      if (cached != null) await _secrets.delete(dataKeyName);
      status.value = status.value.copyWith(phase: SyncPhase.needsPassphrase, busy: false);
    } catch (e) {
      _fail(e);
    }
  }

  Future<(SyncMeta, String)?> _readMeta(GoogleAuth auth) async {
    final store = _storeFor(auth);
    final files = await store.list();
    final f = files.where((f) => f.name == SyncMeta.fileName).firstOrNull;
    if (f == null) {
      await _secrets.delete(metaCopyName);
      return null;
    }
    final j = jsonDecode(utf8.decode(await store.download(f.id)));
    final meta = SyncMeta.fromJson((j as Map).cast<String, Object?>());
    await _keepMeta(meta);
    return (meta, f.id);
  }

  /// This device's copy of the description file (1.8.0), in secure storage
  /// next to the data key: the forgotten admin password can be reset with
  /// the sync passphrase without the internet too. Never synced.
  static const metaCopyName = 'sync.meta';

  Future<void> _keepMeta(SyncMeta meta) async {
    final j = jsonEncode(meta.toJson());
    if (await _secrets.read(metaCopyName) != j) await _secrets.write(metaCopyName, j);
  }

  Future<SyncMeta?> _keptMeta() async {
    try {
      final j = await _secrets.read(metaCopyName);
      return j == null ? null : SyncMeta.fromJson((jsonDecode(j) as Map).cast<String, Object?>());
    } catch (_) {
      return null;
    }
  }

  /// Whether [checkPassphrase] can tell on this device: sync is set up here
  /// (or was, and the description file was kept).
  Future<bool> canCheckPassphrase() async {
    if (_auth == null) return false;
    final p = status.value.phase;
    return p == SyncPhase.ready || p == SyncPhase.needsPassphrase || await _keptMeta() != null;
  }

  /// Forgot the admin password (1.8.0): whether [passphrase] is the sync
  /// passphrase. Google Drive's description file decides (a passphrase
  /// changed on another device counts); without the internet, the copy this
  /// device kept the last time it read it.
  Future<PassphraseCheck> checkPassphrase(String passphrase) async {
    final auth = _auth;
    if (auth == null || passphrase.isEmpty) return auth == null ? PassphraseCheck.noSync : PassphraseCheck.wrong;
    SyncMeta? meta;
    var reached = false;
    if (await auth.isSignedIn) {
      try {
        meta = (await _readMeta(auth).timeout(const Duration(seconds: 20)))?.$1;
        reached = true;
      } catch (e) {
        log.w('sync', 'Passphrase check: Google Drive not reached ($e)');
      }
    }
    if (!reached) meta = await _keptMeta();
    if (meta == null) return reached || await _secrets.read(dataKeyName) == null ? PassphraseCheck.noSync : PassphraseCheck.offline;
    try {
      await meta.unlock(passphrase);
      return PassphraseCheck.right;
    } on SyncDecryptError {
      return PassphraseCheck.wrong;
    }
  }

  /// First device: protects the new sync data with [passphrase].
  Future<void> createPassphrase(String passphrase) async {
    final auth = _auth;
    if (auth == null) return;
    _checkPassphrase(passphrase);
    _busy('Protecting your data with the passphrase…');
    try {
      final existing = await _readMeta(auth);
      if (existing != null) {
        status.value = status.value.copyWith(phase: SyncPhase.needsPassphrase, busy: false,
            error: 'Another device has just set up sync. Enter that passphrase.');
        return;
      }
      final (meta, key) = await SyncMeta.create(passphrase);
      await _storeFor(auth).upload(SyncMeta.fileName, Uint8List.fromList(utf8.encode(jsonEncode(meta.toJson()))));
      await _keepMeta(meta);
      await _secrets.write(dataKeyName, base64.encode(key));
      _engine.resetState();
      status.value = status.value.copyWith(phase: SyncPhase.ready, busy: false);
      _startAutomatic();
      await syncNow();
    } catch (e) {
      _fail(e);
    }
  }

  /// Other devices: unlocks the sync data with the passphrase.
  Future<void> unlock(String passphrase) async {
    final auth = _auth;
    if (auth == null) return;
    _busy('Checking the passphrase…');
    try {
      final meta = await _readMeta(auth);
      if (meta == null) {
        status.value = status.value.copyWith(phase: SyncPhase.needsNewPassphrase, busy: false);
        return;
      }
      final key = await meta.$1.unlock(passphrase);
      await _secrets.write(dataKeyName, base64.encode(key));
      _engine.resetState();
      status.value = status.value.copyWith(phase: SyncPhase.ready, busy: false);
      _startAutomatic();
      await syncNow();
    } on SyncDecryptError catch (e) {
      status.value = status.value.copyWith(busy: false, error: e.message);
    } catch (e) {
      _fail(e);
    }
  }

  /// Keeps the data, changes the passphrase other devices need from now on
  /// (devices already set up keep working).
  Future<void> changePassphrase(String passphrase) async {
    final auth = _auth;
    if (auth == null) return;
    _checkPassphrase(passphrase);
    final cached = await _secrets.read(dataKeyName);
    if (cached == null) return;
    _busy('Changing the passphrase…');
    try {
      final meta = await _readMeta(auth);
      final next = await SyncMeta.rewrap(base64.decode(cached), passphrase, created: meta?.$1.created);
      await _storeFor(auth).upload(SyncMeta.fileName, Uint8List.fromList(utf8.encode(jsonEncode(next.toJson()))), existingId: meta?.$2);
      await _keepMeta(next);
      status.value = status.value.copyWith(busy: false);
    } catch (e) {
      _fail(e);
    }
  }

  static void _checkPassphrase(String p) {
    if (p.length < 10) throw const SyncException('Use at least 10 characters.');
  }

  /// Runs a sync now (no-op if another one is running).
  Future<SyncReport?> syncNow({bool quiet = false}) {
    final running = _running;
    if (running != null) return running;
    final f = _sync(quiet: quiet);
    _running = f;
    return f.whenComplete(() => _running = null);
  }

  Future<SyncReport?> _sync({required bool quiet}) async {
    final auth = _auth;
    if (auth == null || status.value.phase != SyncPhase.ready) return null;
    final cached = await _secrets.read(dataKeyName);
    if (cached == null) {
      status.value = status.value.copyWith(phase: SyncPhase.needsPassphrase);
      return null;
    }
    if (!quiet) _busy('Syncing…');
    try {
      final meta = await _readMeta(auth);
      final key = base64.decode(cached);
      if (meta == null || meta.$1.keyId != SyncCrypto.keyId(key)) {
        // Sync data was deleted or reset on another device.
        await _secrets.delete(dataKeyName);
        _engine.resetState();
        _stopAutomatic();
        status.value = status.value.copyWith(
          phase: meta == null ? SyncPhase.needsNewPassphrase : SyncPhase.needsPassphrase,
          busy: false,
          error: meta == null
              ? 'The synced data was deleted on another device. Set up sync again to continue.'
              : 'Sync was set up again on another device. Enter the new passphrase.',
        );
        return null;
      }
      _applying = true;
      final SyncReport report;
      try {
        report = await _engine.run(
          _storeFor(auth),
          key: key,
          deviceId: deviceId,
          deviceName: await _deviceName(),
          platform: kIsWeb ? 'web' : Platform.operatingSystem,
        );
      } finally {
        // Changes this sync wrote must not start another sync.
        Timer(const Duration(milliseconds: 300), () => _applying = false);
      }
      final now = DateTime.now();
      _settings.set('sync.lastSync', now.toIso8601String());
      status.value = status.value.copyWith(
        busy: false,
        lastSync: now,
        devices: report.devices,
        warnings: report.warnings,
        clearError: true,
      );
      return report;
    } catch (e) {
      _fail(e);
      return null;
    }
  }

  Future<void> signOut() async {
    _stopAutomatic();
    await _auth?.signOut();
    await _secrets.delete(dataKeyName);
    await _secrets.delete(metaCopyName);
    _store = null;
    status.value = SyncStatus(phase: _auth == null ? SyncPhase.notConfigured : SyncPhase.signedOut);
  }

  /// Deletes every HomeOps file from Google Drive (this device keeps its
  /// data). Other devices notice and stop syncing.
  Future<void> deleteCloudData() async {
    final auth = _auth;
    if (auth == null) return;
    _busy('Deleting the synced data from Google Drive…');
    try {
      final store = _storeFor(auth);
      for (final f in await store.list()) {
        await store.delete(f.id);
      }
      await _secrets.delete(dataKeyName);
      await _secrets.delete(metaCopyName);
      _engine.resetState();
      _stopAutomatic();
      status.value = status.value.copyWith(phase: SyncPhase.needsNewPassphrase, busy: false, devices: const []);
    } catch (e) {
      _fail(e);
    }
  }

  void dispose() {
    _stopAutomatic();
    unawaited(_auth?.cancel());
  }
}
