import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../../core/app_log.dart';
import '../../data/medication_repository.dart';
import '../../data/users.dart';
import '../../models/connection.dart';
import '../alerts.dart';
import '../app_services.dart';
import '../home/home_models.dart';
import '../home/home_service.dart';
import '../home/scene_runner.dart';
import '../music/subsonic.dart';

/// 1.6.0 HomeOps Web (owner: "I need a website which serves the same as
/// this app, like whatsapp web for whatsapp").
///
/// Like WhatsApp Web, the app stays the hub: a HomeOps on a Windows PC that
/// stays on serves a web page with the start page, Home, Music and the
/// medicine log, and does the work itself (Home Assistant, the music server,
/// the servers' status).
///
/// Who can reach it (private by default):
/// - It is off until the admin switches it on, and it listens on 127.0.0.1
///   only: no other machine can connect to it directly.
/// - The owner shares it with his tailnet with Tailscale Serve
///   (`tailscale serve --bg <port>` on that PC): Tailscale gives it an https
///   address that only his tailnet can open, checks who is calling (his
///   devices' keys and his Tailscale sign-in) and passes the person's login
///   in the `Tailscale-User-Login` header. Tailscale removes that header
///   when a caller sends it, and does not add it for Funnel (public) or
///   tagged devices, so those are refused.
/// - Only the Tailscale logins the admin lists may use it, each as a
///   HomeOps user with that user's permissions (the admin all of them).
/// - Changes need a same-origin request with the `X-HomeOps-Request`
///   header (no other web page can make the browser send them).
class WebAccessService {
  WebAccessService(this._s, {Future<String> Function(String asset)? loadAsset, http.Client? httpClient, int? bindPort})
      : _load = loadAsset ?? rootBundle.loadString,
        _http = httpClient,
        _bindPort = bindPort;

  final AppServices _s;
  final Future<String> Function(String asset) _load;
  final http.Client? _http;

  /// Tests: 0 = any free port.
  final int? _bindPort;

  /// On / off and the port: this device only.
  static const enabledKey = 'web.enabled';
  static const portKey = 'web.port';

  /// Which Tailscale login is which HomeOps user (synced): JSON
  /// {"login": "userId"}.
  static const loginsKey = 'web.logins';
  static const defaultPort = 47800;

  /// Header Tailscale Serve sets to the caller's login.
  static const identityHeader = 'tailscale-user-login';

  /// Header the page sends with every change (see the class comment).
  static const requestHeader = 'x-homeops-request';

  final status = ValueNotifier(const WebStatus());
  HttpServer? _server;
  final _assets = <String, String>{};
  http.Client? _ownHttp;

  bool get enabled => _s.settingsRepo.all()[enabledKey] == '1';

  int get port {
    final p = int.tryParse(_s.settingsRepo.all()[portKey] ?? '');
    return p != null && p >= 1024 && p <= 65535 ? p : defaultPort;
  }

  /// The address it listens on (null: off).
  InternetAddress? get address => _server?.address;
  int? get boundPort => _server?.port;

  /// Login (lower case) -> user id.
  Map<String, String> get logins {
    try {
      final j = jsonDecode(_s.shared.get(loginsKey) ?? '{}');
      if (j is Map) return {for (final e in j.entries) if (e.key is String && e.value is String) (e.key as String).trim().toLowerCase(): e.value as String};
    } catch (_) {}
    return const {};
  }

  /// Lets [login] use HomeOps Web as [userId] (null: no longer). Admin only.
  String? setLogin(String login, String? userId) {
    if (!_s.users.current.admin) return 'Only the admin can do this.';
    final l = login.trim().toLowerCase();
    if (l.isEmpty || l.contains(' ') || l.length > 200) return 'Type the Tailscale login (for example name@example.com).';
    final m = {...logins};
    if (userId == null) {
      m.remove(l);
    } else {
      if (!_s.users.read().users.any((u) => u.id == userId)) return 'That user does not exist.';
      m[l] = userId;
    }
    _s.shared.set(loginsKey, jsonEncode(m));
    return null;
  }

