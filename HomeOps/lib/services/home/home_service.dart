import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/app_log.dart';
import '../../data/companion_repository.dart';
import '../../data/database.dart';
import '../../data/home_repository.dart';
import '../../data/secret_store.dart';
import 'ha_client.dart';
import 'home_models.dart';
import 'light_colors.dart';

export 'light_colors.dart';

enum HomePhase { notSetUp, connecting, connected, offline, authFailed }

@immutable
class HomeStatus {
  const HomeStatus({this.phase = HomePhase.notSetUp, this.base, this.via, this.haVersion, this.user, this.admin = false, this.error});
  final HomePhase phase;

  /// Address in use.
  final Uri? base;

  /// "home Wi-Fi" or "Tailscale".
  final String? via;
  final String? haVersion;
  final String? user;

  /// The token belongs to an administrator (HomeOps should use the
  /// non-admin "homeops" user).
  final bool admin;
  final String? error;

  bool get connected => phase == HomePhase.connected;

  String get label => switch (phase) {
        HomePhase.notSetUp => 'Home Assistant not set up',
        HomePhase.connecting => 'Connecting to Home Assistant…',
        HomePhase.connected => 'Home Assistant · via ${via ?? base?.host ?? '?'}',
        HomePhase.offline => 'Home Assistant not reachable',
        HomePhase.authFailed => 'Home Assistant refused the token',
      };
}

enum OpOutcome { confirmed, notConfirmed, failed, skipped }

/// How an action ended. "confirmed" only when Home Assistant reported the
/// new state of the device itself.
@immutable
class OpResult {
  const OpResult(this.outcome, this.message, {this.state});
  const OpResult.confirmed(this.message, {this.state}) : outcome = OpOutcome.confirmed;
  const OpResult.notConfirmed(this.message, {this.state}) : outcome = OpOutcome.notConfirmed;
  const OpResult.failed(this.message) : outcome = OpOutcome.failed, state = null;
  const OpResult.skipped(this.message) : outcome = OpOutcome.skipped, state = null;
  final OpOutcome outcome;
  final String message;
  final HaEntity? state;
  bool get ok => outcome == OpOutcome.confirmed;
}

/// An action on a device: waiting for its confirmation, or just finished.
@immutable
class DeviceOp {
  const DeviceOp({required this.entityId, required this.label, required this.started, this.result});
  final String entityId;

  /// "Switching on…"
  final String label;
  final DateTime started;
  final OpResult? result;
  bool get pending => result == null;
}

/// Answer of a connection test, per address.
@immutable
class HomeTest {
  const HomeTest({required this.address, required this.via, this.ok = false, this.message = '', this.version, this.user, this.admin = false, this.entities = 0});
  final String address;
  final String via;
  final bool ok;
  final String message;
  final String? version;
  final String? user;
  final bool admin;
  final int entities;
}

/// Home Assistant for the Home page: one WebSocket connection (home Wi-Fi
/// or Tailscale address, whichever answers), the live states of all
/// entities, and actions that report success only after Home Assistant
/// reported the device's new state.
class HomeService {
  HomeService({
    required AppDatabase db,
    required SecretStore secrets,
    required SharedSettings shared,
    required this.repo,
    HaConnector? connector,
    this.confirmTimeout = const Duration(seconds: 10),
    this.appTimeout = const Duration(seconds: 15),
    this.tvStepTimeout = const Duration(milliseconds: 1500),
    this.tvSettle = const Duration(milliseconds: 700),
    this.onTokenChanged,
  })  : _db = db,
        _secrets = secrets,
        _shared = shared,
        _connector = connector ?? HaConnection.connect;

  final AppDatabase _db;
  final SecretStore _secrets;
  final SharedSettings _shared;
  final HomeRepository repo;
  final HaConnector _connector;

  /// How long a device may take to report its new state.
  final Duration confirmTimeout;

  /// How long the Apple TV may take to report the opened app.
  final Duration appTimeout;

  /// The Bluetooth shortcut: how long one Menu press may take to close
  /// Settings, and the pause before keys are sent to a screen that just
  /// opened.
  final Duration tvStepTimeout;
  final Duration tvSettle;

  /// Called after the token was changed here (sync sends it on).
  final void Function()? onTokenChanged;

  static const homeUrlKey = 'ha.url.home';
  static const tailscaleUrlKey = 'ha.url.tailscale';

  final ValueNotifier<HomeStatus> status = ValueNotifier(const HomeStatus());

  /// Ticks when an entity state or a device action changed.
  final ValueNotifier<int> tick = ValueNotifier(0);

