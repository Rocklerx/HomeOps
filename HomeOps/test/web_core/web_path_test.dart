import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/users.dart';
import 'package:homeops/models/host_key.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/home/ha_client.dart';
import 'package:homeops/services/music/subsonic.dart';
import 'package:homeops/web_core/core_server.dart';
import 'package:homeops/webapp/relay_socket.dart';
import 'package:homeops/webapp/web_site.dart';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/io.dart';

import '../support/fake_ha.dart';

/// 1.7.0 HomeOps Web: the browser's own code paths (the SSH relay, Home
/// Assistant's WebSocket, the music server over http) through the real core,
/// here in the Dart VM with the session cookie a browser would send. The
/// servers are stand-ins and the local WSL test lab; nothing real.
final String labHost = Platform.environment['HOMEOPS_LAB_HOST'] ?? '127.0.0.1';
final int labPort = int.tryParse(Platform.environment['HOMEOPS_LAB_PORT'] ?? '') ?? 2222;

bool _labUp() {
  try {
    RawSynchronousSocket.connectSync(labHost, labPort).closeSync();
    return true;
  } catch (_) {
    return false;
  }
}

class _Cookie extends http.BaseClient {
  _Cookie(this.cookie, this.origin);
  final String cookie;
  final String origin;
  final _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['cookie'] = cookie;
    request.headers['origin'] = origin;
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

void main() {
  late Directory tmp;
  late WebCore core;
  late FakeHomeAssistant ha;
  late HttpServer music;
  late WebSite site;

  /// http with the session cookie, as the browser sends it.
  late _Cookie browser;
  final key = base64Encode(List<int>.generate(32, (i) => 255 - i));

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('homeops-web-path');
    ha = FakeHomeAssistant(delay: const Duration(milliseconds: 10))..addHome();
    await ha.start();
    music = await HttpServer.bind('127.0.0.1', 0);
    music.listen((r) async {
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode({
        'subsonic-response': {'status': r.uri.queryParameters['u'] == 'tester' ? 'ok' : 'failed', 'version': '1.16.1'},
      }));
      await r.response.close();
    });
    final config = File('${tmp.path}${Platform.pathSeparator}config.json');
    await config.writeAsString(jsonEncode({
      'admin': AdminLogin.create('owner', 'secret-pass-1', iterations: 20000).toJson(),
      'sync': {'key': key, 'deviceId': 'web-1234-5678'},
      'allow': {
        'tcp': ['$labHost:$labPort'],
        'http': [ha.base.toString(), 'http://127.0.0.1:${music.port}'],
      },
    }));
    final siteDir = Directory('${tmp.path}${Platform.pathSeparator}site')..createSync();
    File('${siteDir.path}${Platform.pathSeparator}index.html').writeAsStringSync('<!doctype html>');
    core = WebCore(configFile: config, siteDir: siteDir, port: 0, log: (_) {});
    await core.start();
    final origin = 'http://127.0.0.1:${core.boundPort}';
    // The browser's sign-in.
    final c = HttpClient();
    final req = await c.postUrl(Uri.parse('$origin/login'));
    req.followRedirects = false;
    req.headers.set('origin', origin);
    req.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
    req.write('user=owner&password=secret-pass-1');
    final res = await req.close();
    await res.drain<void>();
    final cookie = RegExp('${WebCore.cookieName}=([^;]+)').firstMatch(res.headers.value('set-cookie')!)!.group(0)!;
    c.close();
    browser = _Cookie(cookie, origin);
    site = WebSite(
      Uri.parse(origin),
      client: browser,
      sockets: (url) => IOWebSocketChannel.connect(url, headers: {'cookie': cookie, 'origin': origin}),
    );
    WebSite.current = site;
  });

  tearDown(() async {
    WebSite.current = null;
    await core.stop();
    await ha.stop();
    await music.close(force: true);
    // Another program can hold a just-written file for a moment (Windows).
    for (var i = 0; i < 25; i++) {
      try {
        await tmp.delete(recursive: true);
        break;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  });

  test('the session gives the sync key and the website\'s device', () async {
    final s = (await site.session())!;
    expect(s.key, key);
    expect(s.deviceId, 'web-1234-5678');
    expect(s.user, 'owner');
    expect(s.tcp, contains('$labHost:$labPort'));
  });

  test('Home Assistant: the app\'s own WebSocket client, through the core', () async {
    final c = await HaConnection.connect(ha.base, 'test-token');
    expect(c.isOpen, isTrue);
    expect((await c.states()).map((e) => e.entityId), contains('media_player.apple_tv'));
    await c.close();
    await expectLater(HaConnection.connect(ha.base, 'wrong-token'), throwsA(isA<HaException>().having((e) => e.authFailed, 'authFailed', isTrue)));
  });

  test('a Home Assistant address the app did not send is refused, with the core\'s reason', () async {
    await expectLater(
      HaConnection.connect(Uri.parse('http://192.0.2.7:8123'), 'test-token'),
      throwsA(isA<HaException>().having((e) => e.message, 'message', contains('may not reach that address'))),
    );
  });

  test('the music server: the app\'s Subsonic client over the core\'s http proxy', () async {
    final base = SubsonicClient.parseAddress('127.0.0.1:${music.port}')!;
    final c = SubsonicClient(base: site.viaHttp(base), user: 'tester', password: 'test-pass', client: browser);
    await c.ping();
    expect(c.streamUrl('s1').path, '/api/http/${site.viaHttp(base).pathSegments[2]}/rest/stream.view');
    c.close();
  });

  test('SSH relay: a server the app did not send is refused with the core\'s reason', () async {
    final s = await RelaySocket.connect(site, '192.0.2.9', 22, const Duration(seconds: 5));
    await expectLater(s.stream.first, throwsA(isA<RelayRefused>().having((e) => e.message, 'message', contains('may not connect there'))));
  });

  test('SSH: the app\'s connection manager reaches the lab through the relay', () async {
    final s = AppServices.forTesting(webSession: (await site.session())!);
    addTearDown(s.dispose);
    s.connections.promptHandler = (_) async => HostKeyDecision.trust;
    final server = s.newServer(name: 'lab-web', host: labHost, port: labPort, username: 'homeops', authMethod: AuthMethod.password);
    s.saveServer(server, isNew: true);
    await s.credentials.setServerPassword(server.id, 'homeops-lab-pass');
    final r = await s.connections.of(server).run('echo relay-ok', timeout: const Duration(seconds: 30), interactive: true);
    expect(r.stdout.trim(), 'relay-ok');
    expect(core.openTunnels, 1, reason: 'one SSH connection, kept open for the next command');
    s.connections.remove(server.id);
  }, skip: _labUp() ? false : 'HomeOpsTestLab is not reachable at $labHost:$labPort');
}
