import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'core_config.dart';

/// HomeOps Web core (1.7.0, owner: "i want this exact app 1-1 replica that
/// i can open with any browsers on any devices ... if it compulsaryly have
/// to run a core/basement on any of one device then make it run in C1. I
/// need that website to have a login screen and admin can login with his
/// creds").
///
/// It serves the HomeOps app built for browsers and does for it what a
/// browser cannot:
///  * `/api/relay`: a WebSocket that carries an SSH connection as raw bytes
///    to one of the app's servers (SSH stays encrypted end to end between
///    the browser and the server; the core only passes ciphertext on),
///  * `/api/http/<origin>/...` and `/api/ws/<origin>/...`: Home Assistant
///    and Navidrome, which answer plain http on the home network,
///  * `/api/web/session` and `/api/web/google-token`: the sync's data key
///    and short-lived Google access tokens for the signed-in admin.
///
/// Security: it listens on 127.0.0.1 only (Tailscale Serve shares it in the
/// owner's tailnet over HTTPS). Every path but the sign-in page needs a
/// session, given only for the HomeOps admin's user name and password
/// (checked against the PBKDF2 hash the app wrote); without settings every
/// sign-in fails. Sessions are random 256-bit cookies (HttpOnly, Secure,
/// SameSite=Strict); API calls that change something and WebSockets must
/// come from the site itself (Origin); the relay and the proxy reach only
/// the addresses the app wrote.
class WebCore {
  WebCore({
    required this.configFile,
    required this.siteDir,
    this.host = '127.0.0.1',
    this.port = 47900,
    HttpClient? outbound,
    Uri? googleTokenEndpoint,
    DateTime Function()? clock,
    this.sessionLife = const Duration(days: 14),
    this.connectTimeout = const Duration(seconds: 10),
    this.log,
  })  : _out = outbound ?? HttpClient(),
        _tokenEndpoint = googleTokenEndpoint ?? Uri.parse('https://oauth2.googleapis.com/token'),
        _clock = clock ?? DateTime.now;

  final File configFile;
  final Directory siteDir;
  final String host;
  final int port;
  final Duration sessionLife;
  final Duration connectTimeout;
  final HttpClient _out;
  final Uri _tokenEndpoint;
  final DateTime Function() _clock;

  /// Where messages go (stdout when null).
  final void Function(String line)? log;

  static const cookieName = 'homeops_session';
  static const maxTunnels = 48;

  HttpServer? _server;
  CoreConfig _config = const CoreConfig();
  DateTime? _configStamp;
  Timer? _watch;
  final _sessions = <String, _Session>{};
  final _random = Random.secure();
  int _failures = 0;
  DateTime? _lockedUntil;
  int _tunnels = 0;
  (String, DateTime)? _googleToken;
  String? _googleScope;
  final _gz = <String, (String, List<int>)>{};

  int get boundPort => _server?.port ?? port;
  CoreConfig get config => _config;
  int get openTunnels => _tunnels;

  void _say(String line) => log == null ? stdout.writeln(line) : log!(line);

  Future<void> start() async {
    _loadConfig();
    _watch = Timer.periodic(const Duration(seconds: 3), (_) => _loadConfig());
    final s = await HttpServer.bind(host, port);
    s.idleTimeout = const Duration(seconds: 120);
    _server = s;
    s.listen((r) => unawaited(_handle(r)));
    _say('HomeOps Web core on http://$host:${s.port} (settings ${_config.ready ? 'ready' : 'missing'})');
  }

  Future<void> stop() async {
    _watch?.cancel();
    await _server?.close(force: true);
    _out.close(force: true);
  }

  /// Reads the settings again now (else every 3 s when the file changed).
  void reload() => _loadConfig(force: true);

  // ---- settings ------------------------------------------------------------

  void _loadConfig({bool force = false}) {
    try {
      if (!configFile.existsSync()) {
        if (_config.ready) _say('Settings file gone: sign-in closed.');
        _config = const CoreConfig();
        _configStamp = null;
        _sessions.clear();
        return;
      }
      final stamp = configFile.lastModifiedSync();
      if (!force && stamp == _configStamp) return;
      final next = CoreConfig.parse(configFile.readAsStringSync());
      final before = _config.admin?.fingerprint;
      _config = next;
      _configStamp = stamp;
      _googleToken = null;
      if (before != next.admin?.fingerprint) _sessions.clear();
      _say('Settings loaded (${next.ready ? 'ready' : 'incomplete'}, ${next.tcp.length} servers, ${next.http.length} web addresses).');
    } catch (e) {
      _say('Settings unreadable ($e): sign-in closed.');
      _config = const CoreConfig();
      _configStamp = null;
      _sessions.clear();
    }
  }

