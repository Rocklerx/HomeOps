import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_log.dart';
import '../../models/server.dart';
import '../app_services.dart';
import '../home/home_service.dart';
import '../music/subsonic.dart';
import '../sync/google_auth.dart';
import '../sync/sync_service.dart';

/// HomeOps Web as this app sees it (1.7.0).
@immutable
class WebLinkState {
  const WebLinkState({this.serverId, this.busy = false, this.message, this.error, this.sentAt});

  /// The server that runs the website (C1), null when not connected.
  final String? serverId;
  final bool busy;

  /// What happened last (for the owner).
  final String? message;
  final String? error;

  /// When the website's settings were last sent.
  final DateTime? sentAt;

  bool get connected => serverId != null;
}

/// Connects HomeOps Web (1.7.0, owner: "if it compulsaryly have to run a
/// core/basement on any of one device then make it run in C1").
///
/// The website on C1 (lib/web_core) knows nothing by itself. This app sends
/// it, over its own SSH connection to that server, one settings file
/// (~/.homeops-web/config.json, mode 600): the admin's sign-in (the PBKDF2
/// hash, never the password), the sync's data key and this device's Google
/// sign-in (the website hands the browser only short-lived tokens), and
/// the only addresses the website may reach (the servers, Home Assistant,
/// Navidrome). When those change here, the file is sent again by itself.
class WebLinkService {
  WebLinkService({required AppServices services}) : _s = services;

  final AppServices _s;

  /// This device (local settings): the server that runs the website, the
  /// website's own device in the sync, what was sent last.
  static const serverKey = 'web.server';
  static const deviceKey = 'web.deviceId';
  static const sentKey = 'web.sentHash';
  static const sentAtKey = 'web.sentAt';

  /// The website's folder on the server (in the home of the SSH user).
  static const folder = '.homeops-web';
  static const port = 47900;

  final ValueNotifier<WebLinkState> state = ValueNotifier(const WebLinkState());
  StreamSubscription<String>? _changes;
  Timer? _soon;
  bool _disposed = false;

  String? _local(String k) {
    final v = _s.settingsRepo.all()[k];
    return v == null || v.isEmpty ? null : v;
  }

  ServerConfig? get server {
    final id = state.value.serverId;
    return id == null ? null : _s.servers.get(id);
  }

  void start() {
    final id = _local(serverKey);
    state.value = WebLinkState(serverId: id != null && _s.servers.get(id) != null ? id : null, sentAt: DateTime.tryParse(_local(sentAtKey) ?? ''));
    if (_s.inBrowser) return;
    // Servers, Home Assistant / Navidrome addresses, the admin's password
    // or the sync key changed: the website gets them again.
    _changes = _s.db.changes.where((t) => t == 'servers' || t == 'shared_settings' || t == 'secrets').listen((_) {
      if (state.value.serverId == null) return;
      _soon?.cancel();
      _soon = Timer(const Duration(seconds: 20), () => unawaited(refresh()));
    });
  }

