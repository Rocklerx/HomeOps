import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../webapp/web_site.dart';

/// One Home Assistant entity and its current state, as Home Assistant
/// reports it.
@immutable
class HaEntity {
  const HaEntity({required this.entityId, required this.state, this.attributes = const {}, this.lastChanged, this.lastUpdated});

  factory HaEntity.fromJson(Map<String, Object?> j) => HaEntity(
        entityId: '${j['entity_id']}',
        state: '${j['state'] ?? 'unknown'}',
        attributes: j['attributes'] is Map ? (j['attributes']! as Map).cast<String, Object?>() : const {},
        lastChanged: DateTime.tryParse('${j['last_changed'] ?? ''}')?.toLocal(),
        lastUpdated: DateTime.tryParse('${j['last_updated'] ?? ''}')?.toLocal(),
      );

  final String entityId;
  final String state;
  final Map<String, Object?> attributes;
  final DateTime? lastChanged;
  final DateTime? lastUpdated;

  String get domain => entityId.contains('.') ? entityId.substring(0, entityId.indexOf('.')) : entityId;
  String get name {
    final n = attributes['friendly_name'];
    return n is String && n.trim().isNotEmpty ? n.trim() : entityId;
  }

  bool get isOn => state == 'on';
  bool get isOff => state == 'off';
  bool get unavailable => state == 'unavailable';
  bool get unknown => state == 'unknown';

  /// Neither on nor off as far as Home Assistant knows.
  bool get noState => unavailable || unknown;

  String? _text(String k) {
    final v = attributes[k];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  String? get deviceClass => _text('device_class');

  // Lights
  int? get brightnessPct {
    final b = attributes['brightness'];
    return b is num ? (b / 255 * 100).round().clamp(0, 100) : null;
  }

  int? get colorTempKelvin {
    final k = attributes['color_temp_kelvin'];
    return k is num ? k.round() : null;
  }

  List<int>? get rgb {
    final c = attributes['rgb_color'];
    return c is List && c.length == 3 && c.every((x) => x is num) ? [for (final x in c) (x as num).round()] : null;
  }

  List<String> get supportedColorModes {
    final m = attributes['supported_color_modes'];
    return m is List ? [for (final x in m) '$x'] : const [];
  }

  bool get dimmable => supportedColorModes.any((m) => m != 'onoff') || attributes.containsKey('brightness');

  /// Can show whites of different temperatures.
  bool get canWhite => supportedColorModes.contains('color_temp');

  /// Can show colours.
  bool get canColour => supportedColorModes.any((m) => const {'hs', 'rgb', 'xy', 'rgbw', 'rgbww'}.contains(m));

  /// Warmest and coolest white the light reports (kelvin), if it does.
  int? get minKelvin {
    final k = attributes['min_color_temp_kelvin'];
    return k is num && k > 0 ? k.round() : null;
  }

  int? get maxKelvin {
    final k = attributes['max_color_temp_kelvin'];
    return k is num && k > 0 ? k.round() : null;
  }

  // Media players
  String? get mediaTitle => _text('media_title');
  String? get mediaArtist => _text('media_artist') ?? _text('media_album_artist');
  String? get mediaAlbum => _text('media_album_name');
  String? get mediaChannel => _text('media_channel');
  String? get appName => _text('app_name');
  String? get appId => _text('app_id');
  String? get source => _text('source');
  String? get entityPicture => _text('entity_picture');

  /// TV shows (Apple TV): series, season and episode.
  String? get mediaSeries => _text('media_series_title');
  String? get mediaSeason => _numText('media_season');
  String? get mediaEpisode => _numText('media_episode');

  /// Length and position of what is playing, in seconds (when reported).
  double? get mediaDuration => _num('media_duration');
  double? get mediaPosition => _num('media_position');
  DateTime? get mediaPositionAt {
    final v = attributes['media_position_updated_at'];
    return v is String ? DateTime.tryParse(v)?.toLocal() : null;
  }

  /// The position at [now]: while playing it runs on from the last report.
  double? positionAt(DateTime now) {
    final p = mediaPosition;
    if (p == null) return null;
    final at = mediaPositionAt;
    var v = p;
    if (playing && at != null && now.isAfter(at)) v += now.difference(at).inMilliseconds / 1000;
    final d = mediaDuration;
    return d != null && d > 0 ? v.clamp(0, d).toDouble() : v;
  }

  double? _num(String k) {
    final v = attributes[k];
    return v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
  }

  String? _numText(String k) {
    final v = attributes[k];
    if (v is num) return v == v.roundToDouble() ? '${v.round()}' : '$v';
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }
  List<String> get sourceList {
    final s = attributes['source_list'];
    return s is List ? [for (final x in s) if (x is String && x.trim().isNotEmpty) x.trim()] : const [];
  }

  double? get volume {
    final v = attributes['volume_level'];
    return v is num ? v.toDouble().clamp(0, 1) : null;
  }

  int get supportedFeatures {
    final f = attributes['supported_features'];
    return f is int ? f : 0;
  }

  bool supports(int feature) => supportedFeatures & feature != 0;

  bool get playing => state == 'playing';
  bool get paused => state == 'paused';
}

/// media_player feature bits (Home Assistant MediaPlayerEntityFeature).
abstract final class MediaFeature {
  static const pause = 1;
  static const seek = 2;
  static const volumeSet = 4;
  static const volumeMute = 8;
  static const previousTrack = 16;
  static const nextTrack = 32;
  static const turnOn = 128;
  static const turnOff = 256;
  static const playMedia = 512;
  static const volumeStep = 1024;
  static const selectSource = 2048;
  static const stop = 4096;
  static const play = 16384;
}

class HaException implements Exception {
  const HaException(this.message, {this.authFailed = false, this.code});
  final String message;
  final bool authFailed;
  final String? code;
  @override
  String toString() => message;
}

/// Opens connections (a stand-in in tests).
typedef HaConnector = Future<HaConnection> Function(Uri base, String token, {Duration timeout});

/// One authenticated WebSocket connection to Home Assistant
/// (https://developers.home-assistant.io/docs/api/websocket).
///
/// HomeOps only reads states, listens to `state_changed` and calls the
/// services of the entities the user picked. The token is sent once in the
/// "auth" message, never in a URL, and never logged.
class HaConnection {
  HaConnection._(this._ws, this.base);