  // ---- requests ------------------------------------------------------------

  Future<void> _handle(HttpRequest r) async {
    try {
      _secureHeaders(r.response);
      final path = r.uri.path;
      if (path == '/login') return r.method == 'POST' ? await _login(r) : await _loginPage(r);
      final session = _session(r);
      if (session == null) return await _denied(r);
      if (path == '/logout') return r.method == 'POST' && _sameSite(r) ? await _logout(r, session) : await _send(r, HttpStatus.methodNotAllowed, {'error': 'Use the Sign out button.'});
      if (path.startsWith('/api/')) {
        if (!_sameSite(r)) return await _send(r, HttpStatus.forbidden, {'error': 'This request did not come from HomeOps Web.'});
        if (path == '/api/web/session') return await _sessionInfo(r);
        if (path == '/api/web/google-token' && r.method == 'POST') return await _googleTokenFor(r);
        if (path == '/api/relay') return await _relay(r);
        if (path.startsWith('/api/http/')) return await _proxyHttp(r);
        if (path.startsWith('/api/ws/')) return await _proxyWs(r);
        return await _send(r, HttpStatus.notFound, {'error': 'No such call.'});
      }
      if (r.method != 'GET' && r.method != 'HEAD') return await _send(r, HttpStatus.methodNotAllowed, {'error': 'Method not allowed.'});
      return await _static(r);
    } catch (e) {
      try {
        r.response.statusCode = HttpStatus.internalServerError;
        await r.response.close();
      } catch (_) {}
    }
  }

  void _secureHeaders(HttpResponse res) {
    final h = res.headers;
    h.set('X-Content-Type-Options', 'nosniff');
    // same-origin, not no-referrer: with no-referrer a browser sends the
    // sign-in form with "Origin: null", which the sign-in rightly refuses.
    // Other sites still get no referrer.
    h.set('Referrer-Policy', 'same-origin');
    h.set('X-Frame-Options', 'DENY');
  }

