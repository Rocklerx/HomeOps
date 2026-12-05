import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A stand-in Home Assistant for tests and the emulator check: the
/// WebSocket API subset HomeOps uses (auth, get_states, subscribe_events
/// state_changed, call_service, auth/current_user, ping). Devices change
/// their state a moment after a service call, like real ones; [deaf]
/// devices never answer. Listens on 127.0.0.1 only.
class FakeHomeAssistant {
  FakeHomeAssistant({this.token = 'test-token', this.delay = const Duration(milliseconds: 60)});

  String token;
  Duration delay;
  final Map<String, Map<String, Object?>> states = {};
  final List<Map<String, Object?>> calls = [];

  /// When each of [calls] arrived (1.7.0: the emulator check measures the
  /// pauses of the Apple TV's Bluetooth way).
  final List<DateTime> callTimes = [];

  /// Entities that ignore service calls (switched off at the wall, ...).
  final Set<String> deaf = {};

  /// Every key sent to an Apple TV remote, repeats spelled out.
  final List<String> remoteKeys = [];

  /// How deep tvOS Settings is (0 = its main list); it stays when Settings
  /// is left with the TV button and opens there again, like tvOS.
  int tvSettingsDepth = 0;

  /// What the Apple TV shows (1.5.1): an app's id or name (Settings is
  /// `com.apple.TVSettings`), or null for the Home screen. Not reported to
  /// HomeOps, like on a real Apple TV.
  String? tvFront;

  /// Back on the Home screen starts the screen saver (tvOS); opening an app
  /// ends it.
  bool tvScreensaver = false;

  /// Apps that open without being reported (1.5.1): a real Apple TV names
  /// only the app that last PLAYED something (Home Assistant's app_name /
  /// app_id), so an app that only opened, and Settings, stay unreported and
  /// the old name stays. Names or ids (`Settings`, `com.apple.TVSettings`).
  final Set<String> silentApps = {};

  bool _silent(String app) => silentApps.contains(app) || (app == 'com.apple.TVSettings' && silentApps.contains('Settings'));

  void _tvKey(String player, String k) {
    final attrs = (states[player]!['attributes'] as Map?)?.cast<String, Object?>() ?? const {};
    final inSettings = tvFront == 'com.apple.TVSettings';
    final reported = attrs['app_id'] == 'com.apple.TVSettings';
    switch (k) {
      case 'suspend' || 'turn_off':
        put(player, 'off');
      case 'wakeup' || 'turn_on':
        put(player, 'idle');
      case 'select' when inSettings:
        tvSettingsDepth++;
      case 'menu' when inSettings:
        if (tvSettingsDepth > 0) {
          tvSettingsDepth--;
        } else {
          tvFront = null;
          if (reported) put(player, 'idle', {'app_id': null, 'app_name': null});
        }
      case 'menu' when tvFront == null:
        tvScreensaver = true;
      case 'menu':
        // Back in another app: its own pages, then the Home screen.
        tvFront = null;
      case 'home':
        tvFront = null;
        // A real Apple TV keeps naming the app that last played.
        if (silentApps.isEmpty) put(player, 'idle', {'app_id': null, 'app_name': null});
      case 'volume_up' || 'volume_down':
        final v = attrs['volume_level'];
        if (v is num) put(player, states[player]!['state']! as String, {'volume_level': (v + (k == 'volume_up' ? 0.05 : -0.05)).clamp(0.0, 1.0)});
    }
  }
  bool admin = false;
  HttpServer? _server;
  final List<(WebSocket, int)> _subscribers = [];
  final List<WebSocket> _sockets = [];

  int get port => _server!.port;
  Uri get base => Uri.parse('http://127.0.0.1:$port');

  Future<void> start({int port = 0}) async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _server!.listen((req) async {
      if (req.uri.path == '/api/websocket' && WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        _serve(ws);
      } else {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    });
  }

  Future<void> stop() async {
    for (final s in List.of(_sockets)) {
      await s.close();
    }
    await _server?.close(force: true);
  }

