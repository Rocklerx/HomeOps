import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/services/media/media_service.dart';
import 'package:homeops/services/media/media_stream.dart';

/// In-memory file; counts reads and can be slowed down.
class _MemorySource implements MediaSource {
  _MemorySource(this.bytes, {this.chunk = 65536, this.delay});
  final Uint8List bytes;
  @override
  String get name => 'movie.mkv';
  final int chunk;
  final Duration? delay;
  int reads = 0;
  int cancelled = 0;

  @override
  int get size => bytes.length;
  @override
  String get mimeType => MediaTypes.mimeFor(name) ?? 'application/octet-stream';

  @override
  Stream<Uint8List> read(int start, int length) {
    reads++;
    late StreamController<Uint8List> c;
    var stopped = false;
    c = StreamController<Uint8List>(
      onListen: () async {
        var pos = start;
        final end = start + length;
        while (pos < end && !stopped) {
          if (delay != null) await Future<void>.delayed(delay!);
          final n = min(chunk, end - pos);
          c.add(Uint8List.sublistView(bytes, pos, pos + n));
          pos += n;
          // Let the consumer apply back-pressure.
          await Future<void>.delayed(Duration.zero);
        }
        await c.close();
      },
      onCancel: () {
        stopped = true;
        cancelled++;
      },
    );
    return c.stream;
  }
}

