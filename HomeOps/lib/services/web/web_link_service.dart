import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:crypto/crypto.dart';
import 'package:dartssh2/dartssh2.dart' show SftpFileOpenMode;
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_log.dart';
import '../../models/server.dart';
import '../app_services.dart';
import '../home/home_service.dart';
import '../music/subsonic.dart';
import '../sync/google_auth.dart';
import '../sync/sync_service.dart';
import '../update/update_service.dart';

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

  // ---- 1.8.0: updating the website from a release ---------------------------

  /// The version this device last put on the server.
  static const versionKey = 'web.version';
  String? get siteVersion => _local(versionKey);

  /// The website's files in a release.
  static String coreAsset(String version) => 'HomeOps-Web-$version-core';
  static String siteAsset(String version) => 'HomeOps-Web-$version-site.tar.gz';
  static bool releaseHasSite(ReleaseInfo r) => r.assets.containsKey(coreAsset(r.version)) && r.assets.containsKey(siteAsset(r.version));

  /// Runs on the server (sh, from stdin), in the order of the 1.7.0 set-up
  /// (docs/BUILDING.md): checks the files against the checksums HomeOps
  /// sent; puts the new core in place with an EMPTY site and restarts it;
  /// asks the website as an anonymous visitor ("empty" lines) and only when
  /// every answer is the sign-in gate's own refusal puts the new site in and
  /// asks again ("site" lines). Whenever an answer is not the gate's, the
  /// website is stopped before anything is reported (GATE_OPEN).
  @visibleForTesting
  static const updateScript = r'''
set -eu
umask 077
W="$HOME/.homeops-web"
cd "$W/incoming"
sha256sum -c SHA256SUMS.txt
rm -rf "$W/site.new" "$W/site.old"
mkdir -m 700 "$W/site.new"
tar -xzf homeops-web-site.tar.gz -C "$W/site.new"
test -f "$W/site.new/index.html"
test -f "$W/site.new/main.dart.js"
install -m 700 homeops-web-core "$W/bin/homeops-web-core.new"
mv -f "$W/bin/homeops-web-core.new" "$W/bin/homeops-web-core"
rm -f homeops-web-core homeops-web-site.tar.gz SHA256SUMS.txt
mv "$W/site" "$W/site.old"
mkdir -m 700 "$W/site"
answer() {
  curl -s -m 10 -o /dev/null -D - "http://127.0.0.1:47900$1" | tr -d '\r' | grep -iE '^(HTTP/|location:|www-authenticate:)' | tr '\n' ' '
}
gate() {
  ok=1
  for p in / /main.dart.js /api/web/session /login; do
    a=$(answer "$p" || true)
    printf '%s %s -> %s\n' "$1" "$p" "$a"
    case "$p" in
      /) { printf '%s' "$a" | grep -qE '^HTTP/[^ ]+ 30[23] ' && printf '%s' "$a" | grep -qi 'location: /login'; } || ok=0 ;;
      /login) printf '%s' "$a" | grep -qE '^HTTP/[^ ]+ 200 ' || ok=0 ;;
      *) { printf '%s' "$a" | grep -qE '^HTTP/[^ ]+ 401 ' && printf '%s' "$a" | grep -qi 'www-authenticate: Session realm="HomeOps Web"'; } || ok=0 ;;
    esac
  done
  [ "$ok" = 1 ]
}
closed() {
  docker stop homeops-web >/dev/null 2>&1 || true
  echo "GATE_OPEN $1: HomeOps Web was stopped"
  exit 0
}
docker restart homeops-web >/dev/null
for i in 1 2 3 4 5 6 7 8 9 10; do
  sleep 2
  answer /login | grep -qE '^HTTP/[^ ]+ 200 ' && break
done
gate empty || closed empty
rmdir "$W/site"
mv "$W/site.new" "$W/site"
rm -rf "$W/site.old"
gate site || closed site
echo UPDATE_DONE
''';

  /// The gate's own refusal (core_server.dart `_denied`): a 401 with this
  /// header; anything else (a bare 401 included) is not proof of the gate.
  static const gateHeader = 'www-authenticate: Session realm="HomeOps Web"';

  /// The script's answers: null when the website runs and refused every
  /// anonymous visit with the gate's own answers, before and after the new
  /// site went in; else what is wrong. A text starting with "STOP" means the
  /// website must not stay up ([updateSite] stops it if the script did not).
  static String? siteCheck(String out) {
    String answer(String phase, String path) =>
        RegExp('^${RegExp.escape('$phase $path')} -> (.*)\$', multiLine: true).firstMatch(out)?.group(1)?.trim() ?? '';
    // The paths whose anonymous answer was not the gate's.
    List<String> notGate(String phase) {
      final root = answer(phase, '/');
      return [
        if (!RegExp(r'HTTP/\S+ 200').hasMatch(answer(phase, '/login'))) '/login',
        if (!RegExp(r'HTTP/\S+ 30[23]').hasMatch(root) || !root.toLowerCase().contains('location: /login')) '/',
        for (final p in ['/main.dart.js', '/api/web/session'])
          if (!RegExp(r'HTTP/\S+ 401').hasMatch(answer(phase, p)) || !answer(phase, p).toLowerCase().contains(gateHeader.toLowerCase())) p,
      ];
    }

    final opened = RegExp(r'^GATE_OPEN (\w+)', multiLine: true).firstMatch(out);
    if (opened != null) {
      final phase = opened.group(1)!;
      final silent = ['/', '/main.dart.js', '/api/web/session', '/login'].every((p) => answer(phase, p).isEmpty);
      if (silent) return 'HomeOps Web did not start on the server after the update, so it was stopped there. Nothing of it is reachable now.';
      return 'STOP: the new website did not refuse visitors who are not signed in (${notGate(phase).join(', ')}), so it was stopped on the server'
          '${phase == 'empty' ? ' before its pages went in' : ''}. Nothing of it is reachable now.';
    }
    if (!out.contains('UPDATE_DONE')) return 'The update on the server did not finish.';
    for (final phase in ['empty', 'site']) {
      final which = notGate(phase);
      if (which.isNotEmpty) return 'STOP: the website does not refuse visitors who are not signed in (${which.join(', ')}).';
    }
    return null;
  }

  /// 1.8.0 (plan: "Website on C1: one tap in the app updates it"): puts the
  /// website of release [r] on the server: its core and its site, each
  /// checked against the release's signed checksums
  /// ([UpdateService.fetchVerified]); the server checks them again, swaps
  /// them in and restarts the core; then the website must answer and still
  /// refuse anyone not signed in. Null when it worked, else what to tell.
  Future<String?> updateSite(ReleaseInfo r, UpdateService updates) async {
    if (_s.inBrowser) return 'Update HomeOps Web from the HomeOps app (Windows, Android or iPhone).';
    final t = server;
    if (t == null) return 'HomeOps Web is not connected from this device.';
    if (!releaseHasSite(r)) return 'HomeOps ${r.version} has no website files.';
    if (state.value.busy) return 'HomeOps Web is busy.';
    void busy(String m) => state.value = WebLinkState(serverId: t.id, busy: true, sentAt: state.value.sentAt, message: m);
    String? problem;
    try {
      busy('Downloading the website ${r.version}…');
      final core = await updates.fetchVerified(r, coreAsset(r.version));
      final site = await updates.fetchVerified(r, siteAsset(r.version));
      busy('Copying it to ${t.name}…');
      final conn = _s.connections.of(t);
      final mk = await conn.run('umask 077 && mkdir -p "\$HOME/$folder/incoming" "\$HOME/$folder/bin" && echo HOMEOPS_WEB_OK', timeout: const Duration(seconds: 30));
      if (!mk.stdout.contains('HOMEOPS_WEB_OK')) throw 'the folder on ${t.name} could not be made (${mk.stderr.trim()})';
      final sftp = await _s.files.client(t);
      final home = await sftp.absolute('.');
      for (final (local, name) in [(core, 'homeops-web-core'), (site, 'homeops-web-site.tar.gz')]) {
        final f = await sftp.open('$home/$folder/incoming/$name', mode: SftpFileOpenMode.create | SftpFileOpenMode.truncate | SftpFileOpenMode.write);
        try {
          await f.write(local.openRead().map((c) => c is Uint8List ? c : Uint8List.fromList(c))).done;
        } finally {
          await f.close();
        }
      }
      final sums = '${await _sha256(core)}  homeops-web-core\n${await _sha256(site)}  homeops-web-site.tar.gz\n';
      final put = await conn.run('cat > "\$HOME/$folder/incoming/SHA256SUMS.txt" && echo HOMEOPS_WEB_OK', input: sums, timeout: const Duration(seconds: 30));
      if (!put.stdout.contains('HOMEOPS_WEB_OK')) throw 'the checksums could not be written (${put.stderr.trim()})';
      busy('Updating the website on ${t.name}…');
      // (No CR: a Windows checkout may give this file CRLF line ends.)
      final up = await conn.run('sh -s', input: updateScript.replaceAll('\r', ''), timeout: const Duration(minutes: 4));
      problem = siteCheck(up.stdout);
      if (problem == null) {
        _s.settingsRepo.set(versionKey, r.version);
        log.i('web', 'HomeOps Web updated to ${r.version}');
      } else {
        log.w('web', 'HomeOps Web update: $problem | ${up.stderr.trim()}');
        if (problem.startsWith('STOP') && !up.stdout.contains('GATE_OPEN')) {
          // The script let it run, this check did not: stopped from here.
          final stop = await conn.run('docker stop homeops-web >/dev/null && echo HOMEOPS_WEB_STOPPED', timeout: const Duration(seconds: 60));
          problem = stop.stdout.contains('HOMEOPS_WEB_STOPPED')
              ? '$problem It was stopped on the server.'
              : '$problem It could not be stopped from here: on the server run "docker stop homeops-web".';
        }
        if (!up.stdout.contains('UPDATE_DONE') && !up.stdout.contains('GATE_OPEN') && up.stderr.trim().isNotEmpty) problem = '$problem (${up.stderr.trim().split('\n').last})';
      }
    } catch (e) {
      problem = 'HomeOps Web was not updated: ${e is UpdateException ? e.message : e}';
      log.w('web', problem);
    }
    if (_disposed) return problem;
    state.value = WebLinkState(
      serverId: t.id,
      sentAt: state.value.sentAt,
      message: problem == null ? 'HomeOps Web on ${t.name} now runs ${r.version}.' : null,
      error: problem,
    );
    return problem;
  }

  static Future<String> _sha256(File f) async => (await sha256.bind(f.openRead()).first).toString();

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