  /// Drops every connection (Home Assistant restarting).
  Future<void> dropConnections() async {
    for (final s in List.of(_sockets)) {
      await s.close();
    }
  }

  void put(String entityId, String state, [Map<String, Object?> attributes = const {}]) {
    final old = states[entityId];
    final now = DateTime.now().toUtc().toIso8601String();
    final ns = {
      'entity_id': entityId,
      'state': state,
      'attributes': {...?(old?['attributes'] as Map?)?.cast<String, Object?>(), ...attributes},
      'last_changed': old != null && old['state'] == state ? old['last_changed'] : now,
      'last_updated': now,
    };
    states[entityId] = ns;
    for (final (ws, id) in List.of(_subscribers)) {
      _send(ws, {
        'id': id,
        'type': 'event',
        'event': {
          'event_type': 'state_changed',
          'data': {'entity_id': entityId, 'old_state': old, 'new_state': ns},
        },
      });
    }
  }

  void _send(WebSocket ws, Map<String, Object?> m) {
    try {
      ws.add(jsonEncode(m));
    } catch (_) {}
  }

  void _serve(WebSocket ws) {
    _sockets.add(ws);
    var authed = false;
    _send(ws, {'type': 'auth_required', 'ha_version': '2026.11.2'});
    ws.listen((data) {
      final m = (jsonDecode(data as String) as Map).cast<String, Object?>();
      if (!authed) {
        if (m['type'] == 'auth' && m['access_token'] == token) {
          authed = true;
          _send(ws, {'type': 'auth_ok', 'ha_version': '2026.11.2'});
        } else {
          _send(ws, {'type': 'auth_invalid', 'message': 'Invalid access token or password'});
          unawaited(ws.close());
        }
        return;
      }
      final id = m['id'];
      void result(Object? r) => _send(ws, {'id': id, 'type': 'result', 'success': true, 'result': r});
      switch (m['type']) {
        case 'get_states':
          result(states.values.toList());
        case 'subscribe_events':
          _subscribers.add((ws, id! as int));
          result(null);
        case 'auth/current_user':
          result({'id': 'u1', 'name': 'homeops', 'is_owner': admin, 'is_admin': admin});
        case 'ping':
          _send(ws, {'id': id, 'type': 'pong'});
        case 'call_service':
          calls.add(m);
          callTimes.add(DateTime.now());
          final target = (m['target'] as Map?)?['entity_id'];
          if (target is String && !states.containsKey(target)) {
            _send(ws, {'id': id, 'type': 'result', 'success': false, 'error': {'code': 'not_found', 'message': 'Entity $target not found'}});
            return;
          }
          result({'context': {'id': 'ctx'}});
          if (target is String && !deaf.contains(target)) Timer(delay, () => _apply(m['domain']! as String, m['service']! as String, target, (m['service_data'] as Map?)?.cast<String, Object?>() ?? const {}));
        default:
          _send(ws, {'id': id, 'type': 'result', 'success': false, 'error': {'code': 'unknown_command', 'message': 'Unknown command.'}});
      }
    }, onDone: () {
      _sockets.remove(ws);
      _subscribers.removeWhere((s) => s.$1 == ws);
    });
  }