  Future<void> _send(HttpRequest r, int status, Object body) async {
    if (r.method == 'POST' || r.method == 'PUT') {
      try {
        await r.drain<void>().timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    r.response.statusCode = status;
    r.response.headers.contentType = ContentType.json;
    r.response.headers.set('Cache-Control', 'no-store');
    r.response.write(jsonEncode(body));
    await r.response.close();
  }

  /// No session: the sign-in page for a page request, else 401 with the
  /// gate's own WWW-Authenticate header.
  Future<void> _denied(HttpRequest r) async {
    final upgrade = WebSocketTransformer.isUpgradeRequest(r);
    final page = r.method == 'GET' && !upgrade && !r.uri.path.startsWith('/api/') && (r.uri.path == '/' || (r.headers.value('accept') ?? '').contains('text/html'));
    if (page) {
      r.response.statusCode = HttpStatus.seeOther;
      r.response.headers.set('Location', '/login');
      r.response.headers.set('Cache-Control', 'no-store');
      await r.response.close();
      return;
    }
    r.response.headers.set('WWW-Authenticate', 'Session realm="HomeOps Web"');
    await _send(r, HttpStatus.unauthorized, {'error': 'Sign in to HomeOps Web first.'});
  }

  // ---- sessions ------------------------------------------------------------

  _Session? _session(HttpRequest r) {
    if (!_config.ready) return null;
    String? token;
    try {
      for (final c in r.cookies) {
        if (c.name == cookieName) token = c.value;
      }
    } catch (_) {
      // Another site's cookie on the same host that dart:io cannot read.
      final raw = r.headers.value('cookie') ?? '';
      for (final part in raw.split(';')) {
        final kv = part.trim();
        if (kv.startsWith('$cookieName=')) token = kv.substring(cookieName.length + 1);
      }
    }
    if (token == null || token.length < 40) return null;
    final s = _sessions[token];
    if (s == null) return null;
    final now = _clock();
    if (now.isAfter(s.expires) || s.adminFingerprint != _config.admin!.fingerprint) {
      _sessions.remove(token);
      return null;
    }
    s.expires = now.add(sessionLife);
    return s;
  }

  /// API calls and WebSockets must come from the site itself (another site
  /// cannot send the cookie: SameSite=Strict; nor claim this origin).
  bool _sameSite(HttpRequest r) {
    final origin = r.headers.value('origin');
    final upgrade = WebSocketTransformer.isUpgradeRequest(r);
    if (origin == null) return r.method == 'GET' && !upgrade;
    final o = Uri.tryParse(origin);
    final hostHeader = r.headers.value('host');
    return o != null && hostHeader != null && o.authority == hostHeader;
  }

  Future<void> _login(HttpRequest r) async {
    final origin = r.headers.value('origin');
    if (origin != null && Uri.tryParse(origin)?.authority != r.headers.value('host')) {
      return _loginPage(r, message: 'That sign-in did not come from this page.', status: HttpStatus.forbidden);
    }
    final now = _clock();
    if (_lockedUntil != null && now.isBefore(_lockedUntil!)) {
      return _loginPage(r, message: 'Too many wrong tries. Wait ${_lockedUntil!.difference(now).inSeconds + 1} s and try again.', status: HttpStatus.tooManyRequests);
    }
    if (r.headers.contentLength > 4096) return _loginPage(r, message: 'That is too long.', status: HttpStatus.badRequest);
    final String body;
    try {
      body = await utf8.decoder.bind(r).join().timeout(const Duration(seconds: 10));
    } catch (_) {
      return _loginPage(r, message: 'The sign-in did not arrive. Try again.', status: HttpStatus.badRequest);
    }
    if (body.length > 4096) return _loginPage(r, message: 'That is too long.', status: HttpStatus.badRequest);
    Map<String, String> form;
    try {
      form = Uri.splitQueryString(body);
    } catch (_) {
      form = const {};
    }
    final user = form['user'] ?? '';
    final password = form['password'] ?? '';
    final admin = _config.admin;
    final ok = _config.ready && admin != null && user.isNotEmpty && password.isNotEmpty && admin.check(user, password);
    if (!ok) {
      _failures++;
      if (_failures >= 5) _lockedUntil = now.add(Duration(seconds: min(900, 30 * (1 << min(5, _failures - 5)))));
      final why = _config.ready ? 'Wrong user name or password.' : 'HomeOps Web is not connected yet. In the HomeOps app: Settings > Accounts > HomeOps Web > Connect.';
      _say('Sign-in refused.');
      return _loginPage(r, message: why, status: HttpStatus.unauthorized);
    }
    _failures = 0;
    _lockedUntil = null;
    final token = base64Url.encode(List<int>.generate(32, (_) => _random.nextInt(256))).replaceAll('=', '');
    _sessions.removeWhere((_, s) => now.isAfter(s.expires));
    if (_sessions.length >= 50) _sessions.remove(_sessions.keys.first);
    _sessions[token] = _Session(expires: now.add(sessionLife), adminFingerprint: admin.fingerprint);
    _say('Signed in.');
    r.response.statusCode = HttpStatus.seeOther;
    r.response.headers.set('Location', '/');
    r.response.headers.set('Cache-Control', 'no-store');
    r.response.headers.add('Set-Cookie', '$cookieName=$token; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=${sessionLife.inSeconds}');
    await r.response.close();
  }

  Future<void> _logout(HttpRequest r, _Session s) async {
    try {
      await r.drain<void>().timeout(const Duration(seconds: 5));
    } catch (_) {}
    _sessions.removeWhere((_, v) => identical(v, s));
    r.response.statusCode = HttpStatus.seeOther;
    r.response.headers.set('Location', '/login');
    r.response.headers.set('Cache-Control', 'no-store');
    r.response.headers.add('Set-Cookie', '$cookieName=; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=0');
    await r.response.close();
  }

  Future<void> _loginPage(HttpRequest r, {String? message, int status = HttpStatus.ok}) async {
    if (r.method == 'POST') {
      try {
        await r.drain<void>().timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    r.response.statusCode = status;
    r.response.headers.contentType = ContentType.html;
    r.response.headers.set('Cache-Control', 'no-store');
    r.response.headers.set('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'; img-src data:; form-action 'self'; frame-ancestors 'none'; base-uri 'none'");
    r.response.write(loginHtml(message, icon: _iconData()));
    await r.response.close();
  }

  (DateTime, String?)? _icon;

  /// The website's own icon (favicon.png of the site) inside the sign-in
  /// page as a data: address, so nothing but the page itself is served
  /// without a session.
  String? _iconData() {
    try {
      final f = File([siteDir.absolute.path, 'favicon.png'].join(Platform.pathSeparator));
      if (!f.existsSync()) return null;
      final stamp = f.lastModifiedSync();
      if (_icon?.$1 == stamp) return _icon!.$2;
      final bytes = f.readAsBytesSync();
      final png = bytes.length <= 16384 && bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47;
      _icon = (stamp, png ? 'data:image/png;base64,${base64Encode(bytes)}' : null);
      return _icon!.$2;
    } catch (_) {
      return null;
    }
  }

  static String _esc(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  static String loginHtml(String? message, {String? icon}) => '<!doctype html><html lang="en"><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="dark">'
      '${icon == null ? '' : '<link rel="icon" type="image/png" href="${_esc(icon)}">'}'
      '<title>HomeOps Web: sign in</title>'
      '<style>*{box-sizing:border-box}body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;'
      'background:#08090b;color:#e8eaee;font:16px -apple-system,BlinkMacSystemFont,"Segoe UI",Inter,Roboto,sans-serif}'
      'main{width:min(380px,92vw);padding:28px;border:1px solid #23272e;border-radius:18px;background:#0e1014}'
      'h1{margin:0 0 4px;font-size:22px}p{margin:0 0 18px;color:#9aa1ac;font-size:14px}'
      'label{display:block;font-size:13px;color:#9aa1ac;margin:12px 0 6px}'
      'input{width:100%;padding:12px 14px;border-radius:10px;border:1px solid #2a2f37;background:#15181d;color:#e8eaee;font-size:16px}'
      'input:focus{outline:none;border-color:#4c8dff}button{margin-top:20px;width:100%;padding:12px;border:0;border-radius:10px;'
      'background:#4c8dff;color:#fff;font-size:16px;font-weight:600;cursor:pointer}'
      '.e{margin:14px 0 0;padding:10px 12px;border-radius:10px;background:#3a1416;color:#ffb4b4;font-size:14px}'
      '.i{display:block;width:48px;height:48px;margin:0 0 14px}.f{margin:18px 0 0;font-size:13px}</style></head>'
      '<body><main>${icon == null ? '' : '<img class="i" src="${_esc(icon)}" alt="">'}<h1>HomeOps</h1><p>Sign in with the HomeOps admin user name and password.</p>'
      '<form method="post" action="/login" autocomplete="on">'
      '<label for="u">User name</label><input id="u" name="user" autocomplete="username" autocapitalize="none" spellcheck="false" required autofocus>'
      '<label for="p">Password</label><input id="p" name="password" type="password" autocomplete="current-password" required>'
      '<button type="submit">Sign in</button>'
      '${message == null ? '' : '<div class="e" role="alert">${_esc(message)}</div>'}'
      // 1.8.0: a forgotten password is reset in the app (with the sync
      // passphrase); the device that connected the website sends it here.
      '</form><p class="f">Forgot the password? In the HomeOps app: Admin sign-in, then "Forgot password?", with your sync passphrase. '
      'This website gets the new password from the device that connected it.</p></main></body></html>';

  // ---- the app's calls -------------------------------------------------------

  Future<void> _sessionInfo(HttpRequest r) {
    final c = _config;
    return _send(r, HttpStatus.ok, {
      'user': c.admin!.user,
      'key': c.sync!.key,
      'deviceId': c.sync!.deviceId,
      'deviceName': c.sync!.deviceName,
      'google': c.google == null ? null : {'email': c.google!.email, 'scopes': _googleScope ?? c.google!.scopes},
      'tcp': c.tcp.toList(),
      'http': c.http.toList(),
    });
  }

  Future<void> _googleTokenFor(HttpRequest r) async {
    try {
      await r.drain<void>().timeout(const Duration(seconds: 5));
    } catch (_) {}
    final g = _config.google;
    if (g == null) return _send(r, HttpStatus.conflict, {'error': 'No Google account was given to HomeOps Web. Connect it again from the HomeOps app.', 'needsSignIn': true});
    final cached = _googleToken;
    final now = _clock();
    if (cached != null && now.isBefore(cached.$2)) {
      return _send(r, HttpStatus.ok, {'access_token': cached.$1, 'expires_in': cached.$2.difference(now).inSeconds, 'scope': _googleScope ?? g.scopes});
    }
    try {
      final req = await _out.postUrl(_tokenEndpoint).timeout(connectTimeout);
      req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
      req.write(Uri(queryParameters: {
        'refresh_token': g.refreshToken,
        'client_id': g.clientId,
        'client_secret': g.clientSecret,
        'grant_type': 'refresh_token',
      }).query);
      final res = await req.close().timeout(const Duration(seconds: 30));
      final text = await utf8.decoder.bind(res).join();
      Object? j;
      try {
        j = jsonDecode(text);
      } catch (_) {}
      if (res.statusCode != 200 || j is! Map || j['access_token'] is! String) {
        final err = j is Map ? '${j['error'] ?? res.statusCode}' : '${res.statusCode}';
        return await _send(r, HttpStatus.badGateway, {'error': 'Google refused ($err).', 'needsSignIn': err == 'invalid_grant'});
      }
      final secs = j['expires_in'] is int ? j['expires_in'] as int : 3600;
      final until = now.add(Duration(seconds: max(60, secs - 120)));
      _googleToken = (j['access_token'] as String, until);
      if (j['scope'] is String) _googleScope = j['scope'] as String;
      return await _send(r, HttpStatus.ok, {'access_token': j['access_token'], 'expires_in': until.difference(now).inSeconds, 'scope': _googleScope ?? g.scopes});
    } catch (e) {
      return _send(r, HttpStatus.badGateway, {'error': 'Google could not be reached ($e).'});
    }
  }

  /// Close codes the app shows as messages (the reason is the text).
  static const closeNotAllowed = 4403;
  static const closeUnreachable = 4502;
  static const closeBusy = 4503;

  static String _reason(String s) {
    final b = utf8.encode(s);
    return b.length <= 120 ? s : utf8.decode(b.sublist(0, 120), allowMalformed: true);
  }

  /// SSH over a WebSocket: the bytes of one TCP connection to an allowed
  /// server.
  Future<void> _relay(HttpRequest r) async {
    if (!WebSocketTransformer.isUpgradeRequest(r)) return _send(r, HttpStatus.badRequest, {'error': 'Not a WebSocket.'});
    final target = CoreConfig.normalTcp('${r.uri.queryParameters['host'] ?? ''}:${r.uri.queryParameters['port'] ?? ''}');
    final WebSocket ws;
    try {
      ws = await WebSocketTransformer.upgrade(r);
    } catch (_) {
      return;
    }
    if (target == null || !_config.tcp.contains(target)) {
      await ws.close(closeNotAllowed, _reason('HomeOps Web may not connect there: connect the website again in the HomeOps app.'));
      return;
    }
    if (_tunnels >= maxTunnels) {
      await ws.close(closeBusy, 'Too many connections.');
      return;
    }
    final i = target.lastIndexOf(':');
    final Socket socket;
    try {
      socket = await Socket.connect(target.substring(0, i), int.parse(target.substring(i + 1)), timeout: connectTimeout);
    } catch (e) {
      await ws.close(closeUnreachable, _reason(e is SocketException ? 'Not reachable from the website: ${e.osError?.message ?? e.message}' : 'Not reachable from the website.'));
      return;
    }
    socket.setOption(SocketOption.tcpNoDelay, true);
    _tunnels++;
    ws.pingInterval = const Duration(seconds: 25);
    var closed = false;
    void end() {
      if (closed) return;
      closed = true;
      _tunnels--;
      socket.destroy();
      unawaited(ws.close());
    }

    socket.listen((data) {
      if (ws.readyState == WebSocket.open) ws.add(data);
    }, onDone: end, onError: (Object _) => end(), cancelOnError: true);
    ws.listen((m) {
      try {
        if (m is List<int>) {
          socket.add(m);
        } else if (m is String) {
          socket.add(utf8.encode(m));
        }
      } catch (_) {
        end();
      }
    }, onDone: end, onError: (Object _) => end(), cancelOnError: true);
  }

  /// `/api/http/<base64url origin>/<path>`: an allowed origin and its path.
  (String, String)? _target(String rawPath, String prefix) {
    final rest = rawPath.substring(prefix.length);
    final cut = rest.indexOf('/');
    final enc = cut < 0 ? rest : rest.substring(0, cut);
    String origin;
    try {
      origin = utf8.decode(base64Url.decode(base64Url.normalize(enc)));
    } catch (_) {
      return null;
    }
    final normal = CoreConfig.normalOrigin(origin);
    if (normal == null || !_config.http.contains(normal)) return null;
    return (normal, cut < 0 ? '/' : rest.substring(cut));
  }

  static const _forwardRequest = {'accept', 'accept-language', 'authorization', 'content-type', 'range', 'if-none-match', 'if-modified-since', 'if-range'};
  static const _forwardResponse = {'content-type', 'content-range', 'accept-ranges', 'etag', 'last-modified', 'cache-control', 'content-disposition'};

  Future<void> _proxyHttp(HttpRequest r) async {
    // The path as the browser sent it (still percent-encoded).
    final raw = r.requestedUri.path;
    final t = _target(raw, '/api/http/');
    if (t == null) return _send(r, HttpStatus.forbidden, {'error': 'HomeOps Web may not reach that address: connect the website again in the HomeOps app.'});
    final uri = Uri.parse('${t.$1}${t.$2}${r.uri.hasQuery ? '?${r.uri.query}' : ''}');
    HttpClientResponse res;
    try {
      final req = await _out.openUrl(r.method, uri).timeout(connectTimeout);
      req.followRedirects = false;
      r.headers.forEach((name, values) {
        if (_forwardRequest.contains(name.toLowerCase())) {
          for (final v in values) {
            req.headers.add(name, v);
          }
        }
      });
      final len = r.headers.contentLength;
      if (len >= 0) req.contentLength = len;
      await req.addStream(r);
      res = await req.close().timeout(const Duration(seconds: 60));
    } catch (e) {
      return _send(r, HttpStatus.badGateway, {'error': 'No answer from ${uri.host} ($e).'});
    }
    r.response.statusCode = res.statusCode;
    res.headers.forEach((name, values) {
      if (_forwardResponse.contains(name.toLowerCase())) {
        for (final v in values) {
          r.response.headers.add(name, v);
        }
      }
    });
    // Never compressed here: byte ranges of songs must stay exact.
    if (res.contentLength >= 0) r.response.contentLength = res.contentLength;
    r.response.bufferOutput = false;
    try {
      await r.response.addStream(res);
    } catch (_) {}
    await r.response.close();
  }

  Future<void> _proxyWs(HttpRequest r) async {
    if (!WebSocketTransformer.isUpgradeRequest(r)) return _send(r, HttpStatus.badRequest, {'error': 'Not a WebSocket.'});
    final t = _target(r.requestedUri.path, '/api/ws/');
    final WebSocket near;
    try {
      near = await WebSocketTransformer.upgrade(r);
    } catch (_) {
      return;
    }
    if (t == null) {
      await near.close(closeNotAllowed, _reason('HomeOps Web may not reach that address: connect the website again in the HomeOps app.'));
      return;
    }
    if (_tunnels >= maxTunnels) {
      await near.close(closeBusy, 'Too many connections.');
      return;
    }
    final o = Uri.parse(t.$1);
    final target = Uri(scheme: o.scheme == 'https' ? 'wss' : 'ws', host: o.host, port: o.port, path: t.$2, query: r.uri.hasQuery ? r.uri.query : null);
    final WebSocket far;
    try {
      far = await WebSocket.connect(target.toString()).timeout(connectTimeout);
    } catch (e) {
      await near.close(closeUnreachable, _reason('No answer from ${o.host}.'));
      return;
    }
    _tunnels++;
    near.pingInterval = const Duration(seconds: 25);
    var closed = false;
    void end() {
      if (closed) return;
      closed = true;
      _tunnels--;
      unawaited(far.close());
      unawaited(near.close());
    }

    far.listen((m) {
      if (near.readyState == WebSocket.open) near.add(m);
    }, onDone: end, onError: (Object _) => end(), cancelOnError: true);
    near.listen((m) {
      if (far.readyState == WebSocket.open) far.add(m);
    }, onDone: end, onError: (Object _) => end(), cancelOnError: true);
  }

  // ---- the app's files ---------------------------------------------------------

  static const _types = {
    'html': 'text/html; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'mjs': 'text/javascript; charset=utf-8',
    'json': 'application/json',
    'wasm': 'application/wasm',
    'css': 'text/css; charset=utf-8',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'svg': 'image/svg+xml',
    'ico': 'image/x-icon',
    'ttf': 'font/ttf',
    'otf': 'font/otf',
    'woff2': 'font/woff2',
    'txt': 'text/plain; charset=utf-8',
  };
  static const _compressible = {'html', 'js', 'mjs', 'json', 'wasm', 'css', 'svg', 'ttf', 'otf', 'txt', 'frag', 'map', ''};

  Future<void> _static(HttpRequest r) async {
    String rel;
    try {
      rel = Uri.decodeComponent(r.uri.path);
    } catch (_) {
      return _send(r, HttpStatus.badRequest, {'error': 'Bad path.'});
    }
    if (rel == '/' || rel.isEmpty) rel = '/index.html';
    final parts = rel.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty || parts.any((p) => p == '..' || p == '.' || p.contains('\\') || p.contains(':') || p.startsWith('.'))) {
      return _send(r, HttpStatus.badRequest, {'error': 'Bad path.'});
    }
    final file = File([siteDir.absolute.path, ...parts].join(Platform.pathSeparator));
    if (!file.existsSync()) return _send(r, HttpStatus.notFound, {'error': 'Not found.'});
    final ext = parts.last.contains('.') ? parts.last.split('.').last.toLowerCase() : '';
    final stat = file.statSync();
    final etag = '"${stat.size.toRadixString(16)}-${stat.modified.millisecondsSinceEpoch.toRadixString(16)}"';
    final res = r.response;
    res.headers.set('Content-Type', _types[ext] ?? 'application/octet-stream');
    // Always asked again (the names stay the same from release to release);
    // unchanged files answer 304 without a body.
    res.headers.set('Cache-Control', 'no-cache');
    res.headers.set('ETag', etag);
    if (r.headers.value('if-none-match') == etag) {
      res.statusCode = HttpStatus.notModified;
      return res.close();
    }
    final gzip = _compressible.contains(ext) && (r.headers.value('accept-encoding') ?? '').contains('gzip') && stat.size > 1024;
    if (gzip) {
      final key = file.path;
      var hit = _gz[key];
      if (hit == null || hit.$1 != etag) {
        hit = (etag, GZipCodec(level: 6).encode(await file.readAsBytes()));
        _gz[key] = hit;
      }
      res.headers.set('Content-Encoding', 'gzip');
      res.headers.set('Vary', 'Accept-Encoding');
      res.contentLength = hit.$2.length;
      if (r.method != 'HEAD') res.add(hit.$2);
      return res.close();
    }
    res.contentLength = stat.size;
    if (r.method == 'HEAD') return res.close();
    await res.addStream(file.openRead());
    await res.close();
  }
}

class _Session {
  _Session({required this.expires, required this.adminFingerprint});
  DateTime expires;
  final String adminFingerprint;
}

/// The compiled core: `homeops_web_core --config FILE --site DIR
/// [--host 127.0.0.1] [--port 47900]`.
Future<void> runCore(List<String> args) async {
  String? arg(String name) {
    final i = args.indexOf('--$name');
    return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
  }

  final config = arg('config');
  final site = arg('site');
  if (config == null || site == null) {
    stderr.writeln('Usage: homeops_web_core --config FILE --site DIR [--host 127.0.0.1] [--port 47900]');
    exitCode = 64;
    return;
  }
  final core = WebCore(
    configFile: File(config),
    siteDir: Directory(site),
    host: arg('host') ?? '127.0.0.1',
    port: int.tryParse(arg('port') ?? '') ?? 47900,
  );
  await core.start();
  final stop = Completer<void>();
  void quit(ProcessSignal _) {
    if (!stop.isCompleted) stop.complete();
  }

  ProcessSignal.sigint.watch().listen(quit);
  if (!Platform.isWindows) ProcessSignal.sigterm.watch().listen(quit);
  await stop.future;
  await core.stop();
}
