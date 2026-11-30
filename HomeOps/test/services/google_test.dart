import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/sync/google_auth.dart';
import 'package:homeops/services/sync/sync_store.dart';

/// Stand-in for Google's token endpoint on 127.0.0.1.
class _FakeGoogle {
  late HttpServer server;
  final List<Map<String, String>> tokenRequests = [];
  String scope = 'openid email ${GoogleAuth.driveScope}';
  String? failRefreshWith;
  String? lastChallenge;

  Uri get auth => Uri.parse('http://127.0.0.1:${server.port}/auth');
  Uri get token => Uri.parse('http://127.0.0.1:${server.port}/token');
  Uri get revoke => Uri.parse('http://127.0.0.1:${server.port}/revoke');

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final body = Uri.splitQueryString(await utf8.decoder.bind(req).join());
      req.response.headers.contentType = ContentType.json;
      if (req.uri.path == '/token') {
        tokenRequests.add(body);
        if (body['grant_type'] == 'authorization_code') {
          final ok = body['code'] == 'the-code' &&
              lastChallenge == base64Url.encode(sha256.convert(ascii.encode(body['code_verifier']!)).bytes).replaceAll('=', '');
          if (!ok) {
            req.response.statusCode = 400;
            req.response.write(jsonEncode({'error': 'invalid_grant'}));
          } else {
            final payload = base64Url.encode(utf8.encode(jsonEncode({'email': 'owner@example.com'}))).replaceAll('=', '');
            req.response.write(jsonEncode({
              'access_token': 'at-1',
              'expires_in': 3599,
              'refresh_token': 'rt-1',
              'scope': scope,
              'id_token': 'h.$payload.s',
            }));
          }
        } else if (body['grant_type'] == 'refresh_token') {
          if (failRefreshWith != null) {
            req.response.statusCode = 400;
            req.response.write(jsonEncode({'error': failRefreshWith}));
          } else {
            req.response.write(jsonEncode({'access_token': 'at-${tokenRequests.length}', 'expires_in': 3599}));
          }
        }
      } else {
        req.response.statusCode = 200;
        req.response.write('{}');
      }
      await req.response.close();
    });
  }
}

/// Plays the browser: follows Google's redirect back to HomeOps.
Future<bool> Function(Uri) _browser(_FakeGoogle g, {String? state, String? error, String code = 'the-code'}) => (Uri url) async {
      expect(url.path, '/auth');
      final q = url.queryParameters;
      expect(q['code_challenge_method'], 'S256');
      expect(q['scope'], contains(GoogleAuth.driveScope));
      expect(q['access_type'], 'offline');
      final redirect = Uri.parse(q['redirect_uri']!);
      expect(redirect.host, '127.0.0.1', reason: 'the one-time redirect listens on loopback only');
      g.lastChallenge = q['code_challenge'];
      unawaited(() async {
        final c = HttpClient();
        final back = redirect.replace(queryParameters: {
          'state': state ?? q['state']!,
          if (error == null) 'code': code,
          'error': ?error,
        });
        final res = await (await c.getUrl(back)).close();
        await res.drain<void>();
        c.close();
      }());
      return true;
    };

