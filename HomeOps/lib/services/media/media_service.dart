import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_log.dart';
import '../../models/activity.dart';
import '../../models/remote_file.dart';
import '../../models/server.dart';
import '../activity_log.dart';
import '../files/sftp_service.dart';
import 'media_stream.dart';

/// File types HomeOps offers to play.
abstract final class MediaTypes {
  static const Map<String, String> _video = {
    'mp4': 'video/mp4',
    'm4v': 'video/x-m4v',
    'mkv': 'video/x-matroska',
    'webm': 'video/webm',
    'avi': 'video/x-msvideo',
    'mov': 'video/quicktime',
    'wmv': 'video/x-ms-wmv',
    'flv': 'video/x-flv',
    'ts': 'video/mp2t',
    'm2ts': 'video/mp2t',
    'mts': 'video/mp2t',
    'mpg': 'video/mpeg',
    'mpeg': 'video/mpeg',
    '3gp': 'video/3gpp',
    'ogv': 'video/ogg',
  };
  static const Map<String, String> _audio = {
    'mp3': 'audio/mpeg',
    'flac': 'audio/flac',
    'm4a': 'audio/mp4',
    'm4b': 'audio/mp4',
    'aac': 'audio/aac',
    'ogg': 'audio/ogg',
    'oga': 'audio/ogg',
    'opus': 'audio/opus',
    'wav': 'audio/wav',
    'wma': 'audio/x-ms-wma',
    'aiff': 'audio/aiff',
    'aif': 'audio/aiff',
  };

  static String _ext(String name) {
    final i = name.lastIndexOf('.');
    return i < 0 ? '' : name.substring(i + 1).toLowerCase();
  }

  static String? mimeFor(String name) => _video[_ext(name)] ?? _audio[_ext(name)];
  static bool isMedia(String name) => mimeFor(name) != null;
  static bool isVideo(String name) => _video.containsKey(_ext(name));
}

/// Reads a remote file over the server's existing SFTP session. Every read
/// opens its own file handle, so a player can use several connections.
class SftpMediaSource implements MediaSource {
  SftpMediaSource({required this.files, required this.server, required this.path, required this.size, required this.mimeType})
      : name = RemotePath.basename(path);

  final SftpService files;
  final ServerConfig server;
  final String path;
  @override
  final String name;
  @override
  final int size;
  @override
  final String mimeType;

  @override
  Stream<Uint8List> read(int start, int length) async* {
    final sftp = await files.client(server);
    final f = await sftp.open(path);
    try {
      yield* f.read(offset: start, length: length, chunkSize: 64 * 1024, maxPendingRequests: 32);
    } finally {
      unawaited(f.close().catchError((Object _) {}));
    }
  }
}

enum PlayerResult { vlc, chooser, defaultApp, failed }

/// Opens a stream link in VLC or another player app.
class MediaPlayerLauncher {
  static const _channel = MethodChannel('homeops/media');

  /// Called (Android) when the user taps Stop in the streaming notification.
  void Function()? onStopRequested;
  bool _handlerSet = false;

