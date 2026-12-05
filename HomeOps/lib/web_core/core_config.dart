import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The settings of the HomeOps Web core (1.7.0), written by the HomeOps app
/// ("Settings > Accounts > HomeOps Web > Connect") over its own SSH
/// connection to the server, file mode 600. Without a valid file nothing is
/// served but the sign-in page, and every sign-in fails (fail-closed).
class CoreConfig {
  const CoreConfig({this.admin, this.google, this.sync, this.tcp = const {}, this.http = const {}});

  /// The HomeOps admin's sign-in (the same PBKDF2 hash the app keeps).
  final AdminCreds? admin;

  /// Google sign-in of the device that connected the website: the browser
  /// gets short-lived access tokens for the sync (Drive appdata) and the
  /// Calendar, never this refresh token.
  final GoogleCreds? google;

  /// The sync's data key and the website's device in the sync.
  final SyncCreds? sync;

  /// "host:port" the SSH relay may open (the app's servers).
  final Set<String> tcp;

  /// Origins ("http://host:port") the proxy may reach (Home Assistant,
  /// Navidrome).
  final Set<String> http;

  bool get ready => admin != null && sync != null;

  static CoreConfig parse(String text) {
    final j = jsonDecode(text);
    if (j is! Map) throw const FormatException('The settings are not a JSON object.');
    final allow = j['allow'] is Map ? j['allow'] as Map : const {};
    return CoreConfig(
      admin: AdminCreds.fromJson(j['admin']),
      google: GoogleCreds.fromJson(j['google']),
      sync: SyncCreds.fromJson(j['sync']),
      tcp: {
        for (final t in (allow['tcp'] is List ? allow['tcp'] as List : const []))
          if (normalTcp('$t') != null) normalTcp('$t')!,
      },
      http: {
        for (final o in (allow['http'] is List ? allow['http'] as List : const []))
          if (normalOrigin('$o') != null) normalOrigin('$o')!,
      },
    );
  }

  /// "host:port" in lower case, or null.
  static String? normalTcp(String s) {
    final i = s.lastIndexOf(':');
    if (i <= 0) return null;
    var host = s.substring(0, i).trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) host = host.substring(1, host.length - 1);
    final port = int.tryParse(s.substring(i + 1).trim());
    if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
    return '$host:$port';
  }

  /// "http://host:port" (the port always written), or null.
  static String? normalOrigin(String s) {
    final u = Uri.tryParse(s.trim());
    if (u == null || (u.scheme != 'http' && u.scheme != 'https') || u.host.isEmpty) return null;
    return '${u.scheme}://${u.host.toLowerCase()}:${u.port}';
  }
}

class AdminCreds {
  const AdminCreds({required this.user, required this.salt, required this.hash, required this.iterations});
  final String user;
  final Uint8List salt;
  final Uint8List hash;
  final int iterations;

  static AdminCreds? fromJson(Object? j) {
    if (j is! Map || j['user'] is! String || j['salt'] is! String || j['hash'] is! String) return null;
    try {
      final n = j['n'] is int ? j['n'] as int : 60000;
      final hash = base64Decode(j['hash'] as String);
      final salt = base64Decode(j['salt'] as String);
      if (n < 10000 || hash.length < 16 || salt.length < 8 || (j['user'] as String).trim().isEmpty) return null;
      return AdminCreds(user: (j['user'] as String).trim(), salt: salt, hash: hash, iterations: n);
    } catch (_) {
      return null;
    }
  }

  /// The same check as the app's AdminLogin: the user name in any case,
  /// the password by PBKDF2-HMAC-SHA256, compared in constant time.
  bool check(String user, String password) {
    var diff = user.trim().toLowerCase() == this.user.toLowerCase() ? 0 : 1;
    final h = pbkdf2Sha256(utf8.encode(password), salt, iterations, hash.length);
    for (var i = 0; i < h.length; i++) {
      diff |= h[i] ^ hash[i];
    }
    return diff == 0;
  }

  /// Changes when the admin's sign-in changes (sessions end then).
  String get fingerprint => sha256.convert([...utf8.encode(user.toLowerCase()), ...salt, ...hash]).toString();
}

class GoogleCreds {
  const GoogleCreds({required this.clientId, required this.clientSecret, required this.refreshToken, this.email = '', this.scopes = ''});
  final String clientId;
  final String clientSecret;
  final String refreshToken;
  final String email;
  final String scopes;

  static GoogleCreds? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['clientId'], secret = j['clientSecret'], refresh = j['refreshToken'];
    if (id is! String || secret is! String || refresh is! String || id.isEmpty || refresh.isEmpty) return null;
    return GoogleCreds(
      clientId: id,
      clientSecret: secret,
      refreshToken: refresh,
      email: j['email'] is String ? j['email'] as String : '',
      scopes: j['scopes'] is String ? j['scopes'] as String : '',
    );
  }
}

class SyncCreds {
  const SyncCreds({required this.key, required this.deviceId, this.deviceName = 'HomeOps Web'});

  /// The sync's data key (base64, 32 bytes).
  final String key;
  final String deviceId;
  final String deviceName;

  static SyncCreds? fromJson(Object? j) {
    if (j is! Map || j['key'] is! String || j['deviceId'] is! String) return null;
    try {
      if (base64Decode(j['key'] as String).length != 32) return null;
    } catch (_) {
      return null;
    }
    final id = j['deviceId'] as String;
    if (!RegExp(r'^[A-Za-z0-9-]{8,64}$').hasMatch(id)) return null;
    return SyncCreds(key: j['key'] as String, deviceId: id, deviceName: j['deviceName'] is String ? j['deviceName'] as String : 'HomeOps Web');
  }
}

/// PBKDF2-HMAC-SHA256 (RFC 8018).
Uint8List pbkdf2Sha256(List<int> password, List<int> salt, int iterations, int length) {
  final hmac = Hmac(sha256, password);
  final out = BytesBuilder(copy: false);
  for (var block = 1; out.length < length; block++) {
    var u = hmac.convert([...salt, (block >> 24) & 255, (block >> 16) & 255, (block >> 8) & 255, block & 255]).bytes;
    final t = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var k = 0; k < t.length; k++) {
        t[k] ^= u[k];
      }
    }
    out.add(t);
  }
  return Uint8List.sublistView(out.takeBytes(), 0, length);
}