  /// dart:io's WebSocket in the apps; in HomeOps Web (1.7.0) a browser
  /// WebSocket through the website's core on C1.
  final _Wire _ws;

  /// Address that answered (http://host:8123).
  final Uri base;
  String? haVersion;

  int _nextId = 0;
  final Map<int, Completer<Object?>> _pending = {};
  final StreamController<HaEntity> _states = StreamController.broadcast();
  final StreamController<String> _removed = StreamController.broadcast();
  final Completer<void> _done = Completer();
  StreamSubscription<dynamic>? _sub;

  /// New states pushed by Home Assistant (after [subscribeStates]).
  Stream<HaEntity> get stateChanges => _states.stream;

  /// Entities that were removed.
  Stream<String> get removed => _removed.stream;

  /// Completes when the connection is closed (by either side).
  Future<void> get done => _done.future;
  bool get isOpen => !_done.isCompleted;

  /// ws://host:8123/api/websocket for http://host:8123 (wss for https).
  static Uri websocketUrl(Uri base) {
    final path = base.path.replaceAll(RegExp(r'/+$'), '');
    return Uri(scheme: base.scheme == 'https' ? 'wss' : 'ws', host: base.host, port: base.hasPort ? base.port : null, path: '$path/api/websocket');
  }

  static Future<HaConnection> connect(Uri base, String token, {Duration timeout = const Duration(seconds: 6)}) async {
    final _Wire wire;
    final site = WebSite.current;
    if (site != null) {
      // HomeOps Web: Home Assistant's plain ws:// is reached through the core.
      final ch = site.openSocket(site.viaWs(websocketUrl(base)));
      try {
        await ch.ready.timeout(timeout);
      } on TimeoutException {
        unawaited(ch.sink.close());
        throw const HaException('No answer (timed out).');
      } catch (_) {
        throw const HaException('The website could not open the connection (signed out? Reload the page).');
      }
      wire = _ChannelWire(ch);
    } else {
      WebSocket ws;
      try {
        ws = await WebSocket.connect(websocketUrl(base).toString()).timeout(timeout);
      } on TimeoutException {
        throw const HaException('No answer (timed out).');
      } on SocketException catch (e) {
        throw HaException('Not reachable (${e.osError?.message ?? e.message}).');
      } on WebSocketException catch (e) {
        throw HaException('Not a Home Assistant WebSocket (${e.message}).');
      } on HandshakeException catch (e) {
        throw HaException('Secure connection failed (${e.message}).');
      } on HttpException catch (e) {
        throw HaException('Unexpected answer (${e.message}).');
      }
      ws.pingInterval = const Duration(seconds: 25);
      wire = _IoWire(ws);
    }
    final c = HaConnection._(wire, base);
    try {
      await c._authenticate(token).timeout(timeout);
    } on TimeoutException {
      await c.close();
      throw const HaException('Home Assistant did not finish the login in time.');
    } catch (_) {
      await c.close();
      rethrow;
    }
    return c;
  }

  Future<void> _authenticate(String token) {
    final authed = Completer<void>();
    _sub = _ws.listen(
      (data) {
        Object? msg;
        try {
          msg = jsonDecode(data is String ? data : utf8.decode(data as List<int>));
        } catch (_) {
          return;
        }
        for (final m in msg is List ? msg : [msg]) {
          if (m is Map) _handle(m.cast<String, Object?>(), authed, token);
        }
      },
      onDone: () {
        _closed();
        // Closed before the login (HomeOps Web: the core says why).
        final why = _ws.closeReason;
        if (!authed.isCompleted) authed.completeError(HaException(why == null || why.isEmpty ? 'Home Assistant closed the connection.' : why));
      },
      onError: (Object _) => _closed(),
      cancelOnError: true,
    );
    return authed.future;
  }

