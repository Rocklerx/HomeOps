import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../core/app_log.dart';
import '../../data/secret_store.dart';
import '../../webapp/web_site.dart';

/// Google OAuth client of this build. The values come from the build
/// (`--dart-define-from-file`, made by scripts\google_defines.ps1 from the
/// files in the signing folder), never from the source code.
class GoogleOAuthConfig {
  GoogleOAuthConfig({
    required this.clientId,
    required this.clientSecret,
    Uri? authEndpoint,
    Uri? tokenEndpoint,
    Uri? revokeEndpoint,
  })  : authEndpoint = authEndpoint ?? _auth,
        tokenEndpoint = tokenEndpoint ?? _token,
        revokeEndpoint = revokeEndpoint ?? _revoke;

  static final _auth = Uri.parse('https://accounts.google.com/o/oauth2/v2/auth');
  static final _token = Uri.parse('https://oauth2.googleapis.com/token');
  static final _revoke = Uri.parse('https://oauth2.googleapis.com/revoke');

  /// Google's "installed app" (desktop) client: Google documents that its
  /// secret cannot be kept secret in an app and does not rely on it.
  final String clientId;
  final String clientSecret;
  final Uri authEndpoint;
  final Uri tokenEndpoint;
  final Uri revokeEndpoint;

  static const _id = String.fromEnvironment('HOMEOPS_GOOGLE_CLIENT_ID');
  static const _secret = String.fromEnvironment('HOMEOPS_GOOGLE_CLIENT_SECRET');

  /// The build's client, or null when the build has none.
  static GoogleOAuthConfig? fromEnvironment() =>
      _id.isEmpty || _secret.isEmpty ? null : GoogleOAuthConfig(clientId: _id, clientSecret: _secret);
}

class GoogleAuthException implements Exception {
  const GoogleAuthException(this.message, {this.needsSignIn = false, this.cancelled = false});
  final String message;
  final bool needsSignIn;
  final bool cancelled;
  @override
  String toString() => message;
}

/// Signs in to Google in the device's browser (OAuth 2.0 for installed apps,
/// RFC 8252: authorization code with PKCE and a one-time loopback redirect).
///
/// HomeOps never sees the Google password. The permission requested for
/// sync is `drive.appdata`: HomeOps' own hidden folder in the user's Drive
/// (it cannot see any other file) plus the e-mail address to show who is
/// signed in. Only when the user connects Calendar and Tasks does it also
/// ask for `calendar.events` (events only: read, add, change; no calendar
/// settings or sharing) and `tasks.readonly` (read only). Sign-ins from
/// 1.3 / 1.4 have `calendar.events.readonly` and can only read.
///
/// The loopback listener binds 127.0.0.1 only, on a port chosen by the
/// system, accepts exactly one redirect with the expected random `state`,
/// and closes again (at the latest after 5 minutes).
class GoogleAuth {
  GoogleAuth({
    required this.config,
    required SecretStore secrets,
    http.Client? client,
    Future<bool> Function(Uri url)? openBrowser,
    this.timeout = const Duration(minutes: 5),
    this.onWaiting,
    this.webTokens,
    this.webEmail,
    String webScopes = '',
  })  : _secrets = secrets,
        _client = client ?? http.Client(),
        _openBrowser = openBrowser,
        _webScopes = webScopes;

  /// HomeOps Web (1.7.0): access tokens come from the website's core, which
  /// keeps the Google sign-in of the device that connected the website (the
  /// browser never sees the refresh token).
  final Future<WebGoogleToken> Function()? webTokens;
  final String? webEmail;
  String _webScopes;
  bool get _web => webTokens != null;

  final GoogleOAuthConfig config;
  final SecretStore _secrets;
  final http.Client _client;
  final Future<bool> Function(Uri url)? _openBrowser;
  final Duration timeout;

  /// Told when HomeOps starts / stops waiting for the browser (Android keeps
  /// the app awake meanwhile, otherwise it may be paused in the background).
  final Future<void> Function(bool waiting)? onWaiting;

  static const driveScope = 'https://www.googleapis.com/auth/drive.appdata';

  /// Read-only Calendar events and Tasks (1.3, asked for only when the user
  /// connects them).
  static const calendarScope = 'https://www.googleapis.com/auth/calendar.events.readonly';
  static const tasksScope = 'https://www.googleapis.com/auth/tasks.readonly';

  /// Calendar events, read and change (1.5.0: add, edit and delete events
  /// in HomeOps' calendar). Asked for instead of [calendarScope] from 1.5.0.
  static const calendarWriteScope = 'https://www.googleapis.com/auth/calendar.events';
  static const _scopes = 'openid email $driveScope';
  static const refreshKey = 'google.refresh_token';
  static const emailKey = 'google.email';

  /// Space-separated scopes Google granted (not secret; kept with the token).
  static const scopesKey = 'google.scopes';

