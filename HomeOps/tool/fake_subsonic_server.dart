// Stand-in Navidrome for the emulator check (never the owner's real one).
//
//   dart run tool/fake_subsonic_server.dart --port 14533 --user tester --password test-pass
//
// Listens on 127.0.0.1 only; the Android emulator reaches it as 10.0.2.2.
// The library is made up (test/support/fake_subsonic.dart); every song is
// the same 6-second tone as a real WAV file, so the phone's player really
// plays (and ends, and the next song starts). Plain http, like a home
// server. Stops by itself after --minutes (30).
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../test/support/fake_subsonic.dart';

/// A [seconds] long 440 Hz tone, 16-bit mono PCM WAV.
Uint8List wav({int seconds = 6, int rate = 8000}) {
  final n = seconds * rate;
  final b = ByteData(44 + n * 2);
  void s(int o, String t) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(o + i, t.codeUnitAt(i));
    }
  }

  s(0, 'RIFF');
  b.setUint32(4, 36 + n * 2, Endian.little);
  s(8, 'WAVE');
  s(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little); // PCM
  b.setUint16(22, 1, Endian.little); // mono
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  s(36, 'data');
  b.setUint32(40, n * 2, Endian.little);
  for (var i = 0; i < n; i++) {
    b.setInt16(44 + i * 2, (sin(2 * pi * 440 * i / rate) * 6000).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

Future<void> main(List<String> args) async {
  String arg(String name, String fallback) {
    final i = args.indexOf('--$name');
    return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback;
  }

  final fake = FakeSubsonic(user: arg('user', 'tester'), password: arg('password', 'test-pass'))
    ..audio = wav()
    ..audioType = 'audio/wav';
  final client = fake.client;
  final port = int.parse(arg('port', '14533'));
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  stdout.writeln('FAKE_SUBSONIC_READY 127.0.0.1:${server.port}');
  server.listen((req) async {
    try {
      final before = fake.calls.length;
      final got = await client.send(http.Request(req.method, req.requestedUri));
      final bytes = await got.stream.toBytes();
      for (var i = before; i < fake.calls.length; i++) {
        stdout.writeln('CALL ${fake.calls[i].$1} ${fake.calls[i].$2}');
      }
      final res = req.response;
      got.headers.forEach((k, v) {
        if (k != 'content-length') res.headers.set(k, v);
      });
      // Players ask for parts of a song (Range).
      final range = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(req.headers.value('range') ?? '');
      if (range != null && got.statusCode == 200 && (got.headers['content-type'] ?? '').startsWith('audio/')) {
        final start = int.parse(range.group(1)!).clamp(0, bytes.length);
        final end = range.group(2)!.isEmpty ? bytes.length - 1 : int.parse(range.group(2)!).clamp(start, bytes.length - 1);
        res
          ..statusCode = 206
          ..headers.set('content-range', 'bytes $start-$end/${bytes.length}')
          ..headers.set('accept-ranges', 'bytes')
          ..headers.contentLength = end - start + 1
          ..add(bytes.sublist(start, end + 1));
      } else {
        res
          ..statusCode = got.statusCode
          ..headers.contentLength = bytes.length
          ..add(bytes);
      }
      await res.close();
    } catch (e) {
      stdout.writeln('ERROR $e');
      try {
        req.response.statusCode = 500;
        await req.response.close();
      } catch (_) {}
    }
  });
  final minutes = int.parse(arg('minutes', '30'));
  final timer = Timer(Duration(minutes: minutes), () async {
    stdout.writeln('FAKE_SUBSONIC_STOP after $minutes min, ${fake.calls.length} requests, played: ${fake.played.join(',')}');
    await server.close(force: true);
    exit(0);
  });
  ProcessSignal.sigint.watch().listen((_) async {
    timer.cancel();
    stdout.writeln('FAKE_SUBSONIC_STOP ${fake.calls.length} requests, played: ${fake.played.join(',')}');
    await server.close(force: true);
    exit(0);
  });
}