  /// Starts it when it was switched on (at the start of HomeOps).
  Future<void> start() async {
    if (enabled && _server == null) await _bind();
  }

  /// Switches it on or off (admin only). Null when it worked.
  Future<String?> setEnabled(bool on, {int? newPort}) async {
    if (!_s.users.current.admin) return 'Only the admin can do this.';
    if (newPort != null) {
      if (newPort < 1024 || newPort > 65535) return 'Choose a port from 1024 to 65535.';
      _s.settingsRepo.set(portKey, '$newPort');
    }
    await stop();
    if (!on) {
      _s.settingsRepo.set(enabledKey, '0');
      return null;
    }
    final err = await _bind();
    _s.settingsRepo.set(enabledKey, err == null ? '1' : '0');
    return err;
  }

  Future<String?> _bind() async {
    try {
      // Loopback only: Tailscale Serve on this PC is the way in.
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, _bindPort ?? port);
      s.idleTimeout = const Duration(seconds: 30);
      s.autoCompress = true;
      _server = s;
      s.listen((r) => unawaited(_handle(r)), onError: (Object e) => log.w('web', 'Web server: $e'));
      status.value = WebStatus(on: true, port: s.port);
      log.i('web', 'HomeOps Web listens on 127.0.0.1:${s.port}');
      return null;
    } on SocketException catch (e) {
      final msg = 'Port $port cannot be used (${e.osError?.message ?? e.message}). Choose another port.';
      status.value = WebStatus(error: msg);
      return msg;
    }
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    if (s != null) await s.close(force: true);
    status.value = const WebStatus();
  }

  void dispose() {
    unawaited(stop());
    _ownHttp?.close();
    status.dispose();
  }

  // ---- requests -------------------------------------------------------------

  Future<void> _handle(HttpRequest r) async {
    try {
      _secure(r.response);
      // Only the names this page is opened with (no "DNS rebinding" from
      // another web site in the owner's browser).
      final host = (r.headers.host ?? '').toLowerCase();
      if (!(host == '127.0.0.1' || host == 'localhost' || host.endsWith('.ts.net'))) {
        return await _send(r, 421, {'error': 'This address is not HomeOps Web.'});
      }
      final login = (r.headers.value(identityHeader) ?? '').trim().toLowerCase();
      if (login.isEmpty) {
        r.response.headers.set('www-authenticate', 'Tailscale-Serve realm="HomeOps Web"');
        return await _send(r, 401, {'error': 'HomeOps Web opens only through Tailscale Serve from a device in your tailnet.'}, html: _deniedPage('Open HomeOps Web through its Tailscale address (https://…ts.net) on one of your devices.'));
      }
      final userId = logins[login];
      final user = userId == null ? null : _s.users.read().users.where((u) => u.id == userId).firstOrNull;
      if (user == null) {
        _deny(login);
        return await _send(r, 403, {'error': 'The Tailscale login $login may not use HomeOps Web. The admin adds it in HomeOps → Settings → Accounts → HomeOps Web.'},
            html: _deniedPage('The Tailscale login $login may not use HomeOps Web yet. The admin adds it in HomeOps → Settings → Accounts → HomeOps Web.'));
      }
      if (r.method != 'GET' && r.method != 'HEAD') {
        if (!_sameOrigin(r)) return await _send(r, 403, {'error': 'Refused: the request did not come from the HomeOps Web page.'});
      }
      await _route(r, user);
    } catch (e) {
      log.w('web', 'Request failed: ${r.uri.path}', e);
      try {
        await _send(r, 500, {'error': 'Something went wrong.'});
      } catch (_) {}
    }
  }

  DateTime? _lastDenied;

  void _deny(String login) {
    final now = DateTime.now();
    if (_lastDenied != null && now.difference(_lastDenied!) < const Duration(minutes: 1)) return;
    _lastDenied = now;
    log.w('web', 'HomeOps Web: a login that is not allowed was refused');
  }

  /// The page itself made this change: our header (another site cannot send
  /// it without the browser asking first, and HomeOps Web never allows
  /// that: it sends no CORS headers), the browser's Fetch-Site says the same
  /// site, and an Origin, when sent, is a tailnet or local address.
  bool _sameOrigin(HttpRequest r) {
    if (r.headers.value(requestHeader) != '1') return false;
    final site = r.headers.value('sec-fetch-site');
    if (site != null && site != 'same-origin') return false;
    final origin = r.headers.value('origin');
    if (origin != null) {
      final o = Uri.tryParse(origin);
      final h = o?.host.toLowerCase() ?? '';
      if (o == null || !(h.endsWith('.ts.net') || h == '127.0.0.1' || h == 'localhost')) return false;
    }
    return true;
  }

  static void _secure(HttpResponse res) {
    final h = res.headers;
    h.set('cache-control', 'no-store');
    h.set('x-content-type-options', 'nosniff');
    h.set('x-frame-options', 'DENY');
    h.set('referrer-policy', 'no-referrer');
    h.set('cross-origin-opener-policy', 'same-origin');
    h.set('cross-origin-resource-policy', 'same-origin');
    h.set('permissions-policy', 'camera=(), microphone=(), geolocation=()');
    h.set('content-security-policy', "default-src 'self'; img-src 'self' data:; media-src 'self'; style-src 'self'; script-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'");
  }

  /// Plain text only (the strict policy allows no inline styles, and the
  /// style sheet is only for signed-in callers).
  static String _deniedPage(String text) => '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
      '<meta name="color-scheme" content="dark light"><title>HomeOps Web</title></head>'
      '<body><main><h1>HomeOps Web</h1><p>${const HtmlEscape().convert(text)}</p></main></body></html>';

  Future<void> _send(HttpRequest r, int code, Object? json, {String? html}) async {
    final res = r.response..statusCode = code;
    final wantsHtml = html != null && !r.uri.path.startsWith('/api/') && (r.headers.value('accept') ?? '').contains('text/html');
    if (wantsHtml) {
      res.headers.contentType = ContentType.html;
      res.write(html);
    } else {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(json));
    }
    await res.close();
  }

  Future<Map<String, Object?>> _body(HttpRequest r) async {
    if (r.contentLength > 64 * 1024) throw const FormatException('too large');
    final text = await utf8.decoder.bind(r).join();
    if (text.length > 64 * 1024) throw const FormatException('too large');
    final j = text.isEmpty ? const <String, Object?>{} : jsonDecode(text);
    if (j is! Map) throw const FormatException('not an object');
    return j.cast<String, Object?>();
  }

  Future<void> _route(HttpRequest r, AppUser me) async {
    final path = r.uri.path;
    final get = r.method == 'GET' || r.method == 'HEAD';
    if (get && (path == '/' || path == '/index.html')) return _asset(r, 'assets/web/index.html', ContentType.html);
    if (get && path == '/app.js') return _asset(r, 'assets/web/app.js', ContentType('text', 'javascript', charset: 'utf-8'));
    if (get && path == '/app.css') return _asset(r, 'assets/web/app.css', ContentType('text', 'css', charset: 'utf-8'));
    if (!path.startsWith('/api/')) return _send(r, 404, {'error': 'Not found.'});
    final api = path.substring(5);
    Future<void> forbidden() => _send(r, 403, {'error': 'Your HomeOps user may not do this.'});
    if (get && api == 'me') return _send(r, 200, _me(me));
    if (get && api == 'overview') return _send(r, 200, _overview(me));
    if (get && api == 'home') {
      if (!_homeAllowed(me)) return forbidden();
      return _send(r, 200, _home(me));
    }
    if (!get && api.startsWith('home/')) return _homeAction(r, me, api.substring(5));
    if (!get && api == 'scenes/run') {
      if (!me.can(Perm.scenes) && !me.can(Perm.scenesOverview)) return forbidden();
      return _runScene(r);
    }
    if (api == 'medicines' || api == 'medicines/log') {
      if (!me.can(Perm.medicines)) return forbidden();
      return get ? _send(r, 200, _medicines()) : _logDose(r);
    }
    if (api.startsWith('music/')) {
      if (!me.can(Perm.music)) return forbidden();
      return _music(r, api.substring(6));
    }
    return _send(r, 404, {'error': 'Not found.'});
  }

  Future<void> _asset(HttpRequest r, String name, ContentType type) async {
    final text = _assets[name] ??= await _load(name);
    r.response
      ..statusCode = 200
      ..headers.contentType = type;
    if (r.method != 'HEAD') r.response.write(text);
    await r.response.close();
  }

  // ---- content ----------------------------------------------------------------

  Map<String, Object?> _me(AppUser me) => {
        'name': me.name,
        'admin': me.admin,
        'initials': me.initials,
        'perms': [for (final p in Perm.values) if (me.can(p)) p.name],
        if (me.avatar != null) 'avatar': 'data:image/png;base64,${base64Encode(me.avatar!)}',
        'music': me.can(Perm.music) && _s.music.status.value.signedIn,
      };

  Map<String, Object?> _overview(AppUser me) {
    final servers = _s.servers.all();
    return {
      'now': DateTime.now().toIso8601String(),
      if (me.can(Perm.messages)) 'greeting': _s.companion.greeting.value?.title,
      if (me.can(Perm.serverStatus))
        'servers': [
          for (final sv in servers)
            {
              'id': sv.id,
              'name': sv.name,
              'status': _s.connections.info(sv.id).status.name,
              'online': _s.connections.info(sv.id).status == ConnectionStatus.connected,
              ...?_meters(sv.id),
            },
        ],
      if (me.can(Perm.attention))
        'alerts': [
          for (final a in computeAlerts(
            servers: servers,
            connection: _s.connections.info,
            monitor: _s.monitor.current,
            docker: _s.docker.current,
            systemd: _s.systemd.current,
            settings: _s.settings.value,
          ))
            {'title': a.title, 'detail': a.detail, 'critical': a.severity == AlertSeverity.critical},
        ],
      if (me.can(Perm.scenesOverview) || me.can(Perm.scenes)) 'scenes': _scenes(),
    };
  }

  Map<String, Object?>? _meters(String serverId) {
    final m = _s.monitor.current(serverId).metrics;
    if (m == null) return null;
    return {
      if (m.cpuPercent != null) 'cpu': m.cpuPercent!.round(),
      if (m.memPercent != null) 'mem': m.memPercent!.round(),
    };
  }

  bool _homeAllowed(AppUser me) => const [Perm.scenes, Perm.devices, Perm.groups, Perm.echo, Perm.appleTv].any(me.can);

  /// Kinds of devices [me] may see and use.
  bool _deviceAllowed(AppUser me, HomeDevice d) => switch (d.kind) {
        DeviceKind.echo => me.can(Perm.echo),
        DeviceKind.appletv => me.can(Perm.appleTv),
        _ => me.can(Perm.devices),
      };

  List<Map<String, Object?>> _scenes() => [
        for (final sc in _s.homeRepo.scenes())
          if (sc.enabled) {'id': sc.id, 'name': sc.name, 'asks': sc.confirm},
      ];

  Map<String, Object?> _home(AppUser me) {
    final home = _s.home;
    return {
      'connected': home.status.value.connected,
      'status': home.status.value.label,
      if (me.can(Perm.scenes)) 'scenes': _scenes(),
      'devices': [
        for (final d in home.visibleDevices())
          if (_deviceAllowed(me, d)) _device(d),
      ],
      if (me.can(Perm.groups)) 'groups': [for (final g in _s.homeRepo.groups()) {'id': g.id, 'name': g.name, 'on': g.entities.any((id) => home.entity(id)?.isOn ?? false)}],
    };
  }

  Map<String, Object?> _device(HomeDevice d) {
    final e = _s.home.entity(d.entityId);
    final media = d.kind == DeviceKind.echo || d.kind == DeviceKind.appletv;
    return {
      'id': d.entityId,
      'name': _s.home.nameOf(d),
      'kind': d.kind.name,
      'available': e != null && !e.unavailable,
      'state': e?.state,
      if (!media) 'on': e?.isOn ?? false,
      if (d.kind.switchable) 'switchable': true,
      if (e?.brightnessPct != null) 'level': e!.brightnessPct,
      if (media && e != null)
        'media': {
          'playing': e.playing,
          'title': e.mediaTitle,
          'artist': e.attributes['media_artist'],
          'volume': e.volume,
        },
    };
  }

  HomeDevice? _picked(String id) => _s.home.visibleDevices().where((d) => d.entityId == id).firstOrNull;

  Future<void> _homeAction(HttpRequest r, AppUser me, String what) async {
    final b = await _body(r);
    Future<void> result(OpResult x) => _send(r, x.outcome == OpOutcome.failed ? 502 : 200, {'ok': x.accepted, 'outcome': x.outcome.name, 'message': x.message});
    if (what == 'group') {
      if (!me.can(Perm.groups)) return _send(r, 403, {'error': 'Your HomeOps user may not do this.'});
      final g = _s.homeRepo.groups().where((x) => x.id == b['id']).firstOrNull;
      if (g == null) return _send(r, 404, {'error': 'No such group.'});
      final on = b['on'] == true;
      final results = await Future.wait([for (final id in g.entities) if (_picked(id) != null) _s.home.setPower(id, on)]);
      final failed = results.where((x) => x.outcome == OpOutcome.failed).length;
      return _send(r, 200, {'ok': failed == 0, 'message': failed == 0 ? '${g.name} ${on ? 'on' : 'off'}' : '$failed of ${results.length} did not switch'});
    }
    // Only the devices picked for the Home page, of kinds this user may use.
    final id = b['id'];
    final d = id is String ? _picked(id) : null;
    if (d == null) return _send(r, 404, {'error': 'No such device on the Home page.'});
    if (!_deviceAllowed(me, d)) return _send(r, 403, {'error': 'Your HomeOps user may not do this.'});
    switch (what) {
      case 'power':
        if (d.essential && b['on'] != true) return _send(r, 409, {'error': '${_s.home.nameOf(d)} is essential and is not switched off from HomeOps Web.'});
        return result(await _s.home.setPower(d.entityId, b['on'] == true));
      case 'light':
        final level = b['level'];
        return result(await _s.home.setLight(d.entityId, level: level is num ? level.round().clamp(1, 100) : null));
      case 'media':
        final cmd = b['cmd'];
        if (cmd is! String || !const {'play', 'pause', 'next', 'previous', 'play_pause'}.contains(cmd)) return _send(r, 400, {'error': 'Unknown command.'});
        return result(await _s.home.media(d.entityId, cmd));
      case 'volume':
        final v = b['level'];
        if (v is! num) return _send(r, 400, {'error': 'Volume 0 to 1.'});
        return result(await _s.home.setVolume(d.entityId, v.toDouble()));
    }
    return _send(r, 404, {'error': 'Not found.'});
  }

  Future<void> _runScene(HttpRequest r) async {
    final b = await _body(r);
    final scene = _s.homeRepo.scene('${b['id']}');
    if (scene == null) return _send(r, 404, {'error': 'No such scene.'});
    if (!scene.enabled) return _send(r, 404, {'error': 'No such scene.'});
    final plan = _s.scenes.plan(scene);
    if (plan.needsConfirmation) {
      return _send(r, 409, {'error': plan.asks.isEmpty ? '${scene.name} asks before it runs: run it in the app.' : '${scene.name} asks before switching off ${plan.asks.join(', ')}: run it in the app.'});
    }
    final run = SceneRun(plan);
    await _s.scenes.run(run, _WebSceneHost()).timeout(const Duration(seconds: 45), onTimeout: () {});
    return _send(r, 200, {
      'ok': true,
      'summary': run.summary,
      'items': [for (final i in run.items) {'label': i.label, 'state': i.state.name, 'message': i.message}],
    });
  }

  Map<String, Object?> _medicines() {
    final now = DateTime.now();
    final day = MedicationRepository.doseDay(now);
    final taken = _s.medications.day(day);
    return {
      'day': day,
      'slots': [
        for (final slot in DoseSlot.values)
          {
            'slot': slot.name,
            'label': slot.label,
            'doses': [
              for (final m in _s.medications.all(includeInactive: false))
                if (m.slots.contains(slot)) {'id': m.id, 'name': m.title, 'taken': taken.containsKey(DoseEntry.entryId(m.id, day, slot))},
            ],
          },
      ],
    };
  }

  Future<void> _logDose(HttpRequest r) async {
    final b = await _body(r);
    final id = b['id'];
    final slot = DoseSlot.tryParse('${b['slot']}');
    if (id is! String || slot == null || _s.medications.get(id) == null) return _send(r, 404, {'error': 'No such medicine.'});
    final day = MedicationRepository.doseDay(DateTime.now());
    if (b['taken'] == false) {
      _s.medications.unlogDose(id, slot, day);
    } else {
      _s.medications.logDose(id, slot);
    }
    return _send(r, 200, _medicines());
  }

  // ---- music --------------------------------------------------------------------

  Future<void> _music(HttpRequest r, String api) async {
    final c = _s.music.client;
    if (c == null) return _send(r, 409, {'error': 'The music server is not set up in HomeOps.'});
    final q = r.uri.queryParameters;
    Map<String, Object?> song(MusicSong s) => s.toJson();
    Map<String, Object?> album(MusicAlbum a) => {
          'id': a.id,
          'name': a.name,
          'artist': a.artist,
          'artistId': a.artistId,
          'coverArt': a.coverArt,
          'songCount': a.songCount,
          'year': a.year,
          'songs': [for (final s in a.songs) song(s)],
        };
    // What to answer is worked out first (the music server's errors become
    // a 502), then sent.
    final (int, Object?)? answer;
    try {
      answer = await _musicAnswer(r, api, c, q, song, album);
    } on SubsonicException catch (e) {
      return _send(r, 502, {'error': e.message});
    }
    if (answer != null) await _send(r, answer.$1, answer.$2);
  }

  /// The answer to a music request (null: already sent, a song or picture).
  Future<(int, Object?)?> _musicAnswer(
    HttpRequest r,
    String api,
    SubsonicClient c,
    Map<String, String> q,
    Map<String, Object?> Function(MusicSong) song,
    Map<String, Object?> Function(MusicAlbum) album,
  ) async {
    if (r.method == 'POST' && api == 'scrobble') {
      final b = await _body(r);
      final id = b['id'];
      if (id is! String) return (400, {'error': 'Which song?'});
      await c.scrobble(id, submission: b['submission'] == true, at: b['submission'] == true ? DateTime.now() : null);
      return (200, {'ok': true});
    }
    if (r.method != 'GET' && r.method != 'HEAD') return (404, {'error': 'Not found.'});
    final parts = api.split('/');
    switch (parts.first) {
      case 'albums':
        const types = {'newest', 'recent', 'frequent', 'random', 'alphabeticalByName', 'starred'};
        final type = types.contains(q['type']) ? q['type']! : 'newest';
        final offset = int.tryParse(q['offset'] ?? '')?.clamp(0, 100000) ?? 0;
        return (200, {'albums': [for (final a in await c.albums(type: type, size: 60, offset: offset)) album(a)]});
      case 'album' when parts.length == 2:
        return (200, album(await c.album(parts[1])));
      case 'artists':
        return (200, {'artists': [for (final a in await c.artists()) {'id': a.id, 'name': a.name, 'albumCount': a.albumCount}]});
      case 'artist' when parts.length == 2:
        final (a, albums) = await c.artist(parts[1]);
        return (200, {'id': a.id, 'name': a.name, 'albums': [for (final x in albums) album(x)]});
      case 'playlists':
        return (200, {'playlists': [for (final p in await c.playlists()) {'id': p.id, 'name': p.name, 'songCount': p.songCount, 'coverArt': p.coverArt}]});
      case 'playlist' when parts.length == 2:
        final p = await c.playlist(parts[1]);
        return (200, {'id': p.id, 'name': p.name, 'songs': [for (final s in p.songs) song(s)]});
      case 'search':
        final text = (q['q'] ?? '').trim();
        if (text.isEmpty) return (200, {'artists': [], 'albums': [], 'songs': []});
        final s = await c.search(text);
        return (200, {
          'artists': [for (final a in s.artists) {'id': a.id, 'name': a.name}],
          'albums': [for (final a in s.albums) album(a)],
          'songs': [for (final x in s.songs) song(x)],
        });
      case 'random':
        return (200, {'songs': [for (final s in await c.randomSongs(size: 80)) song(s)]});
      case 'stream' when parts.length == 2:
        await _proxy(r, c.streamUrl(parts[1]));
        return null;
      case 'cover' when parts.length == 2:
        final size = int.tryParse(q['size'] ?? '')?.clamp(32, 1200) ?? 300;
        await _proxy(r, c.coverUrl(parts[1], size: size));
        return null;
    }
    return (404, {'error': 'Not found.'});
  }

  http.Client get _client => _http ?? (_ownHttp ??= http.Client());

  /// Passes a song or a picture from the music server through (the browser
  /// never needs the music server's address or sign-in, and the page stays
  /// https). Jumping in a song works (Range).
  Future<void> _proxy(HttpRequest r, Uri url) async {
    final up = http.Request(r.method == 'HEAD' ? 'HEAD' : 'GET', url);
    final range = r.headers.value('range');
    if (range != null && RegExp(r'^bytes=\d*-\d*$').hasMatch(range)) up.headers['range'] = range;
    final http.StreamedResponse got;
    try {
      got = await _client.send(up).timeout(const Duration(seconds: 20));
    } catch (e) {
      return _send(r, 502, {'error': 'The music server cannot be reached.'});
    }
    final type = got.headers['content-type'] ?? '';
    if (got.statusCode >= 400 || type.contains('json') || type.contains('xml')) {
      await got.stream.drain<void>();
      return _send(r, 502, {'error': 'The music server did not send it.'});
    }
    final res = r.response..statusCode = got.statusCode;
    res.headers.set('cache-control', 'private, max-age=3600');
    for (final h in const ['content-type', 'content-length', 'content-range', 'accept-ranges']) {
      final v = got.headers[h];
      if (v != null) res.headers.set(h, v);
    }
    // Already compressed (audio, pictures).
    res.headers.set('content-encoding', 'identity');
    await res.addStream(got.stream);
    await res.close();
  }
}

/// Scenes run from the web page change only the home (no pages, no colour
/// mode on the PC that serves the page).
class _WebSceneHost implements SceneHost {
  @override
  bool get nightMode => false;
  @override
  Future<void> setNightMode(bool on) async {}
  @override
  void showPage(String page) {}
}

@immutable
class WebStatus {
  const WebStatus({this.on = false, this.port, this.error});
  final bool on;
  final int? port;
  final String? error;
}
