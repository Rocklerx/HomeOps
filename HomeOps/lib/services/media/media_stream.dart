import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/app_log.dart';

/// A remote file that can be read in byte ranges.
abstract class MediaSource {
  String get name;
  int get size;
  String get mimeType;

  /// Reads [length] bytes from [start]. Cancelling the subscription stops
  /// the transfer.
  Stream<Uint8List> read(int start, int length);
}

/// Result of parsing an HTTP `Range` header.
@immutable
class ByteRange {
  const ByteRange(this.start, this.end);

  /// First and last byte (inclusive).
  final int start;
  final int end;
  int get length => end - start + 1;

  @override
  bool operator ==(Object other) => other is ByteRange && other.start == start && other.end == end;
  @override
  int get hashCode => Object.hash(start, end);
  @override
  String toString() => 'bytes $start-$end';
}

class RangeNotSatisfiable implements Exception {
  const RangeNotSatisfiable();
}

/// Parses a single-range `Range: bytes=...` header for a resource of [size]
/// bytes. Returns null when the whole resource should be sent (no header,
/// another unit, several ranges or a malformed value: RFC 9110 lets a server
/// ignore those). Throws [RangeNotSatisfiable] for a range outside the file.
ByteRange? parseRange(String? header, int size) {
  if (header == null) return null;
  final h = header.trim();
  if (!h.toLowerCase().startsWith('bytes=')) return null;
  final spec = h.substring(6).trim();
  if (spec.isEmpty || spec.contains(',')) return null;
  final m = RegExp(r'^(\d*)\s*-\s*(\d*)$').firstMatch(spec);
  if (m == null) return null;
  final a = m.group(1)!, b = m.group(2)!;
  if (a.isEmpty && b.isEmpty) return null;
  if (a.length > 18 || b.length > 18) return null;
  if (a.isEmpty) {
    // Suffix range: the last N bytes.
    final n = int.parse(b);
    if (n == 0) throw const RangeNotSatisfiable();
    if (size == 0) throw const RangeNotSatisfiable();
    return ByteRange(math.max(0, size - n), size - 1);
  }
  final start = int.parse(a);
  if (start >= size) throw const RangeNotSatisfiable();
  var end = b.isEmpty ? size - 1 : int.parse(b);
  if (end < start) return null;
  if (end >= size) end = size - 1;
  return ByteRange(start, end);
}

/// One file offered to a player.
class StreamSession {
  StreamSession._(this.token, this.source, this.url, this.label);

  final String token;
  final MediaSource source;
  final Uri url;

  /// Shown to the user, e.g. "movie.mkv on homeserver".
  final String label;
  final DateTime started = DateTime.now();
  DateTime lastAccess = DateTime.now();
  int requests = 0;
  int bytesSent = 0;
  int _active = 0;
  bool get busy => _active > 0;
}

/// Serves media files to a player app on the same device.
///
/// Security: the server listens on 127.0.0.1 only (never on a network
/// interface), with a port chosen by the system, so only apps on this device
/// can connect. Each file gets its own link with a random 128-bit id that
/// stops working when the session ends; the server answers nothing else
/// (no listing, read-only, GET and HEAD only). The id only keeps other apps
/// on the same device from guessing the link.
class MediaStreamServer {
  MediaStreamServer({this.idleTimeout = const Duration(hours: 2), Duration sweepEvery = const Duration(minutes: 1)})
      : _sweepEvery = sweepEvery;

  final Duration idleTimeout;
  final Duration _sweepEvery;
  HttpServer? _server;
  Timer? _sweeper;
  final Map<String, StreamSession> _sessions = {};
  final ValueNotifier<List<StreamSession>> sessions = ValueNotifier(const []);
  static final _random = math.Random.secure();

  /// The address the server listens on (for tests and the security check).
  InternetAddress? get address => _server?.address;
  int? get port => _server?.port;
  bool get isRunning => _server != null;