  void _handle(Map<String, Object?> m, Completer<void> authed, String token) {
    switch (m['type']) {
      case 'auth_required':
        haVersion = m['ha_version'] as String?;
        _send({'type': 'auth', 'access_token': token});
      case 'auth_ok':
        haVersion ??= m['ha_version'] as String?;
        if (!authed.isCompleted) authed.complete();
      case 'auth_invalid':
        if (!authed.isCompleted) {
          authed.completeError(HaException('Home Assistant refused the token (${m['message'] ?? 'invalid'}). Paste a new long-lived token.', authFailed: true));
        }
      case 'result':
        final id = m['id'];
        final c = id is int ? _pending.remove(id) : null;
        if (c == null || c.isCompleted) return;
        if (m['success'] == true) {
          c.complete(m['result']);
        } else {
          final e = m['error'] is Map ? (m['error']! as Map).cast<String, Object?>() : const <String, Object?>{};
          c.completeError(HaException('${e['message'] ?? 'Home Assistant refused the request'}', code: e['code'] as String?));
        }
      case 'pong':
        final id = m['id'];
        final c = id is int ? _pending.remove(id) : null;
        if (c != null && !c.isCompleted) c.complete(null);
      case 'event':
        final ev = m['event'];
        if (ev is! Map || ev['event_type'] != 'state_changed') return;
        final data = ev['data'];
        if (data is! Map) return;
        final ns = data['new_state'];
        if (ns is Map) {
          if (!_states.isClosed) _states.add(HaEntity.fromJson(ns.cast<String, Object?>()));
        } else if (data['entity_id'] is String && !_removed.isClosed) {
          _removed.add(data['entity_id']! as String);
        }
    }
  }

  void _send(Map<String, Object?> m) {
    if (_done.isCompleted) return;
    try {
      _ws.add(jsonEncode(m));
    } catch (_) {
      _closed();
    }
  }

  void _closed() {
    if (_done.isCompleted) return;
    _done.complete();
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(const HaException('The connection to Home Assistant was lost.'));
    }
    _pending.clear();
  }

  /// Sends a command and waits for its result.
  Future<Object?> command(Map<String, Object?> msg, {Duration timeout = const Duration(seconds: 15)}) {
    if (_done.isCompleted) return Future.error(const HaException('Not connected to Home Assistant.'));
    final id = ++_nextId;
    final c = Completer<Object?>();
    _pending[id] = c;
    _send({...msg, 'id': id});
    return c.future.timeout(timeout, onTimeout: () {
      _pending.remove(id);
      throw const HaException('Home Assistant did not answer in time.');
    });
  }

  Future<List<HaEntity>> states() async {
    final r = await command({'type': 'get_states'}, timeout: const Duration(seconds: 20));
    return [
      if (r is List)
        for (final s in r)
          if (s is Map) HaEntity.fromJson(s.cast<String, Object?>()),
    ];
  }

  Future<void> subscribeStates() => command({'type': 'subscribe_events', 'event_type': 'state_changed'});

  /// The user the token belongs to: (name, isAdmin).
  Future<(String, bool)> currentUser() async {
    final r = await command({'type': 'auth/current_user'});
    if (r is! Map) return ('?', false);
    return ('${r['name'] ?? '?'}', r['is_admin'] == true || r['is_owner'] == true);
  }

  Future<void> callService(String domain, String service, {String? entityId, Map<String, Object?> data = const {}}) => command({
        'type': 'call_service',
        'domain': domain,
        'service': service,
        'service_data': data,
        if (entityId != null) 'target': {'entity_id': entityId},
      });

  Future<void> ping() => command({'type': 'ping'}, timeout: const Duration(seconds: 10));

  Future<void> close() async {
    _closed();
    try {
      await _ws.close();
    } catch (_) {}
    await _sub?.cancel();
    await _states.close();
    await _removed.close();
  }
}

/// The WebSocket under a [HaConnection].
abstract class _Wire {
  StreamSubscription<dynamic> listen(void Function(dynamic data) onData, {void Function()? onDone, Function? onError, bool? cancelOnError});
  void add(String text);
  Future<void> close();

  /// Why the other side closed (HomeOps Web: the core's reason).
  String? get closeReason;
}

class _IoWire implements _Wire {
  _IoWire(this._ws);
  final WebSocket _ws;

  @override
  StreamSubscription<dynamic> listen(void Function(dynamic data) onData, {void Function()? onDone, Function? onError, bool? cancelOnError}) =>
      _ws.listen(onData, onDone: onDone, onError: onError, cancelOnError: cancelOnError);

  @override
  void add(String text) => _ws.add(text);

  @override
  Future<void> close() => _ws.close();

  @override
  String? get closeReason => _ws.closeReason;
}

class _ChannelWire implements _Wire {
  _ChannelWire(this._ch);
  final WebSocketChannel _ch;

  @override
  StreamSubscription<dynamic> listen(void Function(dynamic data) onData, {void Function()? onDone, Function? onError, bool? cancelOnError}) =>
      _ch.stream.listen(onData, onDone: onDone, onError: onError, cancelOnError: cancelOnError);

  @override
  void add(String text) => _ch.sink.add(text);

  @override
  Future<void> close() => _ch.sink.close();

  @override
  String? get closeReason => _ch.closeReason;
}
