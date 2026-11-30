// SFTP throughput benchmark against the local HomeOpsTestLab, per SSH cipher.
//
// Compile ahead-of-time (the same code generation the release app uses):
//   dart compile exe tool/sftp_bench.dart -o build/sftp_bench.exe
//   build\sftp_bench.exe [host] [port] [megabytes]
//
// Only the lab's known host key is accepted (pass its fingerprint with
// HOMEOPS_LAB_FP to override).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

Future<void> main(List<String> args) async {
  final host = args.isNotEmpty ? args[0] : '127.0.0.1';
  final port = args.length > 1 ? int.parse(args[1]) : 2222;
  final mb = args.length > 2 ? int.parse(args[2]) : 32;
  final expectedFp = Platform.environment['HOMEOPS_LAB_FP'] ?? 'SHA256:YVLtI2qpdC+M0dBR9fWs20eRmDjBakFjFfD1gJKChJg';
  final size = mb * 1024 * 1024;
  final data = Uint8List(size);
  for (var i = 0; i < size; i++) {
    data[i] = (i * 2654435761) >> 13 & 0xff;
  }

  final ciphers = <String, SSHCipherType>{
    'aes256-gcm': SSHCipherType.aes256gcm,
    'aes128-gcm': SSHCipherType.aes128gcm,
    'chacha20-poly1305': SSHCipherType.chacha20poly1305,
    'aes128-ctr + hmac-sha2-256-etm': SSHCipherType.aes128ctr,
  };

  for (final entry in ciphers.entries) {
    final socket = await SSHSocket.connect(host, port, timeout: const Duration(seconds: 10));
    final client = SSHClient(
      socket,
      username: 'homeops',
      onPasswordRequest: () => 'homeops-lab-pass',
      algorithms: SSHAlgorithms(cipher: [entry.value]),
      onVerifyHostKey: (type, fp) => utf8.decode(fp) == expectedFp,
    );
    try {
      await client.authenticated;
      final sftp = await client.sftp();
      const path = '/tmp/homeops-bench.bin';
      final sw = Stopwatch()..start();
      final f = await sftp.open(path, mode: SftpFileOpenMode.create | SftpFileOpenMode.truncate | SftpFileOpenMode.write);
      await f.write(Stream.fromIterable([for (var o = 0; o < size; o += 1 << 20) Uint8List.sublistView(data, o, o + (1 << 20))])).done;
      await f.close();
      final up = sw.elapsedMilliseconds;
      sw
        ..reset()
        ..start();
      final r = await sftp.open(path);
      var n = 0;
      await for (final chunk in r.read()) {
        n += chunk.length;
      }
      await r.close();
      final down = sw.elapsedMilliseconds;
      await sftp.remove(path);
      stdout.writeln('${entry.key.padRight(32)} upload ${(mb * 1000 / up).toStringAsFixed(1)} MB/s, '
          'download ${(n / 1048576 * 1000 / down).toStringAsFixed(1)} MB/s');
    } catch (e) {
      stdout.writeln('${entry.key.padRight(32)} failed: $e');
    } finally {
      client.close();
    }
  }
}