  String? _accessToken;
  DateTime? _expires;
  HttpServer? _pending;
  static final _random = math.Random.secure();

  Future<bool> get isSignedIn async => _web || ((await _secrets.read(refreshKey))?.isNotEmpty ?? false);
  Future<String?> get email async => _web ? webEmail : _secrets.read(emailKey);

  /// Cancels a sign-in that is waiting for the browser.
  Future<void> cancel() async {
    final s = _pending;
    _pending = null;
    await s?.close(force: true);
  }

  /// Scopes Google granted to this device's sign-in.
  Future<Set<String>> grantedScopes() async {
    if (_web) return _webScopes.split(' ').where((x) => x.isNotEmpty).toSet();
    final s = await _secrets.read(scopesKey);
    // Sign-ins from before 1.3 did not record them: they had Drive only.
    if (s == null) return await isSignedIn ? {driveScope} : const {};
    return s.split(' ').where((x) => x.isNotEmpty).toSet();
  }

  /// Runs the browser sign-in. Returns the account's e-mail address.
  ///
  /// With [calendar] HomeOps also asks to read Calendar events and Tasks
  /// (read only). With [expectEmail] the sign-in must be that account (the
  /// one sync uses); another account is refused and nothing is changed.
  Future<String> signIn({bool calendar = false, String? expectEmail}) async {
    if (_web) {
      throw const GoogleAuthException(
        'HomeOps Web uses the Google account of the app that connected the website. '
        'To change it, sign in there and connect the website again.',
        cancelled: true,
      );
    }
    final open = _openBrowser;
    if (open == null) throw const GoogleAuthException('No browser available to sign in.');
    await cancel();
    final verifier = _randomString(64);
    final challenge = base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
    final state = _randomString(32);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _pending = server;
    final redirect = 'http://127.0.0.1:${server.port}';
    final url = config.authEndpoint.replace(queryParameters: {
      'client_id': config.clientId,
      'redirect_uri': redirect,
      'response_type': 'code',
      'scope': calendar ? '$_scopes $calendarWriteScope $tasksScope' : _scopes,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'state': state,
      'access_type': 'offline',
      'prompt': 'consent',
      'include_granted_scopes': 'true',
      'login_hint': ?expectEmail,
    });
    final code = Completer<String>();
    server.listen((req) async {
      final q = req.uri.queryParameters;
      if (req.method != 'GET' || req.uri.path != '/' || q['state'] == null) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      final ok = q['state'] == state && q['code'] != null && q['error'] == null;
      req.response.headers.contentType = ContentType.html;
      req.response.headers.set('Cache-Control', 'no-store');
      req.response.write(_page(ok
          ? 'HomeOps is signed in to Google. You can close this tab and go back to HomeOps.'
          : 'Sign-in did not finish (${_html(q['error'] ?? 'unexpected answer')}). Go back to HomeOps and try again.'));
      await req.response.close();
      if (code.isCompleted) return;
      if (q['state'] != state) {
        code.completeError(const GoogleAuthException('The sign-in answer did not match. Try again.'));
      } else if (q['error'] != null) {
        code.completeError(GoogleAuthException(
          q['error'] == 'access_denied' ? 'Sign-in was cancelled in the browser.' : 'Google sign-in failed: ${q['error']}.',
          cancelled: q['error'] == 'access_denied',
        ));
      } else {
        code.complete(q['code']!);
      }
    }, onError: (Object e) {
      if (!code.isCompleted) code.completeError(GoogleAuthException('Sign-in failed: $e'));
    }, onDone: () {
      if (!code.isCompleted) code.completeError(const GoogleAuthException('Sign-in was cancelled.', cancelled: true));
    });
    try {
      await onWaiting?.call(true);
      if (!await open(url)) throw const GoogleAuthException('The browser could not be opened for the Google sign-in.');
      final c = await code.future.timeout(timeout,
          onTimeout: () => throw const GoogleAuthException('Sign-in took too long. Try again.', cancelled: true));
      final tokens = await _post({
        'code': c,
        'client_id': config.clientId,
        'client_secret': config.clientSecret,
        'redirect_uri': redirect,
        'grant_type': 'authorization_code',
        'code_verifier': verifier,
      });
      final scope = '${tokens['scope'] ?? ''}';
      if (!scope.split(' ').contains(driveScope)) {
        throw const GoogleAuthException(
          'Google did not allow HomeOps to keep its data in your Drive. Sign in again and tick the box '
          '"See, create, and delete its own configuration data in your Google Drive".',
        );
      }
      final refresh = tokens['refresh_token'];
      if (refresh is! String || refresh.isEmpty) throw const GoogleAuthException('Google did not return a sign-in token. Try again.');
      final mail = _emailFromIdToken(tokens['id_token']) ?? 'Google account';
      if (expectEmail != null && mail.toLowerCase() != expectEmail.toLowerCase()) {
        throw GoogleAuthException('That was another Google account ($mail). Use $expectEmail, the account HomeOps syncs with.', cancelled: true);
      }
      await _secrets.write(refreshKey, refresh);
      await _secrets.write(emailKey, mail);
      await _secrets.write(scopesKey, scope);
      _remember(tokens);
      log.i('sync', 'Signed in to Google');
      return mail;
    } finally {
      _pending = null;
      await server.close(force: true);
      await onWaiting?.call(false);
    }
  }

