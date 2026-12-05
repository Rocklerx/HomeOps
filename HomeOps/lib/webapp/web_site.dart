import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

/// HomeOps Web (1.7.0): the app in a browser, served by the core on C1
/// (lib/web_core). Only set in the browser.
class WebSite {
  WebSite(this.origin, {http.Client? client, WebSocketChannel Function(Uri url)? sockets})
      : _client = client ?? http.Client(),
        openSocket = sockets ?? WebSocketChannel.connect;

  /// https://c1.example.ts.net (where the page came from).
  final Uri origin;
  final http.Client _client;

  /// Opens a WebSocket to the core (the browser adds the session cookie;
  /// tests give one that does).
  final WebSocketChannel Function(Uri url) openSocket;

  /// Set at the start in the browser; null in the apps.
  static WebSite? current;

  /// Home Assistant and Navidrome answer plain http on the home network: the
  /// browser reaches them through the core. [target] keeps its path.
  Uri viaHttp(Uri target) => origin.replace(path: '/api/http/${_enc(target)}${target.path.isEmpty ? '/' : target.path}', query: target.hasQuery ? target.query : null);

  /// The same for a WebSocket (ws://host:8123/api/websocket).
  Uri viaWs(Uri target) {
    final asHttp = target.replace(scheme: target.scheme == 'wss' ? 'https' : 'http');
    return origin.replace(
      scheme: origin.scheme == 'https' ? 'wss' : 'ws',
      path: '/api/ws/${_enc(asHttp)}${target.path.isEmpty ? '/' : target.path}',
      query: target.hasQuery ? target.query : null,
    );
  }

  /// The SSH relay to [host]:[port].
  Uri relay(String host, int port) => origin.replace(scheme: origin.scheme == 'https' ? 'wss' : 'ws', path: '/api/relay', queryParameters: {'host': host, 'port': '$port'});

  static String _enc(Uri target) => base64Url.encode(utf8.encode('${target.scheme}://${target.host}:${target.port}')).replaceAll('=', '');

  /// Who signed in and the sync's key; null when the session has ended.
  Future<WebSession?> session() async {
    final r = await _client.get(origin.replace(path: '/api/web/session')).timeout(const Duration(seconds: 20));
    if (r.statusCode == 401) return null;
    if (r.statusCode != 200) throw WebSiteException('The website answered ${r.statusCode}.');
    final j = jsonDecode(r.body);
    if (j is! Map) throw const WebSiteException('Unexpected answer from the website.');
    return WebSession.fromJson(j.cast<String, Object?>());
  }

  /// A short-lived Google access token (the core keeps the sign-in).
  Future<WebGoogleToken> googleToken() async {
    final r = await _client.post(origin.replace(path: '/api/web/google-token')).timeout(const Duration(seconds: 40));
    Object? j;
    try {
      j = jsonDecode(r.body);
    } catch (_) {}
    if (r.statusCode == 401) throw const WebSiteException('Signed out of HomeOps Web. Reload the page.', signedOut: true);
    if (r.statusCode != 200 || j is! Map || j['access_token'] is! String) {
      final msg = j is Map && j['error'] is String ? j['error']! as String : 'The website answered ${r.statusCode}.';
      throw WebSiteException(msg, needsSignIn: j is Map && j['needsSignIn'] == true);
    }
    return WebGoogleToken(
      token: j['access_token']! as String,
      expires: DateTime.now().add(Duration(seconds: j['expires_in'] is int ? j['expires_in']! as int : 300)),
      scopes: j['scope'] is String ? j['scope']! as String : '',
    );
  }

  /// Ends the website session (then the sign-in page).
  Future<void> signOut() async {
    try {
      await _client.post(origin.replace(path: '/logout')).timeout(const Duration(seconds: 10));
    } catch (_) {}
  }
}

class WebSession {
  const WebSession({required this.user, required this.key, required this.deviceId, required this.deviceName, this.email, this.scopes = '', this.tcp = const {}, this.origins = const {}});

  final String user;

  /// The sync's data key (base64).
  final String key;
  final String deviceId;
  final String deviceName;
  final String? email;
  final String scopes;

  /// Where the website may connect ("host:port", "http://host:port").
  final Set<String> tcp;
  final Set<String> origins;

  static WebSession fromJson(Map<String, Object?> j) {
    final g = j['google'] is Map ? (j['google']! as Map).cast<String, Object?>() : null;
    return WebSession(
      user: '${j['user'] ?? ''}',
      key: '${j['key'] ?? ''}',
      deviceId: '${j['deviceId'] ?? ''}',
      deviceName: '${j['deviceName'] ?? 'HomeOps Web'}',
      email: g?['email'] is String ? g!['email']! as String : null,
      scopes: g?['scopes'] is String ? g!['scopes']! as String : '',
      tcp: {for (final t in (j['tcp'] is List ? j['tcp']! as List : const [])) '$t'},
      origins: {for (final t in (j['http'] is List ? j['http']! as List : const [])) '$t'},
    );
  }
}

class WebGoogleToken {
  const WebGoogleToken({required this.token, required this.expires, required this.scopes});
  final String token;
  final DateTime expires;
  final String scopes;
}

class WebSiteException implements Exception {
  const WebSiteException(this.message, {this.signedOut = false, this.needsSignIn = false});
  final String message;
  final bool signedOut;
  final bool needsSignIn;
  @override
  String toString() => message;
}
