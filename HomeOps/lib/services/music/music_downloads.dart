import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/app_log.dart';
import '../../data/repositories.dart';
import 'subsonic.dart';

/// How a song is saved.
enum DownloadQuality {
  /// The file as it is on the music server (a FLAC stays a FLAC).
  original('Original'),

  /// An MP3 copy the music server makes ([MusicDownloads.smallerKbps]).
  smaller('Smaller');

  const DownloadQuality(this.label);
  final String label;
}

/// A song saved on this device.
@immutable
class DownloadedSong {
  const DownloadedSong({required this.song, required this.file, required this.bytes, required this.quality, required this.savedAt, this.cover});

  final MusicSong song;

  /// The file's name in the downloads folder.
  final String file;
  final int bytes;
  final DownloadQuality quality;
  final DateTime savedAt;

  /// The cover picture's file name, when it was saved too.
  final String? cover;

  Map<String, Object?> toJson() => {
        ...song.toJson(),
        'file': file,
        'bytes': bytes,
        'quality': quality.name,
        'savedAt': savedAt.toUtc().toIso8601String(),
        'cover': ?cover,
      };

  static DownloadedSong? fromJson(Object? j) {
    final song = MusicSong.fromJson(j);
    if (song == null || j is! Map) return null;
    final file = j['file'], bytes = j['bytes'], cover = j['cover'];
    if (file is! String || !MusicDownloads.fileName.hasMatch(file) || bytes is! int || bytes < 0) return null;
    return DownloadedSong(
      song: song,
      file: file,
      bytes: bytes,
      quality: DownloadQuality.values.where((q) => q.name == j['quality']).firstOrNull ?? DownloadQuality.original,
      savedAt: DateTime.tryParse('${j['savedAt']}') ?? DateTime.now(),
      cover: cover is String && MusicDownloads.fileName.hasMatch(cover) ? cover : null,
    );
  }
}

/// A download that waits or runs.
@immutable
class DownloadTask {
  const DownloadTask({required this.song, this.received = 0, this.total, this.running = false});
  final MusicSong song;
  final int received;
  final int? total;
  final bool running;

  /// 0 to 1; null while the size is not known.
  double? get progress => total == null || total! <= 0 ? null : (received / total!).clamp(0.0, 1.0);

  DownloadTask copyWith({int? received, int? total, bool? running}) =>
      DownloadTask(song: song, received: received ?? this.received, total: total ?? this.total, running: running ?? this.running);
}

class DownloadException implements Exception {
  const DownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _Cancelled implements Exception {
  const _Cancelled();
}

/// Music downloads (1.8.0, owner: "how does download music work? If it's
/// saved away from app then implement it (i mean downloading music to the
/// device should not increase app's size, let it increase app's data
/// size)").
///
/// Songs are saved in HomeOps' own data folder on this device
/// ([directory] = <data folder>/music): the phone counts them as HomeOps'
/// data, not as the app's size; they are not in the phone's music library
/// or photos; they are never in backups (Android: no backup of HomeOps'
/// data at all; iPhone: the folder is marked "do not back up"); removing
/// HomeOps removes them. Each device downloads for itself (nothing of it is
/// synced). The browser (HomeOps Web) has no downloads.
class MusicDownloads {
  MusicDownloads({required this.directory, required SettingsRepository local, http.Client? httpClient})
      : _local = local,
        _http = httpClient ?? http.Client(),
        _ownHttp = httpClient == null;

  final String directory;
  final SettingsRepository _local;
  final http.Client _http;
  final bool _ownHttp;

  /// This device's choice (local setting).
  static const qualityKey = 'music.download.quality';

  /// The bit rate of the smaller copy.
  static const smallerKbps = 192;
  static const indexName = 'index.json';

  /// Names of the files in the folder (a hash, never the server's id).
  static final fileName = RegExp(r'^[a-z0-9-]{1,80}\.[a-z0-9]{1,5}$');

  /// The saved songs by song id.
  final ValueNotifier<Map<String, DownloadedSong>> songs = ValueNotifier(const {});

  /// The downloads that wait or run, by song id, in their order.
  final ValueNotifier<Map<String, DownloadTask>> active = ValueNotifier(const {});

  /// Why the last download did not work (null when it did).
  final ValueNotifier<String?> lastError = ValueNotifier(null);

  final _queue = <(MusicSong, SubsonicClient)>[];
  final _covers = <String>{};
  String? _running;
  bool _cancelRunning = false;
  bool _pumping = false;
  bool _disposed = false;
  Future<void>? _loading;
  Future<void>? _pump;
  Future<void> _indexWrites = Future.value();

  DownloadQuality get quality => DownloadQuality.values.where((q) => q.name == _local.all()[qualityKey]).firstOrNull ?? DownloadQuality.original;
  set quality(DownloadQuality q) => _local.set(qualityKey, q.name);