  /// Offers [source] and returns its link.
  Future<StreamSession> open(MediaSource source, {required String label}) async {
    final server = await _ensureServer();
    final token = _newToken();
    final safeName = source.name.replaceAll(RegExp(r'[\\/\x00-\x1f]'), '_');
    final url = Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: server.port,
      pathSegments: [token, safeName.isEmpty ? 'media' : safeName],
    );
    final s = StreamSession._(token, source, url, label);
    _sessions[token] = s;
    _publish();
    log.i('media', 'Streaming session opened for ${source.name} (${source.size} bytes)');
    return s;
  }

  void stop(String token) {
    if (_sessions.remove(token) != null) _publish();
    _maybeShutdown();
  }

  Future<void> stopAll() async {
    _sessions.clear();
    _publish();
    await _shutdown();
  }

  void _publish() => sessions.value = List.unmodifiable(_sessions.values);

  static String _newToken() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    return b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<HttpServer> _ensureServer() async {
    final existing = _server;
    if (existing != null) return existing;
    // Loopback only: other machines on the network cannot connect.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0, shared: false);
    server.idleTimeout = const Duration(seconds: 30);
    server.autoCompress = false;
    _server = server;
    server.listen(_handle, onError: (Object e) => log.w('media', 'Stream server error', e));
    _sweeper ??= Timer.periodic(_sweepEvery, (_) => sweep());
    log.i('media', 'Stream server listening on ${server.address.address}:${server.port}');
    return server;
  }

  /// Ends sessions that were idle longer than [idleTimeout].
  @visibleForTesting
  void sweep({DateTime? now}) {
    final t = now ?? DateTime.now();
    final expired = _sessions.values.where((s) => !s.busy && t.difference(s.lastAccess) > idleTimeout).map((s) => s.token).toList();
    if (expired.isEmpty) return;
    for (final k in expired) {
      _sessions.remove(k);
    }
    _publish();
    _maybeShutdown();
  }

  void _maybeShutdown() {
    if (_sessions.isEmpty) unawaited(_shutdown());
  }

  Future<void> _shutdown() async {
    _sweeper?.cancel();
    _sweeper = null;
    final s = _server;
    _server = null;
    if (s != null) {
      await s.close(force: true);
      log.i('media', 'Stream server stopped');
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Cache-Control', 'no-store');
    res.headers.set('X-Content-Type-Options', 'nosniff');
    try {
      if (req.method != 'GET' && req.method != 'HEAD') {
        res.statusCode = HttpStatus.methodNotAllowed;
        res.headers.set('Allow', 'GET, HEAD');
        await res.close();
        return;
      }
      final segs = req.uri.pathSegments;
      final session = segs.isEmpty ? null : _sessions[segs.first];
      if (session == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      session.lastAccess = DateTime.now();
      session.requests++;
      final src = session.source;
      final size = src.size;
      ByteRange? range;
      try {
        range = parseRange(req.headers.value(HttpHeaders.rangeHeader), size);
      } on RangeNotSatisfiable {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$size');
        await res.close();
        return;
      }
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      res.headers.contentType = ContentType.parse(src.mimeType);
      final start = range?.start ?? 0;
      final length = range?.length ?? size;
      if (range != null) {
        res.statusCode = HttpStatus.partialContent;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes ${range.start}-${range.end}/$size');
      } else {
        res.statusCode = HttpStatus.ok;
      }
      res.contentLength = length;
      log.i('media', 'Player request ${session.requests}: ${req.method} ${range ?? 'whole file'} of ${src.name}');
      if (req.method == 'HEAD' || length == 0) {
        await res.close();
        return;
      }
      session._active++;
      try {
        await for (final chunk in src.read(start, length)) {
          res.add(chunk);
          session.bytesSent += chunk.length;
          session.lastAccess = DateTime.now();
          // Wait while the player is not reading (pausing, buffer full).
          await res.flush();
        }
        await res.close();
      } finally {
        session._active--;
        session.lastAccess = DateTime.now();
      }
    } on HttpException catch (e) {
      // The player closed the connection (seeking, stopping): normal.
      log.d('media', 'Client went away: ${e.message}');
    } on SocketException catch (e) {
      log.d('media', 'Client went away: ${e.message}');
    } catch (e) {
      log.w('media', 'Streaming failed', e);
      // Before the headers went out the player gets an error status; after
      // that the connection just ends early.
      try {
        res.statusCode = HttpStatus.badGateway;
      } catch (_) {}
      try {
        await res.close();
      } catch (_) {}
    }
  }
}