  final Map<String, HaEntity> _entities = {};
  final Map<String, DeviceOp> _ops = {};
  HaConnection? _conn;
  StreamSubscription<HaEntity>? _stateSub;
  StreamSubscription<String>? _removedSub;
  StreamSubscription<String>? _dbSub;
  Timer? _retry;
  Timer? _debounce;
  int _failures = 0;
  bool _paused = false;
  bool _connecting = false;
  bool _disposed = false;

  // ---- settings -----------------------------------------------------------

  String get homeUrl => _shared.get(homeUrlKey) ?? '';
  String get tailscaleUrl => _shared.get(tailscaleUrlKey) ?? '';

  /// The addresses to try, with where they lead.
  List<(Uri, String)> get addresses => [
        if (parseAddress(homeUrl) case final u?) (u, 'home Wi-Fi'),
        if (parseAddress(tailscaleUrl) case final u?) (u, 'Tailscale'),
      ];

  /// "192.168.1.20:8123" or "http://c1:8123" -> http://192.168.1.20:8123.
  static Uri? parseAddress(String s) {
    var t = s.trim();
    if (t.isEmpty) return null;
    if (!t.contains('://')) t = 'http://$t';
    final u = Uri.tryParse(t);
    if (u == null || u.host.isEmpty || !(u.scheme == 'http' || u.scheme == 'https')) return null;
    return Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : (u.scheme == 'http' ? 8123 : null), path: u.path == '/' ? '' : u.path);
  }

  Future<bool> hasToken() async => ((await _secrets.read(SecretKeys.homeAssistantToken)) ?? '').isNotEmpty;

  /// Saves the addresses (synced) and, if given, a new token (secure
  /// storage; synced inside the encrypted sync), then connects.
  Future<void> configure({required String home, required String tailscale, String? token}) async {
    _shared.set(homeUrlKey, home.trim());
    _shared.set(tailscaleUrlKey, tailscale.trim());
    if (token != null && token.trim().isNotEmpty) {
      await _secrets.write(SecretKeys.homeAssistantToken, token.trim());
      onTokenChanged?.call();
    }
    await reconnect();
  }

  /// Removes the token from this device's secure storage and disconnects.
  Future<void> forgetToken() async {
    await _secrets.delete(SecretKeys.homeAssistantToken);
    await _disconnect();
    status.value = const HomeStatus();
  }

  // ---- connection ---------------------------------------------------------

  void start() {
    repo.ensureDefaultScenes();
    // Addresses (and with them the token) can arrive by sync.
    _dbSub ??= _db.changes.where((t) => t == 'shared_settings').listen((_) {
      if (status.value.connected) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(seconds: 2), () => unawaited(_connect()));
    });
    unawaited(_connect());
  }

  /// The app went to the background: close the connection (saves battery;
  /// states are read again on return).
  void pause() {
    _paused = true;
    _retry?.cancel();
    unawaited(_disconnect());
  }

  void resume() {
    _paused = false;
    if (_conn == null) unawaited(_connect());
  }

  Future<void> reconnect() async {
    await _disconnect();
    _failures = 0;
    await _connect();
  }

  Future<void> _disconnect() async {
    final c = _conn;
    _conn = null;
    await _stateSub?.cancel();
    await _removedSub?.cancel();
    _stateSub = null;
    _removedSub = null;
    if (c != null) await c.close();
  }

  Future<void> _connect() async {
    if (_connecting || _paused || _disposed || _conn != null) return;
    _connecting = true;
    try {
      final token = await _secrets.read(SecretKeys.homeAssistantToken);
      final list = addresses;
      if (token == null || token.isEmpty || list.isEmpty) {
        status.value = const HomeStatus();
        return;
      }
      if (status.value.phase != HomePhase.offline) status.value = const HomeStatus(phase: HomePhase.connecting);
      final r = await _firstAnswer(list, token);
      if (_disposed) {
        await r.$1?.close();
        return;
      }
      final c = r.$1;
      if (c == null) {
        final auth = r.$3;
        status.value = HomeStatus(phase: auth ? HomePhase.authFailed : HomePhase.offline, error: r.$2);
        // A refused token does not get better by retrying.
        if (!auth) _scheduleRetry();
        return;
      }
      await _attach(c, r.$4 ?? c.base.host);
    } catch (e) {
      status.value = HomeStatus(phase: HomePhase.offline, error: '$e');
      _scheduleRetry();
    } finally {
      _connecting = false;
    }
  }

  /// How long a home Wi-Fi answer waits for the Tailscale one, which is
  /// preferred: it is encrypted, the home Wi-Fi connection is not.
  static const tailscaleGrace = Duration(milliseconds: 1500);

  /// Tries all addresses at once; the first that logs in wins, except that
  /// Tailscale is preferred when it answers within [tailscaleGrace].
  /// Returns (connection, errors, token refused, via).
  Future<(HaConnection?, String, bool, String?)> _firstAnswer(List<(Uri, String)> list, String token) async {
    final done = Completer<(HaConnection?, String, bool, String?)>();
    final errors = <String>[];
    var left = list.length;
    var refused = false;
    final hasTailscale = list.any((x) => x.$2 == 'Tailscale');
    (HaConnection, String)? waiting;
    Timer? grace;
    void finish(HaConnection c, String via) {
      grace?.cancel();
      if (done.isCompleted) {
        unawaited(c.close());
        return;
      }
      final w = waiting;
      if (w != null && !identical(w.$1, c)) unawaited(w.$1.close());
      done.complete((c, '', false, via));
    }

    for (final (u, via) in list) {
      unawaited(_connector(u, token, timeout: const Duration(seconds: 6)).then((c) {
        left--;
        if (done.isCompleted) {
          unawaited(c.close());
        } else if (via != 'Tailscale' && hasTailscale && left > 0) {
          waiting = (c, via);
          grace = Timer(tailscaleGrace, () => finish(c, via));
        } else {
          finish(c, via);
        }
      }, onError: (Object e) {
        left--;
        errors.add('$via: ${e is HaException ? e.message : e}');
        if (e is HaException && e.authFailed) refused = true;
        if (left > 0 || done.isCompleted) return;
        final w = waiting;
        if (w != null) {
          finish(w.$1, w.$2);
        } else {
          done.complete((null, errors.join(' · '), refused, null));
        }
      }));
    }
    return done.future;
  }

  Future<void> _attach(HaConnection c, String via) async {
    try {
      // Subscribe first, then read: no change gets lost in between.
      await c.subscribeStates();
      final states = await c.states();
      var user = '?';
      var admin = false;
      try {
        (user, admin) = await c.currentUser();
      } catch (_) {}
      _conn = c;
      _entities
        ..clear()
        ..addEntries(states.map((s) => MapEntry(s.entityId, s)));
      _stateSub = c.stateChanges.listen((e) {
        _entities[e.entityId] = e;
        _bump();
      });
      _removedSub = c.removed.listen((id) {
        _entities.remove(id);
        _bump();
      });
      unawaited(c.done.then((_) {
        if (_conn != c) return;
        _conn = null;
        status.value = HomeStatus(phase: HomePhase.offline, error: 'The connection was lost.', via: via);
        if (!_paused && !_disposed) _scheduleRetry();
      }));
      _failures = 0;
      status.value = HomeStatus(phase: HomePhase.connected, base: c.base, via: via, haVersion: c.haVersion, user: user, admin: admin);
      log.i('home', 'Connected to Home Assistant ${c.haVersion ?? ''} via $via (${states.length} entities)');
      _bump();
    } catch (e) {
      await c.close();
      rethrow;
    }
  }

  void _scheduleRetry() {
    if (_paused || _disposed) return;
    _retry?.cancel();
    const steps = [5, 10, 30, 60];
    final s = steps[_failures.clamp(0, steps.length - 1)];
    _failures++;
    _retry = Timer(Duration(seconds: s), () => unawaited(_connect()));
  }

  /// Checks addresses and token without changing anything.
  Future<List<HomeTest>> test({required String home, required String tailscale, required String token}) async {
    final out = <HomeTest>[];
    for (final (raw, via) in [(home, 'home Wi-Fi'), (tailscale, 'Tailscale')]) {
      if (raw.trim().isEmpty) continue;
      final u = parseAddress(raw);
      if (u == null) {
        out.add(HomeTest(address: raw, via: via, message: 'Not an address. Use for example 192.168.1.20:8123.'));
        continue;
      }
      try {
        final c = await _connector(u, token.trim(), timeout: const Duration(seconds: 6));
        try {
          final states = await c.states();
          var user = '?';
          var admin = false;
          try {
            (user, admin) = await c.currentUser();
          } catch (_) {}
          out.add(HomeTest(address: u.toString(), via: via, ok: true, version: c.haVersion, user: user, admin: admin, entities: states.length, message: 'Connected'));
        } finally {
          await c.close();
        }
      } on HaException catch (e) {
        out.add(HomeTest(address: u.toString(), via: via, message: e.message));
      } catch (e) {
        out.add(HomeTest(address: u.toString(), via: via, message: '$e'));
      }
    }
    return out;
  }

  // ---- states -------------------------------------------------------------

  HaEntity? entity(String id) => _entities[id];
  List<HaEntity> get entities => _entities.values.toList()..sort((a, b) => a.entityId.compareTo(b.entityId));
  DeviceOp? op(String entityId) => _ops[entityId];

  /// Name shown for a device: the user's, else Home Assistant's.
  String nameOf(HomeDevice d) => d.name.isNotEmpty ? d.name : (_entities[d.entityId]?.name ?? d.entityId);

  /// Devices the user picked, hidden ones left out.
  List<HomeDevice> visibleDevices({DeviceKind? kind}) => [
        for (final d in repo.devices())
          if (!d.hidden && (kind == null || d.kind == kind)) d,
      ];

  void _bump() {
    if (!_disposed) tick.value++;
  }

  // ---- actions --------------------------------------------------------------

  /// Switches a device on or off.
  Future<OpResult> setPower(String entityId, bool on) {
    final domain = entityId.split('.').first;
    final service = domain == 'switch' || domain == 'light' || domain == 'fan' || domain == 'media_player' ? domain : 'homeassistant';
    return _op(
      entityId,
      on ? 'Switching on…' : 'Switching off…',
      already: (e) => on ? e.isOn : e.isOff,
      call: (c) => c.callService(service, on ? 'turn_on' : 'turn_off', entityId: entityId),
      done: (e) => on ? e.isOn : e.isOff,
      confirmed: on ? 'On (confirmed)' : 'Off (confirmed)',
    );
  }

  /// Light on with brightness [level] (percent) and [color] (see
  /// [LightColor]: warm / cool / red, "k:2700", "rgb:ff8800"), as far as
  /// the light supports them.
  Future<OpResult> setLight(String entityId, {int? level, String? color}) {
    final e = _entities[entityId];
    final data = <String, Object?>{
      if (level != null) 'brightness_pct': level.clamp(1, 100),
      ...lightColor(e, color),
    };
    bool good(HaEntity x) => x.isOn && (level == null || x.brightnessPct == null || (x.brightnessPct! - level).abs() <= 4);
    return _op(
      entityId,
      level == null ? 'Switching on…' : 'Setting $level %…',
      already: (x) => good(x) && color == null,
      call: (c) => c.callService('light', 'turn_on', entityId: entityId, data: data),
      done: good,
      confirmed: level == null ? 'On (confirmed)' : '$level % (confirmed)',
    );
  }

  /// Colour settings Home Assistant accepts for this light: a white within
  /// the bulb's own range, or a colour (a white on a colour-only bulb is
  /// shown as the colour of that white). Nothing for what the bulb cannot do.
  static Map<String, Object?> lightColor(HaEntity? e, String? color) {
    if (color == null || e == null) return const {};
    final temp = e.canWhite;
    final rgb = e.canColour;
    switch (color) {
      case 'warm':
        return temp ? const {'color_temp_kelvin': 2700} : (rgb ? const {'rgb_color': [255, 180, 107]} : const {});
      case 'cool':
        return temp ? const {'color_temp_kelvin': 5000} : (rgb ? const {'rgb_color': [255, 244, 229]} : const {});
      case 'red':
        return rgb ? const {'rgb_color': [255, 0, 0]} : const {};
    }
    final k = LightColor.kelvin(color);
    if (k != null) {
      if (temp) return {'color_temp_kelvin': k.clamp(e.minKelvin ?? 1000, e.maxKelvin ?? 12000)};
      return rgb ? {'rgb_color': LightColor.kelvinToRgb(k)} : const {};
    }
    final c = LightColor.rgb(color);
    if (c != null && rgb) return {'rgb_color': c};
    return const {};
  }

  /// Colours the user saved for lights (synced to all devices).
  static const customColorsKey = 'home.light_colors';
  static const maxCustomColors = 16;

  List<String> get customColors {
    try {
      final v = jsonDecode(_shared.get(customColorsKey) ?? '[]');
      if (v is List) return [for (final x in v) if (x is String && LightColor.isValid(x)) x];
    } catch (_) {}
    return const [];
  }

  /// Adds [spec] at the front of the saved colours (once).
  void saveCustomColor(String spec) {
    if (!LightColor.isValid(spec)) return;
    final l = [spec, ...customColors.where((c) => c != spec)];
    _shared.set(customColorsKey, jsonEncode(l.take(maxCustomColors).toList()));
    _bump();
  }

  void removeCustomColor(String spec) {
    _shared.set(customColorsKey, jsonEncode(customColors.where((c) => c != spec).toList()));
    _bump();
  }

  /// The remote entity that belongs to an Apple TV media player
  /// (`remote.living_room` for `media_player.living_room`, else the remote
  /// with the same name), or null.
  String? remoteFor(String mediaPlayer) {
    final dot = mediaPlayer.indexOf('.');
    final same = 'remote.${mediaPlayer.substring(dot + 1)}';
    if (_entities.containsKey(same)) return same;
    final name = _entities[mediaPlayer]?.name;
    if (name == null) return null;
    final byName = [for (final e in _entities.values) if (e.domain == 'remote' && e.name == name) e.entityId];
    return byName.length == 1 ? byName.single : null;
  }

  static bool tvAsleep(HaEntity e) => const {'off', 'standby'}.contains(e.state);
  static bool tvAwake(HaEntity e) => !tvAsleep(e) && !e.noState;

  /// Wakes an Apple TV or puts it to sleep. Home Assistant passes
  /// media_player.turn_on / turn_off on to the Apple TV when it is paired for
  /// power control; if the Apple TV does not report its new state, the
  /// remote's wakeup / suspend command is tried as well. Success only when
  /// the Apple TV reported it is on (or asleep).
  Future<OpResult> setTvPower(String entityId, bool on) async {
    final e = _entities[entityId];
    if (_conn != null && e != null && e.unavailable) return _finish(entityId, const OpResult.failed('The Apple TV is not reachable.'));
    final done = on ? tvAwake : tvAsleep;
    final r = await _op(
      entityId,
      on ? 'Waking the Apple TV…' : 'Putting the Apple TV to sleep…',
      already: done,
      call: (c) => c.callService('media_player', on ? 'turn_on' : 'turn_off', entityId: entityId),
      done: done,
      confirmed: on ? 'On (the Apple TV confirmed)' : 'Asleep (the Apple TV confirmed)',
      alreadyText: on ? 'Already on' : 'Already asleep',
    );
    final remote = remoteFor(entityId);
    if (r.outcome != OpOutcome.notConfirmed || remote == null) {
      return r.outcome == OpOutcome.notConfirmed ? _finish(entityId, OpResult.notConfirmed(_tvNotConfirmed(on), state: r.state)) : r;
    }
    final r2 = await _op(
      entityId,
      on ? 'Waking the Apple TV (remote)…' : 'Sending sleep (remote)…',
      call: (c) => c.callService('remote', 'send_command', entityId: remote, data: {'command': on ? 'wakeup' : 'suspend'}),
      done: done,
      confirmed: on ? 'On (the Apple TV confirmed)' : 'Asleep (the Apple TV confirmed)',
      notConfirmed: _tvNotConfirmed(on),
    );
    return r2;
  }

  static String _tvNotConfirmed(bool on) => on
      ? 'Sent; the Apple TV did not report that it is on'
      : 'Sent; the Apple TV did not report that it is asleep';

  /// Play / pause / next / previous on a media player.
  Future<OpResult> media(String entityId, String cmd) {
    final before = _entities[entityId];
    final title = before?.mediaTitle;
    switch (cmd) {
      case 'pause':
        return _op(entityId, 'Pausing…', already: (e) => !e.playing, call: (c) => c.callService('media_player', 'media_pause', entityId: entityId), done: (e) => !e.playing, confirmed: 'Paused (confirmed)');
      case 'play':
        return _op(entityId, 'Playing…', already: (e) => e.playing, call: (c) => c.callService('media_player', 'media_play', entityId: entityId), done: (e) => e.playing, confirmed: 'Playing (confirmed)');
      case 'play_pause':
        final wasPlaying = before?.playing ?? false;
        return _op(entityId, wasPlaying ? 'Pausing…' : 'Playing…', call: (c) => c.callService('media_player', 'media_play_pause', entityId: entityId), done: (e) => e.playing != wasPlaying, confirmed: wasPlaying ? 'Paused (confirmed)' : 'Playing (confirmed)');
      case 'next':
      case 'previous':
        return _op(
          entityId,
          cmd == 'next' ? 'Next…' : 'Previous…',
          call: (c) => c.callService('media_player', cmd == 'next' ? 'media_next_track' : 'media_previous_track', entityId: entityId),
          done: (e) => e.mediaTitle != title,
          confirmed: 'Changed (confirmed)',
          notConfirmed: 'Sent; no new title was reported',
        );
    }
    return Future.value(OpResult.failed('Unknown command $cmd'));
  }

  Future<OpResult> setVolume(String entityId, double level) {
    final v = level.clamp(0.0, 1.0);
    return _op(entityId, 'Volume ${(v * 100).round()} %…',
        call: (c) => c.callService('media_player', 'volume_set', entityId: entityId, data: {'volume_level': double.parse(v.toStringAsFixed(2))}),
        done: (e) => e.volume != null && (e.volume! - v).abs() < 0.03,
        confirmed: 'Volume ${(v * 100).round()} % (confirmed)');
  }

  /// Opens [app] on an Apple TV. Success only when the Apple TV reports
  /// that app as open.
  Future<OpResult> launchApp(String entityId, String app) async {
    final c = _conn;
    if (c == null) return const OpResult.failed('Home Assistant is not connected.');
    final e = _entities[entityId];
    if (e == null) return const OpResult.failed('The Apple TV is not known to Home Assistant.');
    if (e.unavailable) return const OpResult.failed('The Apple TV is not reachable.');
    bool isOpen(HaEntity x) => [x.appName, x.source].any((n) => n != null && n.toLowerCase() == app.toLowerCase());
    if (const {'off', 'standby'}.contains(e.state)) {
      _ops[entityId] = DeviceOp(entityId: entityId, label: 'Waking the Apple TV…', started: DateTime.now());
      _bump();
      try {
        final woke = _waitFor(c, entityId, (x) => !const {'off', 'standby'}.contains(x.state), const Duration(seconds: 8));
        await c.callService('media_player', 'turn_on', entityId: entityId);
        await woke;
      } on HaException catch (x) {
        log.d('home', 'Apple TV wake: $x');
      }
    }
    return _op(
      entityId,
      'Opening $app…',
      already: isOpen,
      call: (c) => c.callService('media_player', 'select_source', entityId: entityId, data: {'source': app}),
      done: isOpen,
      timeout: appTimeout,
      confirmed: '$app is open (the Apple TV confirmed)',
      notConfirmed: 'The Apple TV did not confirm (asleep or not reachable?)',
      alreadyText: '$app is already open',
    );
  }

  // ---- Apple TV remote (1.5.0) --------------------------------------------

  /// Keys of Home Assistant's Apple TV remote (remote.send_command). Nothing
  /// else is ever sent.
  static const remoteKeys = {
    'up', 'down', 'left', 'right', 'select', 'menu', 'home', 'top_menu', 'control_center', //
    'play', 'pause', 'play_pause', 'next', 'previous', 'skip_forward', 'skip_backward', //
    'volume_up', 'volume_down', 'wakeup', 'suspend', 'turn_on', 'turn_off',
  };

  /// Keys that can be held (hold_secs).
  static const holdKeys = {'up', 'down', 'left', 'right', 'select', 'menu', 'home'};

  /// Keys a recorded Bluetooth path may use.
  static const pathKeys = {'up', 'down', 'left', 'right', 'select', 'menu'};

  /// tvOS Settings.
  static const tvSettingsApp = 'com.apple.TVSettings';

  static bool inTvSettings(HaEntity e) => e.appId == tvSettingsApp || (e.appId == null && (e.appName ?? '').toLowerCase() == 'settings');

  /// Presses [keys] on the Apple TV's remote. Key presses have no state to
  /// confirm: the result says "Sent" (or why it failed).
  Future<OpResult> tvKeys(String mediaPlayer, List<String> keys, {int repeats = 1, double? delaySecs, double? holdSecs}) async {
    final c = _conn;
    if (c == null) return const OpResult.failed('Home Assistant is not connected.');
    final remote = remoteFor(mediaPlayer);
    if (remote == null) return const OpResult.failed('Home Assistant has no remote for this Apple TV.');
    final bad = [for (final k in keys) if (!remoteKeys.contains(k)) k];
    if (keys.isEmpty || bad.isNotEmpty) return OpResult.failed('Not a remote key: ${bad.join(', ')}');
    if (holdSecs != null && !keys.every(holdKeys.contains)) return const OpResult.failed('That key cannot be held.');
    try {
      await c.callService('remote', 'send_command', entityId: remote, data: {
        'command': keys.length == 1 ? keys.single : keys,
        if (repeats > 1) 'num_repeats': repeats.clamp(1, 20),
        'delay_secs': ?delaySecs,
        'hold_secs': ?holdSecs,
      });
      return const OpResult(OpOutcome.notConfirmed, 'Sent');
    } on HaException catch (e) {
      return OpResult.failed(e.message);
    } catch (e) {
      return OpResult.failed('$e');
    }
  }

  /// Volume up / down: the player's own volume step when it has one, else
  /// the remote's volume keys (they work when the Apple TV controls the
  /// TV or the speakers, by HDMI-CEC, a HomePod or an AirPlay speaker).
  Future<OpResult> volumeStep(String entityId, bool up) async {
    final e = _entities[entityId];
    final c = _conn;
    if (c == null) return const OpResult.failed('Home Assistant is not connected.');
    if (e != null && e.supports(MediaFeature.volumeStep)) {
      try {
        await c.callService('media_player', up ? 'volume_up' : 'volume_down', entityId: entityId);
        return const OpResult(OpOutcome.notConfirmed, 'Sent');
      } on HaException catch (x) {
        return OpResult.failed(x.message);
      }
    }
    return tvKeys(entityId, [up ? 'volume_up' : 'volume_down']);
  }

  /// The recorded way from the top of Settings to Bluetooth, per Apple TV
  /// (synced; recorded once by the owner because the order of Settings
  /// differs between tvOS versions).
  List<String> tvBluetoothPath(String entityId) {
    try {
      final v = jsonDecode(_shared.get('appletv.bluetooth.$entityId') ?? '[]');
      final keys = v is List ? [for (final k in v) '$k'] : const <String>[];
      return keys.every(pathKeys.contains) && keys.length <= 30 ? keys : const [];
    } catch (_) {
      return const [];
    }
  }

  /// Saves [keys] (an empty list forgets the way).
  void saveTvBluetoothPath(String entityId, List<String> keys) {
    if (!keys.every(pathKeys.contains) || keys.length > 30) return;
    _shared.set('appletv.bluetooth.$entityId', jsonEncode(keys));
    _bump();
  }

  /// Opens Settings at the top of its list: wakes the Apple TV, opens
  /// Settings, backs out of whatever screen Settings was left on (Menu
  /// until the Apple TV reports that Settings closed), opens it again and
  /// moves to the first row.
  Future<OpResult> openTvSettingsTop(String entityId, {String done = 'Settings is open at the top (the Apple TV confirmed)'}) async {
    final c = _conn;
    if (c == null) return const OpResult.failed('Home Assistant is not connected.');
    final e = _entities[entityId];
    if (e == null) return const OpResult.failed('The Apple TV is not known to Home Assistant.');
    if (e.unavailable) return _finish(entityId, const OpResult.failed('The Apple TV is not reachable.'));
    if (remoteFor(entityId) == null) return _finish(entityId, const OpResult.failed('Home Assistant has no remote for this Apple TV.'));
    void step(String label) {
      _ops[entityId] = DeviceOp(entityId: entityId, label: label, started: DateTime.now());
      _bump();
    }

    Future<bool> launch() async {
      final open = inTvSettings(_entities[entityId]!) ? Future.value(true) : _waitFor(c, entityId, inTvSettings, tvStepTimeout * 3);
      try {
        await c.callService('media_player', 'play_media', entityId: entityId, data: {'media_content_type': 'app', 'media_content_id': tvSettingsApp});
      } on HaException {
        // Older Home Assistant: open it by its name in the app list.
        final name = (_entities[entityId]?.sourceList ?? const <String>[]).where((s) => s.toLowerCase() == 'settings').firstOrNull;
        if (name == null) rethrow;
        await c.callService('media_player', 'select_source', entityId: entityId, data: {'source': name});
      }
      return await open || inTvSettings(_entities[entityId]!);
    }

    try {
      if (tvAsleep(e)) {
        step('Waking the Apple TV…');
        final woke = _waitFor(c, entityId, tvAwake, tvStepTimeout * 2);
        await c.callService('media_player', 'turn_on', entityId: entityId);
        await woke;
      }
      step('Opening Settings…');
      if (!await launch()) return _finish(entityId, const OpResult.notConfirmed('The Apple TV did not report that Settings opened.'));
      step('Going to the top of Settings…');
      // Back out to the Settings list; one Menu more closes Settings.
      var left = false;
      for (var i = 0; i < 10 && !left; i++) {
        final gone = _waitFor(c, entityId, (x) => !inTvSettings(x), tvStepTimeout);
        await c.callService('remote', 'send_command', entityId: remoteFor(entityId), data: {'command': 'menu'});
        left = await gone;
      }
      if (!left) return _finish(entityId, const OpResult.notConfirmed('Settings did not close with Menu; the Apple TV may be on another screen.'));
      if (!await launch()) return _finish(entityId, const OpResult.notConfirmed('The Apple TV did not report that Settings opened again.'));
      await Future<void>.delayed(tvSettle);
      await c.callService('remote', 'send_command', entityId: remoteFor(entityId), data: {'command': 'up', 'num_repeats': 8, 'delay_secs': 0.15});
      return _finish(entityId, OpResult.confirmed(done, state: _entities[entityId]));
    } on HaException catch (x) {
      return _finish(entityId, OpResult.failed(x.message));
    } catch (x) {
      return _finish(entityId, OpResult.failed('$x'));
    }
  }

  /// The Bluetooth shortcut: Settings at the top, then the recorded way.
  Future<OpResult> openTvBluetooth(String entityId) async {
    final path = tvBluetoothPath(entityId);
    if (path.isEmpty) return const OpResult.failed('Record the way to Bluetooth first (Remote → Bluetooth shortcut).');
    final top = await openTvSettingsTop(entityId);
    if (!top.ok) return top;
    final c = _conn;
    if (c == null) return _finish(entityId, const OpResult.failed('Home Assistant is not connected.'));
    _ops[entityId] = DeviceOp(entityId: entityId, label: 'Going to Bluetooth…', started: DateTime.now());
    _bump();
    try {
      await Future<void>.delayed(tvSettle);
      await c.callService('remote', 'send_command', entityId: remoteFor(entityId), data: {'command': path, 'delay_secs': 0.6});
    } on HaException catch (x) {
      return _finish(entityId, OpResult.failed(x.message));
    }
    return _finish(entityId, OpResult.confirmed('Settings is open (the Apple TV confirmed); the ${path.length} steps to Bluetooth were sent', state: _entities[entityId]));
  }

  Future<OpResult> _op(
    String entityId,
    String label, {
    bool Function(HaEntity e)? already,
    required Future<void> Function(HaConnection c) call,
    required bool Function(HaEntity e) done,
    Duration? timeout,
    required String confirmed,
    String notConfirmed = 'Not confirmed – check the device',
    String? alreadyText,
  }) async {
    final c = _conn;
    if (c == null) return const OpResult.failed('Home Assistant is not connected.');
    final current = _entities[entityId];
    if (current == null) return const OpResult.failed('Not found in Home Assistant.');
    if (already != null && !current.noState && already(current)) {
      return _finish(entityId, OpResult.confirmed(alreadyText ?? 'Already ${current.state} (confirmed)', state: current));
    }
    _ops[entityId] = DeviceOp(entityId: entityId, label: label, started: DateTime.now());
    _bump();
    OpResult r;
    try {
      final waiter = _waitFor(c, entityId, done, timeout ?? confirmTimeout);
      await call(c);
      if (await waiter) {
        r = OpResult.confirmed(confirmed, state: _entities[entityId]);
      } else {
        // The push may have been missed: read the state once more.
        HaEntity? fresh;
        try {
          fresh = (await c.states()).where((s) => s.entityId == entityId).firstOrNull;
          if (fresh != null) _entities[entityId] = fresh;
        } catch (_) {}
        r = fresh != null && done(fresh) ? OpResult.confirmed(confirmed, state: fresh) : OpResult.notConfirmed(notConfirmed, state: fresh ?? _entities[entityId]);
      }
    } on HaException catch (e) {
      r = OpResult.failed(e.message);
    } catch (e) {
      r = OpResult.failed('$e');
    }
    return _finish(entityId, r);
  }

  OpResult _finish(String entityId, OpResult r) {
    final op = DeviceOp(entityId: entityId, label: r.message, started: DateTime.now(), result: r);
    _ops[entityId] = op;
    _bump();
    Timer(const Duration(seconds: 8), () {
      if (identical(_ops[entityId], op)) {
        _ops.remove(entityId);
        _bump();
      }
    });
    return r;
  }

  Future<bool> _waitFor(HaConnection c, String id, bool Function(HaEntity) ok, Duration timeout) {
    final done = Completer<bool>();
    final sub = c.stateChanges.where((e) => e.entityId == id).listen((e) {
      if (ok(e) && !done.isCompleted) done.complete(true);
    });
    final t = Timer(timeout, () {
      if (!done.isCompleted) done.complete(false);
    });
    unawaited(c.done.then((_) {
      if (!done.isCompleted) done.complete(false);
    }));
    return done.future.whenComplete(() {
      t.cancel();
      unawaited(sub.cancel());
    });
  }

  /// Switches several devices. Switching off leaves essential devices on.
  Future<Map<String, OpResult>> setMany(List<String> entityIds, bool on) async {
    final devices = {for (final d in repo.devices()) d.entityId: d};
    final results = <String, OpResult>{};
    await Future.wait([
      for (final id in entityIds)
        if (!on && (devices[id]?.essential ?? false))
          Future(() => results[id] = const OpResult.skipped('Essential – left on'))
        else
          setPower(id, on).then((r) => results[id] = r),
    ]);
    return results;
  }

  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _debounce?.cancel();
    unawaited(_dbSub?.cancel());
    unawaited(_disconnect());
    status.dispose();
    tick.dispose();
  }
}