  int get totalBytes => songs.value.values.fold(0, (a, d) => a + d.bytes);
  bool isDownloaded(String id) => songs.value.containsKey(id);

  /// The saved file of song [id]; null when it is not saved.
  String? fileOf(String id) {
    final d = songs.value[id];
    return d == null ? null : p.join(directory, d.file);
  }

  /// The saved cover picture [coverId] as a file link; null when not saved.
  Uri? coverOf(String? coverId) {
    if (coverId == null) return null;
    final name = _coverName(coverId);
    return _covers.contains(name) ? Uri.file(p.join(directory, name)) : null;
  }

  /// The saved songs in the order of a record shelf: artist, album, disc,
  /// track.
  List<MusicSong> sorted() {
    final list = [for (final d in songs.value.values) d.song];
    int text(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    list.sort((a, b) {
      for (final c in [text(a.artist, b.artist), text(a.album, b.album), (a.disc ?? 1).compareTo(b.disc ?? 1), (a.track ?? 0).compareTo(b.track ?? 0)]) {
        if (c != 0) return c;
      }
      return text(a.title, b.title);
    });
    return list;
  }

  static String _hash(String s) => md5.convert(utf8.encode(s)).toString();
  static String _coverName(String coverId) => 'cover-${_hash(coverId)}.img';

  /// Reads the list of saved songs (once): songs whose file is gone are
  /// forgotten; files of a download that did not finish are removed.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final dir = Directory(directory);
      if (!await dir.exists()) return;
      await _keepOutOfBackups();
      final found = <String, DownloadedSong>{};
      final index = File(p.join(directory, indexName));
      // Files are only cleaned up in a folder that is known to be HomeOps'
      // downloads (its list exists and could be read).
      var ours = false;
      if (await index.exists()) {
        try {
          final j = jsonDecode(await index.readAsString());
          if (j is Map && j['app'] == 'HomeOps') {
            ours = true;
            final list = j['songs'];
            for (final e in list is List ? list : const []) {
              final d = DownloadedSong.fromJson(e);
              if (d != null && await File(p.join(directory, d.file)).exists()) found[d.song.id] = d;
            }
          }
        } catch (e) {
          log.w('music', 'The list of downloads could not be read ($e)');
        }
      }
      final used = {for (final d in found.values) d.file, indexName};
      final usedCovers = {for (final d in found.values) ?d.cover};
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final name = p.basename(e.path);
        if (usedCovers.contains(name)) {
          _covers.add(name);
        } else if (ours && (name.endsWith('.part') || name.endsWith('.tmp') || name.startsWith('cover-') || (!used.contains(name) && fileName.hasMatch(name)))) {
          // A download that did not finish, or saved while the list was
          // not written (HomeOps closed just then).
          await _delete(e);
        }
      }
      if (_disposed) return;
      songs.value = Map.unmodifiable(found);
    } catch (e) {
      log.w('music', 'Downloads folder: $e');
    }
  }

  /// Saves [list] on this device (the ones not saved or waiting yet), one
  /// after the other.
  void download(List<MusicSong> list, SubsonicClient client) {
    if (_disposed) return;
    final next = {...active.value};
    for (final s in list) {
      if (songs.value.containsKey(s.id) || next.containsKey(s.id)) continue;
      next[s.id] = DownloadTask(song: s);
      _queue.add((s, client));
    }
    if (next.length == active.value.length) return;
    lastError.value = null;
    active.value = Map.unmodifiable(next);
    if (!_pumping) _pump = _run();
  }

  /// Stops the download of [id] (waiting or running).
  void cancel(String id) {
    _queue.removeWhere((e) => e.$1.id == id);
    if (_running == id) _cancelRunning = true;
    _removeTask(id);
  }

  /// Stops all downloads; done when the running one has stopped.
  Future<void> cancelAll() async {
    _queue.clear();
    if (_running != null) _cancelRunning = true;
    if (!_disposed) active.value = const {};
    await _pump;
  }

  Future<void> _run() async {
    _pumping = true;
    try {
      await load();
      while (_queue.isNotEmpty && !_disposed) {
        final (s, c) = _queue.removeAt(0);
        if (!active.value.containsKey(s.id)) continue;
        _running = s.id;
        _cancelRunning = false;
        _setTask(s.id, (t) => t.copyWith(running: true));
        try {
          await _fetch(s, c);
        } on _Cancelled {
          log.d('music', 'Download stopped');
        } catch (e) {
          log.w('music', 'A download did not work: $e');
          if (!_disposed) lastError.value = '"${s.title}" was not downloaded: $e';
        }
        _running = null;
        _removeTask(s.id);
      }
    } finally {
      _pumping = false;
    }
  }

  void _setTask(String id, DownloadTask Function(DownloadTask t) change) {
    final t = active.value[id];
    if (t == null || _disposed) return;
    active.value = Map.unmodifiable({...active.value, id: change(t)});
  }

  void _removeTask(String id) {
    if (_disposed || !active.value.containsKey(id)) return;
    active.value = Map.unmodifiable({...active.value}..remove(id));
  }

  Future<void> _fetch(MusicSong s, SubsonicClient c) async {
    final q = quality;
    // f=json: an error comes back as JSON (with status 200, as Subsonic does).
    final url = q == DownloadQuality.original
        ? c.link('download', {'id': s.id, 'f': 'json'})
        : c.link('stream', {'id': s.id, 'format': 'mp3', 'maxBitRate': '$smallerKbps', 'f': 'json'});
    final dir = Directory(directory);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
      await _keepOutOfBackups();
    }
    final http.StreamedResponse resp;
    try {
      resp = await _http.send(http.Request('GET', url)).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const DownloadException('the music server did not answer in time');
    } on SocketException catch (e) {
      throw DownloadException('the music server cannot be reached (${e.message})');
    } on http.ClientException catch (e) {
      throw DownloadException('the music server cannot be reached (${e.message})');
    }
    final type = (resp.headers['content-type'] ?? '').toLowerCase();
    if (resp.statusCode != 200) {
      await resp.stream.drain<void>().catchError((Object _) {});
      throw DownloadException('the music server answered ${resp.statusCode}');
    }
    if (type.contains('json') || type.contains('xml') || type.startsWith('text/')) {
      throw DownloadException(await _serverError(resp.stream) ?? 'the music server sent no song');
    }
    final ext = _extension(type, q == DownloadQuality.original ? s.suffix : 'mp3');
    final name = '${_hash(s.id)}.$ext';
    final part = File(p.join(directory, '$name.part'));
    final total = resp.contentLength;
    _setTask(s.id, (t) => t.copyWith(total: total));
    final sink = part.openWrite();
    var received = 0;
    var shown = DateTime.now();
    try {
      await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
        if (_cancelRunning || _disposed) throw const _Cancelled();
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(shown) >= const Duration(milliseconds: 250)) {
          shown = now;
          _setTask(s.id, (t) => t.copyWith(received: received));
        }
      }
      await sink.close();
    } catch (e) {
      try {
        await sink.close();
      } catch (_) {}
      await _delete(part);
      if (e is _Cancelled) rethrow;
      if (e is TimeoutException) throw const DownloadException('the music server stopped sending');
      if (e is FileSystemException) throw DownloadException('it could not be saved on this device (${e.osError?.message ?? e.message})');
      rethrow;
    }
    if (received == 0 || (total != null && received != total)) {
      await _delete(part);
      throw const DownloadException('the download was cut off');
    }
    if (_cancelRunning || _disposed) {
      await _delete(part);
      throw const _Cancelled();
    }
    final target = File(p.join(directory, name));
    await _rename(part, target.path);
    final cover = s.coverArt == null ? null : await _saveCover(s.coverArt!, c);
    if (_disposed) return;
    // Without the heart: it changes on the server, the saved copy would not.
    final d = DownloadedSong(song: s.copyWith(starred: false), file: name, bytes: received, quality: q, savedAt: DateTime.now(), cover: cover);
    songs.value = Map.unmodifiable({...songs.value, s.id: d});
    await _saveIndex();
  }

  Future<String?> _saveCover(String coverId, SubsonicClient c) async {
    final name = _coverName(coverId);
    final f = File(p.join(directory, name));
    if (_covers.contains(name) && await f.exists()) return name;
    try {
      final r = await _http.get(c.coverUrl(coverId, size: 600)).timeout(const Duration(seconds: 30));
      final type = (r.headers['content-type'] ?? '').toLowerCase();
      if (r.statusCode != 200 || !type.startsWith('image/') || r.bodyBytes.isEmpty || r.bodyBytes.length > (8 << 20)) return null;
      await f.writeAsBytes(r.bodyBytes, flush: true);
      _covers.add(name);
      return name;
    } catch (e) {
      log.d('music', 'Cover not saved: $e');
      return null;
    }
  }

  /// Removes the saved song [id].
  Future<void> remove(String id) async {
    await load();
    final d = songs.value[id];
    if (d == null || _disposed) return;
    final rest = {...songs.value}..remove(id);
    songs.value = Map.unmodifiable(rest);
    await _delete(File(p.join(directory, d.file)));
    final cover = d.cover;
    if (cover != null && !rest.values.any((x) => x.cover == cover)) {
      _covers.remove(cover);
      await _delete(File(p.join(directory, cover)));
    }
    await _saveIndex();
  }

  /// Removes every download of this device (and stops the running one).
  /// Only HomeOps' own files in the folder are touched.
  Future<void> removeAll() async {
    await cancelAll();
    await load();
    final files = {for (final d in songs.value.values) d.file, ..._covers, indexName};
    if (!_disposed) songs.value = const {};
    _covers.clear();
    await _indexWrites;
    try {
      final dir = Directory(directory);
      if (!await dir.exists()) return;
      await for (final e in dir.list()) {
        if (e is! File) continue;
        final name = p.basename(e.path);
        if (files.contains(name) || name.endsWith('.part') || name.endsWith('.tmp') || name.startsWith('cover-')) await _delete(e);
      }
      for (var i = 0; i < 6 && await dir.exists() && await dir.list().isEmpty; i++) {
        try {
          await dir.delete();
        } on FileSystemException {
          await Future<void>.delayed(Duration(milliseconds: 150 * (i + 1)));
        }
      }
    } catch (e) {
      log.w('music', 'Removing the downloads: $e');
    }
  }

  /// The list of saved songs, written whole (a new file, then renamed), one
  /// write after the other.
  Future<void> _saveIndex() {
    final json = jsonEncode({'app': 'HomeOps', 'version': 1, 'songs': [for (final d in songs.value.values) d.toJson()]});
    return _indexWrites = _indexWrites.then((_) async {
      try {
        final f = File(p.join(directory, indexName));
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(json, flush: true);
        await _rename(tmp, f.path);
      } catch (e) {
        log.w('music', 'The list of downloads was not saved: $e');
      }
    });
  }

  /// iPhone: the folder and what is in it stay out of iCloud and computer
  /// backups (Apple's rule for files that can be downloaded again).
  Future<void> _keepOutOfBackups() async {
    if (kIsWeb || !Platform.isIOS) return;
    try {
      await const MethodChannel('homeops/files').invokeMethod<bool>('excludeFromBackup', {'path': directory});
    } catch (e) {
      log.w('music', 'The downloads folder could not be kept out of the backup ($e)');
    }
  }

  // Windows: another program (a virus scanner) may hold a new file for a
  // moment; removing or renaming it then tries again for up to 3 seconds.
  static Future<void> _delete(File f) async {
    for (var i = 0;; i++) {
      try {
        if (await f.exists()) await f.delete();
        return;
      } on FileSystemException catch (e) {
        if (i >= 6) {
          log.d('music', 'Not removed: ${p.basename(f.path)} ($e)');
          return;
        }
        await Future<void>.delayed(Duration(milliseconds: 150 * (i + 1)));
      }
    }
  }

  static Future<File> _rename(File from, String to) async {
    for (var i = 0;; i++) {
      try {
        return await from.rename(to);
      } on FileSystemException {
        if (i >= 6) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 150 * (i + 1)));
      }
    }
  }

  /// The error message in a Subsonic answer (JSON, or XML).
  static Future<String?> _serverError(Stream<List<int>> body) async {
    final bytes = <int>[];
    try {
      await for (final c in body) {
        bytes.addAll(c);
        if (bytes.length > 65536) break;
      }
    } catch (_) {}
    final text = utf8.decode(bytes, allowMalformed: true);
    try {
      final e = ((jsonDecode(text) as Map)['subsonic-response'] as Map)['error'];
      if (e is Map && e['message'] is String) return 'the music server says: ${e['message']}';
    } catch (_) {}
    final m = RegExp(r'message="([^"]{1,200})"').firstMatch(text);
    return m == null ? null : 'the music server says: ${m.group(1)}';
  }

  /// The file type by what the server sent (players on the iPhone need the
  /// right one), else the song's own.
  static String _extension(String contentType, String? suffix) {
    final byType = switch (contentType.split(';').first.trim()) {
      'audio/mpeg' || 'audio/mp3' => 'mp3',
      'audio/flac' || 'audio/x-flac' => 'flac',
      'audio/ogg' || 'application/ogg' || 'audio/vorbis' => 'ogg',
      'audio/opus' => 'opus',
      'audio/mp4' || 'audio/m4a' || 'audio/x-m4a' || 'audio/aac' => 'm4a',
      'audio/wav' || 'audio/x-wav' || 'audio/wave' => 'wav',
      'audio/aiff' || 'audio/x-aiff' => 'aiff',
      _ => null,
    };
    final s = (byType ?? suffix ?? 'audio').toLowerCase();
    return RegExp(r'^[a-z0-9]{1,5}$').hasMatch(s) ? s : 'audio';
  }

  void dispose() {
    _disposed = true;
    _queue.clear();
    _cancelRunning = true;
    if (_ownHttp) _http.close();
    songs.dispose();
    active.dispose();
    lastError.dispose();
  }
}