  void _ensureHandler() {
    if (_handlerSet || kIsWeb || !Platform.isAndroid) return;
    _handlerSet = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'stopRequested') onStopRequested?.call();
      return null;
    });
  }

  Future<PlayerResult> open(Uri url, {required String title, required String mimeType}) async {
    // HomeOps Web: no player app to hand a stream to.
    if (kIsWeb) return PlayerResult.failed;
    if (Platform.isAndroid) {
      _ensureHandler();
      final r = await _channel.invokeMethod<String>('open', {'url': '$url', 'mime': mimeType, 'title': title});
      return switch (r) {
        'vlc' => PlayerResult.vlc,
        'chooser' => PlayerResult.chooser,
        _ => PlayerResult.failed,
      };
    }
    if (Platform.isWindows) {
      final vlc = await findVlcOnWindows();
      if (vlc != null) {
        await Process.start(vlc, ['--meta-title=$title', '$url'], mode: ProcessStartMode.detached);
        return PlayerResult.vlc;
      }
      // No VLC: a playlist file opens in the default player (Media Player).
      final dir = Directory(p.join(Directory.systemTemp.path, 'HomeOps'));
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, 'HomeOps stream.m3u8'));
      await file.writeAsString('#EXTM3U\n#EXTINF:-1,${title.replaceAll('\n', ' ')}\n$url\n', flush: true);
      final ok = await launchUrl(Uri.file(file.path));
      return ok ? PlayerResult.defaultApp : PlayerResult.failed;
    }
    final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    return ok ? PlayerResult.defaultApp : PlayerResult.failed;
  }

  /// Keeps HomeOps running while another app plays (Android foreground
  /// service with a "Stop" notification).
  Future<void> setStreaming(bool on, {String? title}) =>
      on ? hold('stream', headline: 'HomeOps is streaming', text: title ?? 'a file') : release('stream');

  final Map<String, (String, String)> _holds = {};

  /// Keeps HomeOps awake in the background for [reason] (streaming, waiting
  /// for the Google sign-in in the browser) until [release]. Android only.
  Future<void> hold(String reason, {required String headline, required String text}) async {
    _holds[reason] = (headline, text);
    await _apply();
  }

  Future<void> release(String reason) async {
    if (_holds.remove(reason) != null) await _apply();
  }

  Future<void> _apply() async {
    if (kIsWeb || !Platform.isAndroid) return;
    _ensureHandler();
    try {
      if (_holds.isEmpty) {
        await _channel.invokeMethod<void>('stopService');
      } else {
        final (headline, text) = _holds.values.last;
        await _channel.invokeMethod<void>('startService', {'headline': headline, 'title': text});
      }
    } catch (e) {
      log.w('media', 'Foreground service update failed', e);
    }
  }

  /// VLC's install location from the usual folders or the registry.
  static Future<String?> findVlcOnWindows() async {
    final env = Platform.environment;
    final candidates = [
      for (final k in ['ProgramFiles', 'ProgramW6432', 'ProgramFiles(x86)', 'LOCALAPPDATA'])
        if (env[k] != null) p.join(env[k]!, k == 'LOCALAPPDATA' ? p.join('Programs', 'VideoLAN', 'VLC') : p.join('VideoLAN', 'VLC'), 'vlc.exe'),
    ];
    for (final c in candidates) {
      if (await File(c).exists()) return c;
    }
    for (final key in [r'HKLM\SOFTWARE\VideoLAN\VLC', r'HKLM\SOFTWARE\WOW6432Node\VideoLAN\VLC', r'HKCU\SOFTWARE\VideoLAN\VLC']) {
      try {
        final r = await Process.run('reg', ['query', key, '/ve']);
        if (r.exitCode != 0) continue;
        final m = RegExp(r'REG_SZ\s+(.+vlc\.exe)\s*$', multiLine: true, caseSensitive: false).firstMatch('${r.stdout}');
        final path = m?.group(1)?.trim();
        if (path != null && await File(path).exists()) return path;
      } catch (_) {}
    }
    return null;
  }
}

/// "Play in VLC": offers a remote file to a player on this device.
class MediaService {
  MediaService({required SftpService files, required ActivityLog activity, MediaStreamServer? server, MediaPlayerLauncher? launcher})
      : _files = files,
        _activity = activity,
        server = server ?? MediaStreamServer(),
        launcher = launcher ?? MediaPlayerLauncher() {
    this.launcher.onStopRequested = () => unawaited(stopAll());
    this.server.sessions.addListener(_sessionsChanged);
  }

  final SftpService _files;
  final ActivityLog _activity;
  final MediaStreamServer server;
  final MediaPlayerLauncher launcher;
  bool _foreground = false;

  void _sessionsChanged() {
    final list = server.sessions.value;
    if (list.isNotEmpty && !_foreground) {
      _foreground = true;
      unawaited(launcher.setStreaming(true, title: list.last.label));
    } else if (list.isEmpty && _foreground) {
      _foreground = false;
      unawaited(launcher.setStreaming(false));
    }
  }

  /// Streams [entry] of [server] to a player. Returns what was opened.
  Future<PlayerResult> play(ServerConfig serverConfig, RemoteEntry entry) async {
    final mime = MediaTypes.mimeFor(entry.name) ?? 'application/octet-stream';
    final st = await _files.stat(serverConfig, entry.path, followLinks: true);
    final size = st.size ?? 0;
    if (size <= 0) throw const RemoteFileException('The file is empty or its size is unknown.');
    final source = SftpMediaSource(files: _files, server: serverConfig, path: entry.path, size: size, mimeType: mime);
    final session = await server.open(source, label: '${entry.name} on ${serverConfig.name}');
    final result = await launcher.open(session.url, title: entry.name, mimeType: mime);
    _activity.record(
      category: ActivityCategory.file,
      action: 'Opened in player',
      outcome: result == PlayerResult.failed ? ActivityOutcome.failure : ActivityOutcome.success,
      server: serverConfig,
      target: entry.path,
      message: switch (result) {
        PlayerResult.vlc => 'Streaming to VLC',
        PlayerResult.chooser => 'Streaming to the chosen player',
        PlayerResult.defaultApp => 'Streaming to the default player',
        PlayerResult.failed => 'No player could be opened',
      },
    );
    if (result == PlayerResult.failed) server.stop(session.token);
    return result;
  }

  void stop(String token) => server.stop(token);

  Future<void> stopAll() => server.stopAll();

  Future<void> dispose() async {
    server.sessions.removeListener(_sessionsChanged);
    await server.stopAll();
    if (_foreground) await launcher.setStreaming(false);
  }
}
