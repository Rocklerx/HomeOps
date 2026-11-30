import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../core/app_log.dart';

/// Result of a non-interactive remote command.
class CommandResult {
  const CommandResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.elapsed,
    this.timedOut = false,
    this.truncated = false,
  });

  final int? exitCode;
  final String stdout;
  final String stderr;
  final Duration elapsed;
  final bool timedOut;
  final bool truncated;

  bool get ok => exitCode == 0 && !timedOut;

  /// Error text suitable for display (stderr, or stdout when stderr is empty).
  String get errorText {
    final e = stderr.trim();
    if (e.isNotEmpty) return e;
    final o = stdout.trim();
    if (o.isNotEmpty) return o;
    if (timedOut) return 'The command timed out.';
    return 'The command failed with exit code ${exitCode ?? 'unknown'}.';
  }
}

/// A live, authenticated SSH connection. All operations of a server
/// (monitoring, Docker, systemd, SFTP, terminals) are multiplexed as channels
/// over this single connection to avoid repeated handshakes.
class SshSessionHandle {
  SshSessionHandle({required this.client, required this.address, required this.connectedAt});

  final SSHClient client;
  final String address;
  final DateTime connectedAt;

  SftpClient? _sftp;
  Future<SftpClient>? _sftpOpening;

  bool get isClosed => client.isClosed;
  Future<void> get done => client.done;
  String? get serverVersion => client.remoteVersion;

  /// Runs [command] (a `sh` command line) and collects its output.
  ///
  /// [stdin] is written to the process and then EOF is sent. Output beyond
  /// [maxBytes] per stream is discarded and [CommandResult.truncated] is set.
  Future<CommandResult> run(
    String command, {
    Duration timeout = const Duration(seconds: 30),
    String? stdin,
    int maxBytes = 16 * 1024 * 1024,
  }) async {
    final sw = Stopwatch()..start();
    final session = await client.execute(command).timeout(timeout);
    final out = BytesBuilder(copy: false);
    final err = BytesBuilder(copy: false);
    var truncated = false;
    final outDone = Completer<void>();
    final errDone = Completer<void>();

    void sink(BytesBuilder b, Uint8List data) {
      if (b.length + data.length > maxBytes) {
        final room = maxBytes - b.length;
        if (room > 0) b.add(Uint8List.sublistView(data, 0, room));
        truncated = true;
      } else {
        b.add(data);
      }
    }

    final s1 = session.stdout.listen(
      (d) => sink(out, d),
      onDone: () => outDone.isCompleted ? null : outDone.complete(),
      onError: (Object _) => outDone.isCompleted ? null : outDone.complete(),
    );
    final s2 = session.stderr.listen(
      (d) => sink(err, d),
      onDone: () => errDone.isCompleted ? null : errDone.complete(),
      onError: (Object _) => errDone.isCompleted ? null : errDone.complete(),
    );

    if (stdin != null) session.stdin.add(Uint8List.fromList(utf8.encode(stdin)));
    unawaited(session.stdin.close().catchError((Object _) {}));

    var timedOut = false;
    try {
      final remaining = timeout - sw.elapsed;
      await Future.wait([outDone.future, errDone.future]).timeout(
        remaining.isNegative ? Duration.zero : remaining,
      );
      await session.done.timeout(const Duration(seconds: 5), onTimeout: () {});
    } on TimeoutException {
      timedOut = true;
      session.close();
      await s1.cancel();
      await s2.cancel();
    }
    sw.stop();
    return CommandResult(
      exitCode: session.exitCode,
      stdout: utf8.decode(out.takeBytes(), allowMalformed: true),
      stderr: utf8.decode(err.takeBytes(), allowMalformed: true),
      elapsed: sw.elapsed,
      timedOut: timedOut,
      truncated: truncated,
    );
  }

  /// Opens a streaming command (e.g. `docker logs -f`). The caller must close
  /// the returned session.
  Future<SSHSession> stream(String command, {SSHPtyConfig? pty}) => client.execute(command, pty: pty);

  /// Opens an interactive shell with a pseudo terminal.
  Future<SSHSession> shell({required int columns, required int rows}) => client.shell(
        pty: SSHPtyConfig(type: 'xterm-256color', width: columns, height: rows),
        environment: const {'LANG': 'C.UTF-8'},
      );

  /// Shared SFTP subsystem channel (opened lazily, reused).
  Future<SftpClient> sftp() {
    final existing = _sftp;
    if (existing != null) return Future.value(existing);
    return _sftpOpening ??= () async {
      try {
        final c = await client.sftp();
        await c.handshake.timeout(const Duration(seconds: 15));
        _sftp = c;
        return c;
      } finally {
        _sftpOpening = null;
      }
    }();
  }

  /// Drops the cached SFTP channel after an error so the next call reopens it.
  void resetSftp() {
    final c = _sftp;
    _sftp = null;
    if (c != null) unawaited(c.close().catchError((Object _) {}));
  }

  /// Verifies the connection is still responsive.
  Future<bool> ping({Duration timeout = const Duration(seconds: 6)}) async {
    try {
      await client.ping().timeout(timeout);
      return true;
    } catch (e) {
      log.w('ssh', 'Ping failed for $address', e);
      return false;
    }
  }

  void close() {
    resetSftp();
    try {
      client.close();
    } catch (_) {}
  }
}
