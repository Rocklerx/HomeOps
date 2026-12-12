import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/users.dart';
import 'package:homeops/web_core/core_config.dart';
import 'package:homeops/web_core/core_server.dart';

/// 1.7.0 HomeOps Web core: the website on C1 (owner: "I need that website
/// to have a login screen and admin can login with his creds").
void main() {
  late Directory tmp;
  late File config;
  late Directory site;
  late WebCore core;
  late HttpServer google;
  late ServerSocket echo;
  late HttpServer far;
  var googleCalls = 0;
  final client = HttpClient();
  final key = base64Encode(List<int>.generate(32, (i) => i));
  const deviceId = 'web-0000-1111-2222';

  String base() => 'http://127.0.0.1:${core.boundPort}';
  String origin() => base();

  Map<String, Object?> settings({String user = 'owner', String password = 'secret-pass-1', Set<String>? tcp, Set<String>? http}) {
    final login = AdminLogin.create(user, password, iterations: 20000);
    return {
      'admin': login.toJson(),
      'google': {'clientId': 'test-client', 'clientSecret': 'test-secret', 'refreshToken': 'test-refresh', 'email': 'owner@example.com', 'scopes': 'openid email'},
      'sync': {'key': key, 'deviceId': deviceId},
      'allow': {
        'tcp': [...(tcp ?? {'127.0.0.1:${echo.port}'})],
        'http': [...(http ?? {'http://127.0.0.1:${far.port}'})],
      },
    };
  }

  Future<void> write(Map<String, Object?> s) async {
    await config.writeAsString(jsonEncode(s));
    core.reload();
  }

  Future<(int, Map<String, String>, String)> req(String method, String path, {String? cookie, String? body, String? originHeader, Map<String, String> headers = const {}}) async {
    final r = await client.openUrl(method, Uri.parse('${base()}$path'));
    r.followRedirects = false;
    if (cookie != null) r.headers.set('cookie', '${WebCore.cookieName}=$cookie');
    if (originHeader != null) r.headers.set('origin', originHeader);
    headers.forEach(r.headers.set);
    if (body != null) {
      r.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
      r.write(body);
    }
    final res = await r.close();
    final text = await utf8.decoder.bind(res).join();
    final h = <String, String>{};
    res.headers.forEach((n, v) => h[n] = v.join(', '));
    return (res.statusCode, h, text);
  }

  Future<String> signIn({String user = 'owner', String password = 'secret-pass-1'}) async {
    final r = await req('POST', '/login', body: 'user=${Uri.encodeQueryComponent(user)}&password=${Uri.encodeQueryComponent(password)}', originHeader: origin());
    expect(r.$1, HttpStatus.seeOther, reason: r.$3);
    final c = r.$2['set-cookie']!;
    return RegExp('${WebCore.cookieName}=([^;]+)').firstMatch(c)!.group(1)!;
  }

  Future<WebSocket> socket(String path, String cookie) => WebSocket.connect('ws://127.0.0.1:${core.boundPort}$path', headers: {'cookie': '${WebCore.cookieName}=$cookie', 'origin': origin()});

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('homeops-web-core');
    config = File('${tmp.path}${Platform.pathSeparator}config.json');
    site = Directory('${tmp.path}${Platform.pathSeparator}site')..createSync();
    File('${site.path}${Platform.pathSeparator}index.html').writeAsStringSync('<!doctype html><title>HomeOps</title>${'x' * 2000}');
    File('${site.path}${Platform.pathSeparator}main.dart.js').writeAsStringSync('console.log("app");');
    googleCalls = 0;
    google = await HttpServer.bind('127.0.0.1', 0);
    google.listen((r) async {
      googleCalls++;
      final form = Uri.splitQueryString(await utf8.decoder.bind(r).join());
      final ok = form['refresh_token'] == 'test-refresh' && form['client_id'] == 'test-client' && form['grant_type'] == 'refresh_token';
      r.response.statusCode = ok ? 200 : 400;
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode(ok ? {'access_token': 'token-$googleCalls', 'expires_in': 3600, 'scope': 'openid email drive.appdata'} : {'error': 'invalid_grant'}));
      await r.response.close();
    });
    echo = await ServerSocket.bind('127.0.0.1', 0);
    echo.listen((s) => s.listen((d) => s.add([...utf8.encode('echo:'), ...d]), onDone: s.destroy));
    far = await HttpServer.bind('127.0.0.1', 0);
    far.listen((r) async {
      if (r.uri.path == '/api/websocket') {
        final ws = await WebSocketTransformer.upgrade(r);
        ws.listen((m) => ws.add('ha:$m'));
        return;
      }
      if (r.uri.path == '/rest/stream.view') {
        final range = r.headers.value('range');
        r.response.statusCode = range == null ? 200 : 206;
        r.response.headers.set('accept-ranges', 'bytes');
        if (range != null) r.response.headers.set('content-range', 'bytes 2-4/10');
        r.response.headers.contentType = ContentType('audio', 'mpeg');
        r.response.add(range == null ? List<int>.generate(10, (i) => i) : [2, 3, 4]);
        await r.response.close();
        return;
      }
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode({'path': r.uri.path, 'query': r.uri.query, 'cookie': r.headers.value('cookie'), 'auth': r.headers.value('authorization')}));
      await r.response.close();
    });
    core = WebCore(configFile: config, siteDir: site, port: 0, googleTokenEndpoint: Uri.parse('http://127.0.0.1:${google.port}/token'), log: (_) {});
    await core.start();
    await write(settings());
  });

  tearDown(() async {
    await core.stop();
    await google.close(force: true);
    await echo.close();
    await far.close(force: true);
    // On Windows another program (a virus scanner) can hold a file that was
    // just written for a moment: try again for a few seconds (as the lab
    // tests do); a folder left behind in the temp folder fails no test.
    for (var i = 0; i < 25; i++) {
      try {
        await tmp.delete(recursive: true);
        break;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  });

  test('it listens on 127.0.0.1 only by default', () {
    expect(WebCore(configFile: config, siteDir: site).host, '127.0.0.1');
  });

  test('anonymous: the app, its files and every call are refused (the sign-in page only)', () async {
    var r = await req('GET', '/');
    expect(r.$1, HttpStatus.seeOther);
    expect(r.$2['location'], '/login');
    r = await req('GET', '/main.dart.js');
    expect(r.$1, HttpStatus.unauthorized);
    // Exactly the header the website update looks for (WebLinkService.gateHeader).
    expect(r.$2['www-authenticate'], 'Session realm="HomeOps Web"');
    expect(r.$3, isNot(contains('console.log')));
    r = await req('GET', '/api/web/session');
    expect(r.$1, HttpStatus.unauthorized);
    expect(r.$2['www-authenticate'], 'Session realm="HomeOps Web"');
    expect(r.$3, isNot(contains(key)));
    r = await req('POST', '/api/web/google-token', originHeader: origin());
    expect(r.$1, HttpStatus.unauthorized);
    expect(googleCalls, 0);
    await expectLater(WebSocket.connect('ws://127.0.0.1:${core.boundPort}/api/relay?host=127.0.0.1&port=${echo.port}', headers: {'origin': origin()}), throwsA(isA<WebSocketException>()));
    // A made-up cookie is no session.
    r = await req('GET', '/api/web/session', cookie: 'A' * 43);
    expect(r.$1, HttpStatus.unauthorized);
    r = await req('GET', '/login');
    expect(r.$1, HttpStatus.ok);
    expect(r.$3, contains('name="password"'));
    // 1.8.0: where a forgotten password is reset (only text: no way to
    // reset it here).
    expect(r.$3, contains('Forgot the password? In the HomeOps app'));
    expect(r.$3, isNot(contains('passphrase"')), reason: 'no passphrase field on the website');
    expect(r.$2['content-security-policy'], contains("default-src 'none'"));
    expect(r.$2['x-frame-options'], 'DENY');
    // Same-origin referrers: a browser then sends the sign-in form with this
    // site's Origin (with no-referrer it sends "Origin: null", refused below).
    expect(r.$2['referrer-policy'], 'same-origin');
  });

  test('sign-in: the app\'s admin password (its PBKDF2 hash); wrong tries are slowed down', () async {
    var r = await req('POST', '/login', body: 'user=owner&password=wrong', originHeader: origin());
    expect(r.$1, HttpStatus.unauthorized);
    expect(r.$3, contains('Wrong user name or password'));
    expect(r.$2['set-cookie'], isNull);
    // Another site cannot post the form.
    r = await req('POST', '/login', body: 'user=owner&password=secret-pass-1', originHeader: 'https://evil.example');
    expect(r.$1, HttpStatus.forbidden);
    expect(r.$2['set-cookie'], isNull);
    // Nor a page that hides where it came from.
    r = await req('POST', '/login', body: 'user=owner&password=secret-pass-1', originHeader: 'null');
    expect(r.$1, HttpStatus.forbidden);
    expect(r.$2['set-cookie'], isNull);
    // The user name in any case, as in the app.
    final cookie = await signIn(user: '  OWNER ');
    expect(cookie.length, greaterThanOrEqualTo(43));
    r = await req('GET', '/', cookie: cookie);
    expect(r.$1, HttpStatus.ok);
    expect(r.$3, contains('<title>HomeOps</title>'));
    // Five wrong tries: a pause, even for the right password.
    for (var i = 0; i < 5; i++) {
      await req('POST', '/login', body: 'user=owner&password=nope$i', originHeader: origin());
    }
    r = await req('POST', '/login', body: 'user=owner&password=secret-pass-1', originHeader: origin());
    expect(r.$1, HttpStatus.tooManyRequests);
    expect(r.$3, contains('Too many wrong tries'));
  });

  test('the cookie is HttpOnly, Secure and SameSite=Strict; Sign out ends the session', () async {
    final r = await req('POST', '/login', body: 'user=owner&password=secret-pass-1', originHeader: origin());
    final c = r.$2['set-cookie']!;
    expect(c, contains('HttpOnly'));
    expect(c, contains('Secure'));
    expect(c, contains('SameSite=Strict'));
    final cookie = RegExp('${WebCore.cookieName}=([^;]+)').firstMatch(c)!.group(1)!;
    expect((await req('GET', '/api/web/session', cookie: cookie)).$1, HttpStatus.ok);
    expect((await req('POST', '/logout', cookie: cookie, originHeader: origin())).$1, HttpStatus.seeOther);
    expect((await req('GET', '/api/web/session', cookie: cookie)).$1, HttpStatus.unauthorized);
  });

  test('no settings or another admin password: no sign-in, old sessions end', () async {
    final cookie = await signIn();
    await write(settings(password: 'a-new-password'));
    expect((await req('GET', '/api/web/session', cookie: cookie)).$1, HttpStatus.unauthorized, reason: 'the admin changed');
    await config.delete();
    core.reload();
    final r = await req('POST', '/login', body: 'user=owner&password=a-new-password', originHeader: origin());
    expect(r.$1, HttpStatus.unauthorized);
    expect(r.$3, contains('not connected yet'));
    await config.writeAsString('{not json');
    core.reload();
    expect((await req('POST', '/login', body: 'user=owner&password=a-new-password', originHeader: origin())).$1, HttpStatus.unauthorized);
  });

  test('session: the sync key and the website\'s device; Google tokens without the refresh token', () async {
    final cookie = await signIn();
    var r = await req('GET', '/api/web/session', cookie: cookie);
    final j = jsonDecode(r.$3) as Map;
    expect(j['key'], key);
    expect(j['deviceId'], deviceId);
    expect(j['user'], 'owner');
    expect(r.$2['cache-control'], 'no-store');
    expect(r.$3, isNot(contains('test-refresh')));
    expect(r.$3, isNot(contains('test-secret')));
    // A call from another site is refused even with the cookie.
    r = await req('POST', '/api/web/google-token', cookie: cookie, originHeader: 'https://evil.example');
    expect(r.$1, HttpStatus.forbidden);
    r = await req('POST', '/api/web/google-token', cookie: cookie, originHeader: origin());
    expect(r.$1, HttpStatus.ok);
    expect((jsonDecode(r.$3) as Map)['access_token'], 'token-1');
    expect(r.$3, isNot(contains('test-refresh')));
    r = await req('POST', '/api/web/google-token', cookie: cookie, originHeader: origin());
    expect((jsonDecode(r.$3) as Map)['access_token'], 'token-1', reason: 'kept until it nearly expires');
    expect(googleCalls, 1);
  });

  test('SSH relay: bytes to an allowed server and back; other addresses are refused', () async {
    final cookie = await signIn();
    final ws = await socket('/api/relay?host=127.0.0.1&port=${echo.port}', cookie);
    final got = Completer<List<int>>();
    ws.listen((m) {
      if (!got.isCompleted) got.complete(m as List<int>);
    });
    ws.add(utf8.encode('SSH-2.0-test'));
    expect(utf8.decode(await got.future.timeout(const Duration(seconds: 5))), 'echo:SSH-2.0-test');
    await ws.close();

    final no = await socket('/api/relay?host=127.0.0.1&port=9', cookie);
    await no.listen((_) {}).asFuture<void>().timeout(const Duration(seconds: 5));
    expect(no.closeCode, WebCore.closeNotAllowed);
    expect(no.closeReason, contains('may not connect there'));
    // A WebSocket from another site is refused.
    await expectLater(
      WebSocket.connect('ws://127.0.0.1:${core.boundPort}/api/relay?host=127.0.0.1&port=${echo.port}', headers: {'cookie': '${WebCore.cookieName}=$cookie', 'origin': 'https://evil.example'}),
      throwsA(isA<WebSocketException>()),
    );
  });

  test('proxy: Home Assistant / Navidrome over http, song ranges kept exact; only allowed origins', () async {
    final cookie = await signIn();
    final enc = base64Url.encode(utf8.encode('http://127.0.0.1:${far.port}')).replaceAll('=', '');
    var r = await req('GET', '/api/http/$enc/rest/ping.view?u=tester&t=abc', cookie: cookie, headers: {'authorization': 'Bearer ha-token'});
    expect(r.$1, HttpStatus.ok);
    final j = jsonDecode(r.$3) as Map;
    expect(j['path'], '/rest/ping.view');
    expect(j['query'], 'u=tester&t=abc');
    expect(j['auth'], 'Bearer ha-token');
    expect(j['cookie'], isNull, reason: 'the website\'s cookie stays here');
    final song = await client.getUrl(Uri.parse('${base()}/api/http/$enc/rest/stream.view?id=s1'));
    song.headers.set('cookie', '${WebCore.cookieName}=$cookie');
    song.headers.set('range', 'bytes=2-4');
    song.headers.set('accept-encoding', 'gzip');
    final sr = await song.close();
    expect(sr.statusCode, 206);
    expect(sr.headers.value('content-range'), 'bytes 2-4/10');
    expect(await sr.fold<List<int>>([], (a, b) => a..addAll(b)), [2, 3, 4]);
    final other = base64Url.encode(utf8.encode('http://192.0.2.1:80')).replaceAll('=', '');
    r = await req('GET', '/api/http/$other/', cookie: cookie);
    expect(r.$1, HttpStatus.forbidden);
    // WebSocket to Home Assistant.
    final ws = await socket('/api/ws/$enc/api/websocket', cookie);
    final got = Completer<String>();
    ws.listen((m) {
      if (!got.isCompleted) got.complete(m as String);
    });
    ws.add('{"type":"auth"}');
    expect(await got.future.timeout(const Duration(seconds: 5)), 'ha:{"type":"auth"}');
    await ws.close();
  });

  test('the app\'s files: no way out of the folder; unchanged files answer 304; large ones gzip', () async {
    final cookie = await signIn();
    expect((await req('GET', '/..%2F..%2Fconfig.json', cookie: cookie)).$1, HttpStatus.badRequest);
    expect((await req('GET', '/.secret', cookie: cookie)).$1, HttpStatus.badRequest);
    expect((await req('GET', '/nothing.js', cookie: cookie)).$1, HttpStatus.notFound);
    var r = await req('GET', '/index.html', cookie: cookie);
    final etag = r.$2['etag']!;
    expect(r.$2['cache-control'], 'no-cache');
    r = await req('GET', '/index.html', cookie: cookie, headers: {'if-none-match': etag});
    expect(r.$1, HttpStatus.notModified);
    final g = await client.getUrl(Uri.parse('${base()}/index.html'));
    g.headers.set('cookie', '${WebCore.cookieName}=$cookie');
    g.headers.set('accept-encoding', 'gzip');
    final gr = await g.close();
    expect(gr.headers.value('content-encoding'), 'gzip');
  });

  test('settings: only valid addresses, keys and device ids are used', () {
    final c = CoreConfig.parse(jsonEncode({
      'admin': {'user': 'x', 'salt': base64Encode([1, 2, 3]), 'hash': base64Encode([1]), 'n': 5},
      'sync': {'key': base64Encode([1, 2]), 'deviceId': 'bad id'},
      'allow': {
        'tcp': ['Host.Example:22', 'no-port', 'h:99999', '[fd00::1]:2222'],
        'http': ['HTTP://HA.example:8123/path', 'ftp://x', 'https://music.example'],
      },
    }));
    expect(c.admin, isNull, reason: 'too few iterations, too short');
    expect(c.sync, isNull);
    expect(c.ready, isFalse);
    expect(c.tcp, {'host.example:22', 'fd00::1:2222'});
    expect(c.http, {'http://ha.example:8123', 'https://music.example:443'});
  });

  test('PBKDF2 here gives the app\'s AdminLogin hash', () {
    final login = AdminLogin.create('owner', 'pw-12345', iterations: 12000);
    final creds = AdminCreds.fromJson(login.toJson())!;
    expect(creds.check('owner', 'pw-12345'), isTrue);
    expect(creds.check('owner', 'pw-12346'), isFalse);
    expect(pbkdf2Sha256(utf8.encode('pw-12345'), login.salt, 12000, 32), login.hash);
  });
}