  /// A valid access token (refreshed when needed).
  Future<String> accessToken({bool forceRefresh = false}) async {
    final t = _accessToken;
    if (!forceRefresh && t != null && _expires != null && DateTime.now().isBefore(_expires!)) return t;
    final web = webTokens;
    if (web != null) {
      try {
        final g = await web();
        _accessToken = g.token;
        _expires = g.expires.subtract(const Duration(seconds: 30));
        if (g.scopes.isNotEmpty) _webScopes = g.scopes;
        return g.token;
      } on WebSiteException catch (e) {
        throw GoogleAuthException(e.message, needsSignIn: e.needsSignIn || e.signedOut);
      }
    }
    final refresh = await _secrets.read(refreshKey);
    if (refresh == null || refresh.isEmpty) throw const GoogleAuthException('Not signed in to Google.', needsSignIn: true);
    try {
      final tokens = await _post({
        'refresh_token': refresh,
        'client_id': config.clientId,
        'client_secret': config.clientSecret,
        'grant_type': 'refresh_token',
      });
      _remember(tokens);
      final scope = tokens['scope'];
      if (scope is String && scope.isNotEmpty) await _secrets.write(scopesKey, scope);
      return _accessToken!;
    } on GoogleAuthException catch (e) {
      if (e.needsSignIn) {
        await _forget();
        throw const GoogleAuthException(
          'Google asks you to sign in again. While the HomeOps Google project is in "testing" mode, '
          'Google ends the sign-in after 7 days.',
          needsSignIn: true,
        );
      }
      rethrow;
    }
  }

  Future<void> signOut() async {
    if (_web) {
      _accessToken = null;
      _expires = null;
      return;
    }
    final refresh = await _secrets.read(refreshKey);
    if (refresh != null) {
      try {
        await _client.post(config.revokeEndpoint, body: {'token': refresh}).timeout(const Duration(seconds: 15));
      } catch (_) {}
    }
    await _forget();
  }

  Future<void> _forget() async {
    _accessToken = null;
    _expires = null;
    await _secrets.delete(refreshKey);
    await _secrets.delete(emailKey);
    await _secrets.delete(scopesKey);
  }

  void _remember(Map<String, Object?> tokens) {
    final at = tokens['access_token'];
    if (at is! String || at.isEmpty) throw const GoogleAuthException('Google did not return an access token.');
    _accessToken = at;
    final secs = tokens['expires_in'] is int ? tokens['expires_in'] as int : 3600;
    _expires = DateTime.now().add(Duration(seconds: math.max(60, secs - 120)));
  }

  Future<Map<String, Object?>> _post(Map<String, String> body) async {
    http.Response r;
    try {
      r = await _client.post(config.tokenEndpoint, body: body).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const GoogleAuthException('Google did not answer in time. Check the internet connection.');
    } catch (e) {
      throw GoogleAuthException('Google could not be reached: $e');
    }
    Map<String, Object?> j;
    try {
      j = (jsonDecode(r.body) as Map).cast<String, Object?>();
    } catch (_) {
      throw GoogleAuthException('Unexpected answer from Google (${r.statusCode}).');
    }
    if (r.statusCode != 200) {
      final err = '${j['error'] ?? r.statusCode}';
      throw GoogleAuthException('Google refused the sign-in ($err).', needsSignIn: err == 'invalid_grant' || err == 'unauthorized_client');
    }
    return j;
  }

  static String? _emailFromIdToken(Object? idToken) {
    if (idToken is! String) return null;
    final parts = idToken.split('.');
    if (parts.length < 2) return null;
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final e = payload is Map ? payload['email'] : null;
      return e is String && e.contains('@') ? e : null;
    } catch (_) {
      return null;
    }
  }

  static String _randomString(int n) {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    return List.generate(n, (_) => chars[_random.nextInt(chars.length)]).join();
  }

  static String _html(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  static String _page(String message) => '<!doctype html><html><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1"><title>HomeOps</title>'
      '<style>body{background:#08090b;color:#e8eaee;font-family:sans-serif;display:flex;align-items:center;'
      'justify-content:center;height:100vh;margin:0}div{max-width:420px;padding:24px;border:1px solid #2fe08a;'
      'border-radius:10px;background:#0e1014}h1{font-size:20px;color:#4dff5c}</style></head><body><div>'
      '<h1>HomeOps</h1><p>${_html(message)}</p></div></body></html>';
}