  void _apply(String domain, String service, String entity, Map<String, Object?> data) {
    final cur = states[entity];
    if (cur == null) return;
    switch (service) {
      case 'turn_on':
        if (domain == 'media_player') {
          put(entity, 'idle');
        } else {
          final b = data['brightness_pct'];
          put(entity, 'on', {if (b is num) 'brightness': (b / 100 * 255).round(), if (data['color_temp_kelvin'] != null) 'color_temp_kelvin': data['color_temp_kelvin'], if (data['rgb_color'] != null) 'rgb_color': data['rgb_color']});
        }
      case 'turn_off':
        put(entity, domain == 'media_player' ? 'off' : 'off');
      case 'send_command':
        // An Apple TV remote: wakeup / suspend act on its media player;
        // the keys move around tvOS Settings ([tvSettingsDepth]).
        if (domain == 'remote') {
          final player = 'media_player.${entity.substring(entity.indexOf('.') + 1)}';
          final cmd = data['command'];
          final once = [for (final c in (cmd is List ? cmd : [cmd])) '$c'];
          final n = data['num_repeats'] is int ? data['num_repeats']! as int : 1;
          final cmds = [for (var i = 0; i < n; i++) ...once];
          remoteKeys.addAll(cmds);
          if (states.containsKey(player)) {
            for (final k in cmds) {
              _tvKey(player, k);
            }
          }
        }
      case 'select_source':
        final source = '${data['source']}';
        tvFront = source;
        tvScreensaver = false;
        if (!_silent(source)) put(entity, 'playing', {'app_name': source, 'source': source});
      case 'play_media':
        if (data['media_content_type'] == 'app') {
          final app = '${data['media_content_id']}';
          tvFront = app;
          tvScreensaver = false;
          if (!_silent(app)) put(entity, 'idle', {'app_id': app, 'app_name': app == 'com.apple.TVSettings' ? 'Settings' : app});
        } else if (data['media_content_type'] == 'music') {
          // 1.6.0: a speaker plays a song link (like an Apple TV over AirPlay).
          put(entity, 'playing', {
            'media_content_id': data['media_content_id'],
            'media_content_type': 'music',
            'media_title': 'Stream',
            'media_position': 0,
            'media_position_updated_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
      case 'media_stop':
        put(entity, 'idle', {'media_content_id': null, 'media_title': null});
      case 'media_seek':
        put(entity, cur['state']! as String, {'media_position': data['seek_position'], 'media_position_updated_at': DateTime.now().toUtc().toIso8601String()});
      case 'volume_up' || 'volume_down':
        final v = (cur['attributes'] as Map?)?['volume_level'];
        if (v is num) put(entity, cur['state']! as String, {'volume_level': (v + (service == 'volume_up' ? 0.05 : -0.05)).clamp(0.0, 1.0)});
      case 'media_pause':
        put(entity, 'paused');
      case 'media_play':
        put(entity, 'playing');
      case 'media_play_pause':
        put(entity, cur['state'] == 'playing' ? 'paused' : 'playing');
      case 'media_next_track':
        put(entity, 'playing', {'media_title': 'Next song'});
      case 'volume_set':
        put(entity, cur['state']! as String, {'volume_level': data['volume_level']});
    }
  }

  /// The living room of the owner's plan: 4 sockets, a bulb, 2 Echos with
  /// their network checks, an Apple TV.
  void addHome() {
    for (var i = 1; i <= 4; i++) {
      put('switch.socket_$i', i == 1 ? 'on' : 'off', {'friendly_name': 'Socket $i'});
    }
    put('light.bulb', 'on', {
      'friendly_name': 'Bulb',
      'brightness': 204,
      'supported_color_modes': ['color_temp', 'hs'],
      'color_temp_kelvin': 2700,
      'min_color_temp_kelvin': 2000,
      'max_color_temp_kelvin': 6500,
    });
    put('media_player.echo_1', 'playing', {
      'friendly_name': 'Echo 1',
      'media_title': 'Song',
      'media_artist': 'Artist',
      'supported_features': 1 | 16 | 32 | 4 | 16384,
      'volume_level': 0.4,
    });
    put('media_player.echo_2', 'idle', {'friendly_name': 'Echo 2', 'supported_features': 1 | 16384});
    put('binary_sensor.echo_1_ping', 'on', {'friendly_name': 'Echo 1 ping', 'device_class': 'connectivity'});
    put('binary_sensor.echo_2_ping', 'off', {'friendly_name': 'Echo 2 ping', 'device_class': 'connectivity'});
    put('media_player.apple_tv', 'standby', {
      'friendly_name': 'Living room Apple TV',
      'app_id': null,
      'source_list': ['Neptune', 'YouTube', 'Netflix', 'Photos'],
      'supported_features': 2048 | 128 | 256,
    });
    put('remote.apple_tv', 'on', {'friendly_name': 'Living room Apple TV'});
    put('sun.sun', 'above_horizon', {'friendly_name': 'Sun'});
  }
}
