import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/medication_repository.dart';
import 'package:homeops/data/users.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/web/web_access.dart';

import '../support/fake_subsonic.dart';

/// A response of HomeOps Web: status, headers, body.
typedef _Res = ({int code, HttpHeaders headers, String body});

/// 1.6.0 HomeOps Web (owner: "I need a website which serves the same as this
/// app, like whatsapp web for whatsapp"). Tailscale Serve is played by the
/// test: it is the only thing that sets Tailscale-User-Login.
void main() {
  late AppServices s;
  late FakeSubsonic sub;
  final client = HttpClient();

  setUp(() async {
    sub = FakeSubsonic();
    s = AppServices.forTesting(
      musicClient: sub.client,
      webAssets: (name) async => name.endsWith('.html') ? '<!doctype html><title>HomeOps Web</title>' : '/* $name */',
    );
  });

  tearDown(() async {
    await s.web.stop();
    s.dispose();
  });

  tearDownAll(() => client.close(force: true));

  Future<_Res> call(String method, String path, {String? login, Map<String, String> headers = const {}, Object? body, String host = 'pc.example.ts.net'}) async {
    final req = await client.open(method, '127.0.0.1', s.web.boundPort!, path);
    req.headers.set('host', host);
    if (login != null) req.headers.set(WebAccessService.identityHeader, login);
    headers.forEach(req.headers.set);
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    // Songs and pictures are bytes, not text.
    return (code: res.statusCode, headers: res.headers, body: await const Utf8Decoder(allowMalformed: true).bind(res).join());
  }

  const page = {WebAccessService.requestHeader: '1', 'sec-fetch-site': 'same-origin', 'origin': 'https://pc.example.ts.net'};

  test('off by default; on, it listens on 127.0.0.1 only', () async {
    expect(s.web.enabled, isFalse);
    await s.web.start();
    expect(s.web.boundPort, isNull, reason: 'not switched on: no listener');
    expect(await s.web.setEnabled(true), isNull);
    expect(s.web.address, InternetAddress.loopbackIPv4);
    expect(s.web.address!.isLoopback, isTrue);
    expect(s.web.status.value.on, isTrue);
    expect(s.web.enabled, isTrue);
    final port = s.web.boundPort!;
    expect(await s.web.setEnabled(false), isNull);
    expect(s.web.boundPort, isNull);
    await expectLater(Socket.connect('127.0.0.1', port, timeout: const Duration(seconds: 2)), throwsA(isA<SocketException>()));
  });

  test('without Tailscale identity: 401 (Tailscale Serve realm); an unknown login: 403; nothing of HomeOps is sent', () async {
    await s.web.setEnabled(true);
    final anon = await call('GET', '/', headers: {'accept': 'text/html'});
    expect(anon.code, 401);
    expect(anon.headers.value('www-authenticate'), contains('Tailscale-Serve'));
    expect(anon.body, contains('Tailscale'));
    expect(anon.body, isNot(contains('/app.js')));
    final anonApi = await call('GET', '/api/me');
    expect(anonApi.code, 401);
    for (final p in ['/app.js', '/api/overview', '/api/home', '/api/medicines', '/api/music/albums']) {
      expect((await call('GET', p)).code, 401, reason: p);
    }
    final stranger = await call('GET', '/api/me', login: 'someone@example.com');
    expect(stranger.code, 403);
    expect(stranger.body, contains('may not use HomeOps Web'));
    // Another site's name for this address (DNS rebinding) gets nothing.
    s.web.setLogin('owner@example.com', AppUser.adminId);
    expect((await call('GET', '/api/me', login: 'owner@example.com', host: 'evil.example')).code, 421);
    // Every answer carries the strict browser rules.
    expect(anon.headers.value('content-security-policy'), contains("default-src 'self'"));
    expect(anon.headers.value('x-frame-options'), 'DENY');
    expect(anon.headers.value('cache-control'), 'no-store');
    expect(anon.headers.value('access-control-allow-origin'), isNull);
  });

  test('the admin\'s login sees everything; changes only from the page itself', () async {
    s.medications.create(name: 'Test medicine', slots: const [DoseSlot.morning]);
    await s.web.setEnabled(true);
    expect(s.web.setLogin('Owner@Example.com', AppUser.adminId), isNull);
    expect(s.web.logins, {'owner@example.com': AppUser.adminId});
    const login = 'owner@example.com';
    final me = jsonDecode((await call('GET', '/api/me', login: login)).body) as Map;
    expect(me['admin'], isTrue);
    expect((me['perms'] as List).toSet(), {for (final p in Perm.values) p.name});
    final index = await call('GET', '/', login: login);
    expect(index.code, 200);
    expect(index.body, contains('HomeOps Web'));
    expect((await call('GET', '/app.css', login: login)).headers.contentType?.mimeType, 'text/css');

    // The medicine log: read, and mark a dose taken (from the page only).
    final meds = jsonDecode((await call('GET', '/api/medicines', login: login)).body) as Map;
    final dose = ((meds['slots'] as List).first as Map)['doses'] as List;
    expect((dose.single as Map)['name'], 'Test medicine');
    final id = (dose.single as Map)['id'] as String;
    final noHeader = await call('POST', '/api/medicines/log', login: login, body: {'id': id, 'slot': 'morning'});
    expect(noHeader.code, 403, reason: 'not from the page (no X-HomeOps-Request)');
    final crossSite = await call('POST', '/api/medicines/log', login: login, headers: {...page, 'sec-fetch-site': 'cross-site'}, body: {'id': id, 'slot': 'morning'});
    expect(crossSite.code, 403);
    final otherOrigin = await call('POST', '/api/medicines/log', login: login, headers: {...page, 'origin': 'https://evil.example'}, body: {'id': id, 'slot': 'morning'});
    expect(otherOrigin.code, 403);
    expect(s.medications.day(MedicationRepository.doseDay(DateTime.now())), isEmpty, reason: 'nothing was logged by refused requests');
    final ok = await call('POST', '/api/medicines/log', login: login, headers: page, body: {'id': id, 'slot': 'morning'});
    expect(ok.code, 200);
    expect(s.medications.day(MedicationRepository.doseDay(DateTime.now())), hasLength(1));

    // Home: not connected, but readable; an unknown device is refused.
    expect((await call('GET', '/api/home', login: login)).code, 200);
    expect((await call('POST', '/api/home/power', login: login, headers: page, body: {'id': 'switch.unknown', 'on': true})).code, 404);
  });

  test('a guest\'s login gets only the guest\'s permissions', () async {
    await s.users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
    final guest = s.users.newUser('Guest');
    s.users.saveUser(guest);
    s.medications.create(name: 'Test medicine', slots: const [DoseSlot.night]);
    await s.web.setEnabled(true);
    s.web.setLogin('guest@example.com', guest.id);
    const login = 'guest@example.com';
    final me = jsonDecode((await call('GET', '/api/me', login: login)).body) as Map;
    expect(me['admin'], isFalse);
    expect((me['perms'] as List).toSet(), {for (final p in guestPreset) p.name});
    expect((await call('GET', '/api/medicines', login: login)).code, 403);
    expect((await call('POST', '/api/medicines/log', login: login, headers: page, body: {'id': 'x', 'slot': 'night'})).code, 403);
    expect((await call('GET', '/api/music/albums', login: login)).code, 403);
    final o = jsonDecode((await call('GET', '/api/overview', login: login)).body) as Map;
    expect(o.containsKey('servers'), isTrue, reason: 'server status: allowed');
    expect(o.containsKey('alerts'), isFalse, reason: 'needs attention: not for the guest');
    expect(o.containsKey('greeting'), isFalse, reason: 'messages: not for the guest');
    expect((await call('GET', '/api/home', login: login)).code, 200);
    // Only the admin manages HomeOps Web; this device's user is the admin.
    s.users.switchTo(guest.id);
    expect(await s.web.setEnabled(false), 'Only the admin can do this.');
    expect(s.web.setLogin('x@example.com', guest.id), 'Only the admin can do this.');
    expect(s.web.status.value.on, isTrue);
  });

  test('music through HomeOps: the library, songs and covers; the browser never gets the music server\'s sign-in', () async {
    expect(await s.music.connect('192.0.2.10:4533', 'tester', 'test-pass'), isNull);
    await s.web.setEnabled(true);
    s.web.setLogin('owner@example.com', AppUser.adminId);
    const login = 'owner@example.com';
    final albums = jsonDecode((await call('GET', '/api/music/albums?type=newest', login: login)).body) as Map;
    expect((albums['albums'] as List).map((a) => (a as Map)['name']), ['Album One', 'Album Two']);
    final album = await call('GET', '/api/music/album/al-1', login: login);
    expect(((jsonDecode(album.body) as Map)['songs'] as List).length, 3);
    final song = await call('GET', '/api/music/stream/s1', login: login);
    expect(song.code, 200);
    expect(song.headers.contentType?.mimeType, 'audio/flac');
    final picture = await call('GET', '/api/music/cover/al-1?size=120', login: login);
    expect(picture.headers.contentType?.mimeType, 'image/png');
    for (final r in [album, song, picture]) {
      expect(r.body, isNot(contains('192.0.2.10')));
      expect(r.body, isNot(contains('test-pass')));
    }
    expect(sub.calls.where((c) => c.$1 == 'stream').single.$2['id'], 's1');
    final scrobble = await call('POST', '/api/music/scrobble', login: login, headers: page, body: {'id': 's1', 'submission': true});
    expect(scrobble.code, 200);
    expect(sub.played, ['s1']);
  });
}