void main() {
  late _FakeGoogle g;
  late MemorySecretStore secrets;
  setUp(() async {
    g = _FakeGoogle();
    await g.start();
    secrets = MemorySecretStore();
  });
  tearDown(() => g.server.close(force: true));

  GoogleAuth auth({Future<bool> Function(Uri)? browser}) => GoogleAuth(
        config: GoogleOAuthConfig(clientId: 'cid', clientSecret: 'csecret', authEndpoint: g.auth, tokenEndpoint: g.token, revokeEndpoint: g.revoke),
        secrets: secrets,
        openBrowser: browser ?? _browser(g),
        timeout: const Duration(seconds: 10),
      );

  group('Google sign-in (browser, PKCE, loopback redirect)', () {
    test('signs in, stores the refresh token in secure storage and refreshes access tokens', () async {
      final a = auth();
      expect(await a.signIn(), 'owner@example.com');
      expect(await secrets.read(GoogleAuth.refreshKey), 'rt-1');
      final first = g.tokenRequests.first;
      expect(first['client_id'], 'cid');
      expect(first['client_secret'], 'csecret');
      expect(first['code_verifier']!.length, greaterThanOrEqualTo(43));
      expect(await a.accessToken(), 'at-1');
      expect(await a.accessToken(forceRefresh: true), startsWith('at-'));
      expect(g.tokenRequests.last['grant_type'], 'refresh_token');
    });

    test('a redirect with the wrong state is rejected', () async {
      await expectLater(auth(browser: _browser(g, state: 'forged')).signIn(), throwsA(isA<GoogleAuthException>()));
      expect(await secrets.read(GoogleAuth.refreshKey), isNull);
    });

    test('cancel in the browser', () async {
      await expectLater(
        auth(browser: _browser(g, error: 'access_denied')).signIn(),
        throwsA(isA<GoogleAuthException>().having((e) => e.cancelled, 'cancelled', isTrue)),
      );
    });

    test('missing Drive permission is explained', () async {
      g.scope = 'openid email';
      await expectLater(
        auth().signIn(),
        throwsA(isA<GoogleAuthException>().having((e) => e.message, 'message', contains('tick the box'))),
      );
      expect(await secrets.read(GoogleAuth.refreshKey), isNull);
    });

    test('an expired test-mode sign-in asks to sign in again and forgets the token', () async {
      final a = auth();
      await a.signIn();
      g.failRefreshWith = 'invalid_grant';
      await expectLater(
        a.accessToken(forceRefresh: true),
        throwsA(isA<GoogleAuthException>().having((e) => e.needsSignIn, 'needsSignIn', isTrue)),
      );
      expect(await secrets.read(GoogleAuth.refreshKey), isNull);
    });
  });

  group('Google Drive app folder', () {
    late HttpServer drive;
    final files = <String, (String, Uint8List)>{};
    var tokenCalls = <bool>[];
    var rejectNext = false;
    setUp(() async {
      files.clear();
      tokenCalls = [];
      drive = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      drive.listen((req) async {
        final res = req.response;
        if (rejectNext) {
          rejectNext = false;
          res.statusCode = 401;
          await res.close();
          return;
        }
        expect(req.headers.value('authorization'), startsWith('Bearer tok'));
        final body = await req.fold<BytesBuilder>(BytesBuilder(), (b, c) => b..add(c));
        final bytes = body.takeBytes();
        final p = req.uri.path;
        res.headers.contentType = ContentType.json;
        if (req.method == 'GET' && p == '/drive/v3/files') {
          expect(req.uri.queryParameters['spaces'], 'appDataFolder');
          res.write(jsonEncode({
            'files': [for (final e in files.entries) {'id': e.key, 'name': e.value.$1, 'size': '${e.value.$2.length}'}],
          }));
        } else if (req.method == 'GET' && p.startsWith('/drive/v3/files/')) {
          expect(req.uri.queryParameters['alt'], 'media');
          res.headers.contentType = ContentType.binary;
          res.add(files[p.split('/').last]!.$2);
        } else if (req.method == 'POST' && p == '/upload/drive/v3/files') {
          expect(req.uri.queryParameters['uploadType'], 'multipart');
          final ct = req.headers.contentType!;
          final boundary = ct.parameters['boundary']!;
          final text = latin1.decode(bytes);
          final parts = text.split('--$boundary');
          final meta = jsonDecode(parts[1].split('\r\n\r\n')[1].trim()) as Map;
          expect(meta['parents'], ['appDataFolder']);
          final content = parts[2].split('\r\n\r\n').sublist(1).join('\r\n\r\n');
          final data = Uint8List.fromList(latin1.encode(content.substring(0, content.length - 2)));
          final id = 'id${files.length + 1}';
          files[id] = ('${meta['name']}', data);
          res.write(jsonEncode({'id': id}));
        } else if (req.method == 'PATCH' && p.startsWith('/upload/drive/v3/files/')) {
          final id = p.split('/').last;
          files[id] = (files[id]!.$1, bytes);
          res.write(jsonEncode({'id': id}));
        } else if (req.method == 'DELETE') {
          files.remove(p.split('/').last);
          res.statusCode = 204;
        } else {
          res.statusCode = 400;
        }
        await res.close();
      });
    });
    tearDown(() => drive.close(force: true));

    DriveAppDataStore store() => DriveAppDataStore(
          apiBase: Uri.parse('http://127.0.0.1:${drive.port}'),
          accessToken: ({bool forceRefresh = false}) async {
            tokenCalls.add(forceRefresh);
            return 'tok${tokenCalls.length}';
          },
        );

    test('create, list, download, replace and delete files', () async {
      final s = store();
      final bin = Uint8List.fromList(List<int>.generate(3000, (i) => i % 251));
      final id = await s.upload('homeops-dev-x.bin', bin);
      expect(files[id]!.$1, 'homeops-dev-x.bin');
      expect(await s.download(id), bin);
      final listed = await s.list();
      expect(listed.single.name, 'homeops-dev-x.bin');
      expect(listed.single.size, 3000);
      final bin2 = Uint8List.fromList([1, 2, 3, 13, 10, 45, 45]);
      expect(await s.upload('ignored', bin2, existingId: id), id);
      expect(await s.download(id), bin2);
      await s.delete(id);
      expect(await s.list(), isEmpty);
    });

    test('an expired access token is refreshed once', () async {
      final s = store();
      rejectNext = true;
      expect(await s.list(), isEmpty);
      expect(tokenCalls, [false, true]);
    });
  });
}