  /// What the website needs, as JSON; or why it cannot be made.
  Future<(String?, String?)> build() async {
    final login = _s.users.read().login;
    if (login == null) {
      return (null, 'Set up the admin sign-in first (Settings > Users): the website asks for its user name and password.');
    }
    final cfg = _s.googleConfig;
    final refresh = await _s.secrets.read(GoogleAuth.refreshKey);
    final key = await _s.secrets.read(SyncService.dataKeyName);
    if (cfg == null || refresh == null || refresh.isEmpty || key == null) {
      return (null, 'Turn on sync on this device first (Settings > Accounts > Sync): the website gets your data from it.');
    }
    var dev = _local(deviceKey);
    if (dev == null) {
      dev = 'web-${const Uuid().v4()}';
      _s.settingsRepo.set(deviceKey, dev);
    }
    final tcp = <String>{};
    for (final sv in _s.servers.all()) {
      for (final a in [sv.host, ...sv.alternateAddresses]) {
        final h = a.trim();
        if (h.isNotEmpty) tcp.add('${h.contains(':') && !h.startsWith('[') ? '[$h]' : h}:${sv.port}');
      }
    }
    final origins = <String>{};
    for (final u in [HomeService.parseAddress(_s.home.homeUrl), HomeService.parseAddress(_s.home.tailscaleUrl), SubsonicClient.parseAddress(_s.music.address)]) {
      if (u != null && u.host.isNotEmpty) origins.add('${u.scheme}://${u.host}:${u.port}');
    }
    final j = {
      'admin': login.toJson(),
      'google': {
        'clientId': cfg.clientId,
        'clientSecret': cfg.clientSecret,
        'refreshToken': refresh,
        'email': await _s.secrets.read(GoogleAuth.emailKey) ?? '',
        'scopes': await _s.secrets.read(GoogleAuth.scopesKey) ?? '',
      },
      'sync': {'key': key, 'deviceId': dev, 'deviceName': 'HomeOps Web'},
      'allow': {'tcp': (tcp.toList()..sort()), 'http': (origins.toList()..sort())},
    };
    return (const JsonEncoder.withIndent('  ').convert(j), null);
  }

  static String _hash(String s) => sha256.convert(utf8.encode(s)).toString();

  /// Sends the website its settings on [target] (C1). Null when it worked.
  Future<String?> connect(ServerConfig target) async {
    if (_s.inBrowser) return 'Connect the website from the HomeOps app (Windows, Android or iPhone).';
    state.value = WebLinkState(serverId: state.value.serverId, busy: true, sentAt: state.value.sentAt);
    final (json, why) = await build();
    if (json == null) {
      state.value = WebLinkState(serverId: state.value.serverId, error: why, sentAt: state.value.sentAt);
      return why;
    }
    try {
      await _send(target, json);
    } catch (e) {
      final msg = 'The settings could not be sent to ${target.name}: $e';
      state.value = WebLinkState(serverId: state.value.serverId, error: msg, sentAt: state.value.sentAt);
      return msg;
    }
    _s.settingsRepo.set(serverKey, target.id);
    final running = await check(target);
    state.value = WebLinkState(
      serverId: target.id,
      sentAt: DateTime.now(),
      message: running == null ? 'Connected: ${target.name} has the settings and the website answers.' : 'The settings are on ${target.name}. $running',
    );
    log.i('web', 'HomeOps Web settings sent');
    return null;
  }

  /// Sends them again when something the website needs changed.
  Future<void> refresh() async {
    final t = server;
    if (t == null || _disposed || state.value.busy) return;
    final (json, _) = await build();
    if (json == null || _hash(json) == _local(sentKey)) return;
    try {
      await _send(t, json);
      state.value = WebLinkState(serverId: t.id, sentAt: DateTime.now(), message: 'The website\'s settings were updated.');
    } catch (e) {
      log.d('web', 'Website settings not updated: $e');
    }
  }

  Future<void> _send(ServerConfig target, String json) async {
    // umask 077: the file (and the folder) only for the SSH user; the JSON
    // goes on stdin, never on a command line.
    final r = await _s.connections.of(target).run(
          'umask 077 && mkdir -p "\$HOME/$folder" && cat > "\$HOME/$folder/config.json.part" && '
          'chmod 600 "\$HOME/$folder/config.json.part" && mv -f "\$HOME/$folder/config.json.part" "\$HOME/$folder/config.json" && echo HOMEOPS_WEB_OK',
          input: json,
          timeout: const Duration(seconds: 40),
        );
    if (!r.stdout.contains('HOMEOPS_WEB_OK')) {
      throw r.stderr.trim().isEmpty ? 'the server did not confirm' : r.stderr.trim();
    }
    _s.settingsRepo.set(sentKey, _hash(json));
    _s.settingsRepo.set(sentAtKey, DateTime.now().toIso8601String());
  }

  /// Whether the website answers on [target] (null: yes, else why not).
  Future<String?> check(ServerConfig target) async {
    try {
      final r = await _s.connections.of(target).run(
            'curl -s -o /dev/null -m 5 -w "%{http_code}" http://127.0.0.1:$port/login 2>/dev/null || echo none',
            timeout: const Duration(seconds: 20),
          );
      final code = r.stdout.trim();
      if (code == '200') return null;
      return code == 'none' || code == '000'
          ? 'The website does not answer on ${target.name} yet (its program is not running).'
          : 'The website answered $code.';
    } catch (e) {
      return 'Could not check the website ($e).';
    }
  }

  /// Takes the settings off the server: nobody can sign in to the website
  /// any more (it keeps running, empty).
  Future<String?> disconnect() async {
    final t = server;
    if (t != null) {
      try {
        await _s.connections.of(t).run('rm -f "\$HOME/$folder/config.json"', timeout: const Duration(seconds: 20));
      } catch (e) {
        return 'The settings could not be removed from ${t.name}: $e';
      }
    }
    _s.settingsRepo.set(serverKey, '');
    _s.settingsRepo.set(sentKey, '');
    state.value = const WebLinkState(message: 'Disconnected: nobody can sign in to the website now.');
    return null;
  }

  void dispose() {
    _disposed = true;
    _soon?.cancel();
    unawaited(_changes?.cancel());
    state.dispose();
  }
}