Future<(int, Map<String, String>, Uint8List)> _get(Uri url, {String method = 'GET', String? range}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, url);
    if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
    final res = await req.close();
    final body = BytesBuilder(copy: false);
    await for (final c in res) {
      body.add(c);
    }
    final h = <String, String>{};
    res.headers.forEach((k, v) => h[k] = v.join(','));
    return (res.statusCode, h, body.takeBytes());
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('Range header', () {
    test('single ranges', () {
      expect(parseRange(null, 1000), isNull);
      expect(parseRange('bytes=0-99', 1000), const ByteRange(0, 99));
      expect(parseRange('bytes=500-', 1000), const ByteRange(500, 999));
      expect(parseRange('bytes=-100', 1000), const ByteRange(900, 999));
      expect(parseRange('bytes=-5000', 1000), const ByteRange(0, 999), reason: 'suffix longer than the file = whole file');
      expect(parseRange('bytes=990-2000', 1000), const ByteRange(990, 999), reason: 'end clipped to the file');
      expect(parseRange(' BYTES = 10 - 19 ', 1000), isNull, reason: 'unit must be written bytes=');
      expect(parseRange('bytes= 10 - 19', 1000), const ByteRange(10, 19));
    });

    test('ignored (whole file) or unsatisfiable', () {
      expect(parseRange('items=0-1', 1000), isNull);
      expect(parseRange('bytes=0-1,5-9', 1000), isNull, reason: 'several ranges: send everything');
      expect(parseRange('bytes=abc', 1000), isNull);
      expect(parseRange('bytes=-', 1000), isNull);
      expect(parseRange('bytes=20-10', 1000), isNull, reason: 'end before start is invalid -> ignore');
      expect(parseRange('bytes=99999999999999999999-', 1000), isNull, reason: 'absurd numbers are ignored');
      expect(() => parseRange('bytes=1000-', 1000), throwsA(isA<RangeNotSatisfiable>()));
      expect(() => parseRange('bytes=-0', 1000), throwsA(isA<RangeNotSatisfiable>()));
    });
  });

  test('media types', () {
    expect(MediaTypes.mimeFor('Movie.MKV'), 'video/x-matroska');
    expect(MediaTypes.mimeFor('song.flac'), 'audio/flac');
    expect(MediaTypes.isVideo('a.mp4'), isTrue);
    expect(MediaTypes.isMedia('notes.txt'), isFalse);
    expect(MediaTypes.isMedia('noextension'), isFalse);
  });

  group('stream server', () {
    late MediaStreamServer server;
    late _MemorySource src;
    final bytes = Uint8List.fromList(List<int>.generate(1500000, (i) => (i * 31 + 7) & 0xff));

    setUp(() {
      server = MediaStreamServer();
      src = _MemorySource(bytes);
    });
    tearDown(() => server.stopAll());

    test('listens on 127.0.0.1 only and the link carries a random 128-bit id', () async {
      final a = await server.open(src, label: 'movie.mkv on lab');
      final b = await server.open(_MemorySource(bytes), label: 'again');
      expect(server.address, InternetAddress.loopbackIPv4);
      expect(server.address!.isLoopback, isTrue);
      expect(a.url.host, '127.0.0.1');
      expect(a.url.pathSegments.first, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(a.url.pathSegments.first, isNot(b.url.pathSegments.first));
      expect(a.url.pathSegments.last, 'movie.mkv');
    });

    test('whole file, HEAD and byte ranges', () async {
      final s = await server.open(src, label: 'x');
      final (code, h, body) = await _get(s.url);
      expect(code, 200);
      expect(h['accept-ranges'], 'bytes');
      expect(h['content-type'], 'video/x-matroska');
      expect(h['content-length'], '${bytes.length}');
      expect(h['cache-control'], 'no-store');
      expect(body, bytes);

      final (hc, hh, hb) = await _get(s.url, method: 'HEAD');
      expect(hc, 200);
      expect(hh['content-length'], '${bytes.length}');
      expect(hb, isEmpty);

      final (rc, rh, rb) = await _get(s.url, range: 'bytes=1000-1999');
      expect(rc, 206);
      expect(rh['content-range'], 'bytes 1000-1999/${bytes.length}');
      expect(rb, bytes.sublist(1000, 2000));

      final (tc, th, tb) = await _get(s.url, range: 'bytes=-10');
      expect(tc, 206);
      expect(th['content-range'], 'bytes ${bytes.length - 10}-${bytes.length - 1}/${bytes.length}');
      expect(tb, bytes.sublist(bytes.length - 10));

      final (oc, _, ob) = await _get(s.url, range: 'bytes=1400000-');
      expect(oc, 206);
      expect(ob, bytes.sublist(1400000));
    });

    test('unsatisfiable range, unknown link and other methods are refused', () async {
      final s = await server.open(src, label: 'x');
      final (c1, h1, _) = await _get(s.url, range: 'bytes=${bytes.length}-');
      expect(c1, 416);
      expect(h1['content-range'], 'bytes */${bytes.length}');

      final wrong = s.url.replace(pathSegments: ['0' * 32, 'movie.mkv']);
      expect((await _get(wrong)).$1, 404);
      expect((await _get(s.url.replace(path: '/'))).$1, 404);
      expect((await _get(s.url, method: 'POST')).$1, 405);
      expect((await _get(s.url, method: 'PUT')).$1, 405);
    });

    test('a player that disconnects mid-file stops the read, and the next request works', () async {
      final slow = _MemorySource(bytes, chunk: 16384, delay: const Duration(milliseconds: 2));
      final s = await server.open(slow, label: 'x');
      final client = HttpClient();
      final req = await client.getUrl(s.url);
      final res = await req.close();
      var got = 0;
      final done = Completer<void>();
      late StreamSubscription<List<int>> sub;
      sub = res.listen((c) {
        got += c.length;
        if (got > 100000 && !done.isCompleted) {
          done.complete();
        }
      });
      await done.future;
      await sub.cancel();
      client.close(force: true);
      // The server notices and cancels the source read.
      for (var i = 0; i < 100 && slow.cancelled == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(slow.cancelled, greaterThan(0));
      final (code, _, body) = await _get(s.url, range: 'bytes=0-9');
      expect(code, 206);
      expect(body, bytes.sublist(0, 10));
    });

    test('stopping a session ends its link; idle sessions expire and the server closes', () async {
      final s = await server.open(src, label: 'x');
      server.stop(s.token);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.isRunning, isFalse, reason: 'no session left -> no listener');

      final idle = MediaStreamServer(idleTimeout: const Duration(minutes: 5));
      final t = await idle.open(src, label: 'y');
      expect(idle.sessions.value, hasLength(1));
      idle.sweep(now: DateTime.now().add(const Duration(minutes: 4)));
      expect(idle.sessions.value, hasLength(1));
      idle.sweep(now: DateTime.now().add(const Duration(minutes: 6)));
      expect(idle.sessions.value, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(idle.isRunning, isFalse);
      expect(t.url.port, greaterThan(0));
    });

    test('two players reading different parts at the same time', () async {
      final s = await server.open(src, label: 'x');
      final results = await Future.wait([
        _get(s.url, range: 'bytes=0-299999'),
        _get(s.url, range: 'bytes=600000-899999'),
        _get(s.url, range: 'bytes=1200000-'),
      ]);
      expect(results[0].$3, bytes.sublist(0, 300000));
      expect(results[1].$3, bytes.sublist(600000, 900000));
      expect(results[2].$3, bytes.sublist(1200000));
    });
  });
}
