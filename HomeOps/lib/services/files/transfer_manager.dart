import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_log.dart';
import '../../core/shell.dart';
import '../../models/activity.dart';
import '../../models/remote_file.dart';
import '../../models/server.dart';
import '../../ssh/connection_manager.dart';
import '../../ssh/ssh_errors.dart';
import '../activity_log.dart';

enum TransferDirection { upload, download }

enum TransferState { queued, running, completed, failed, cancelled }

/// A single upload or download. Data is streamed in chunks; files are never
/// loaded into memory as a whole.
class TransferTask extends ChangeNotifier {
  TransferTask._({
    required this.id,
    required this.direction,
    required this.server,
    required this.remotePath,
    required this.localPath,
    required this.name,
    required this.totalBytes,
    required this.overwrite,
    this.localStream,
    this.archive = false,
  });

  /// Folder download streamed as `.tar.gz`.
  final bool archive;

  final String id;
  final TransferDirection direction;
  final ServerConfig server;
  final String remotePath;

  /// Local file path (download target, or upload source when [localStream] is null).
  final String localPath;
  final String name;
  int? totalBytes;
  final bool overwrite;

  /// Upload source for platforms where picked files are not plain paths.
  final Stream<Uint8List> Function()? localStream;

  TransferState _state = TransferState.queued;
  int _transferred = 0;
  String? _error;
  DateTime? startedAt;
  DateTime? finishedAt;
  bool _cancelRequested = false;
  final List<({DateTime t, int bytes})> _speedWindow = [];

  TransferState get state => _state;
  int get transferred => _transferred;
  String? get error => _error;
  bool get isActive => _state == TransferState.queued || _state == TransferState.running;
  bool get cancelRequested => _cancelRequested;

  double? get progress {
    final t = totalBytes;
    if (t == null || t == 0) return _state == TransferState.completed ? 1 : null;
    return (_transferred / t).clamp(0, 1).toDouble();
  }

  /// Bytes per second over the last few seconds.
  double get speed {
    if (_speedWindow.length < 2) return 0;
    final a = _speedWindow.first;
    final b = _speedWindow.last;
    final ms = b.t.difference(a.t).inMilliseconds;
    return ms <= 0 ? 0 : (b.bytes - a.bytes) * 1000 / ms;
  }

  Duration? get eta {
    final t = totalBytes;
    final s = speed;
    if (t == null || s <= 0) return null;
    return Duration(seconds: ((t - _transferred) / s).ceil());
  }

  void cancel() {
    if (!isActive) return;
    _cancelRequested = true;
    if (_state == TransferState.queued) {
      _set(TransferState.cancelled);
    }
    notifyListeners();
  }

  void _progress(int bytes) {
    _transferred = bytes;
    final now = DateTime.now();
    _speedWindow.add((t: now, bytes: bytes));
    while (_speedWindow.length > 2 && now.difference(_speedWindow.first.t) > const Duration(seconds: 4)) {
      _speedWindow.removeAt(0);
    }
    notifyListeners();
  }

  void _set(TransferState s, {String? error}) {
    _state = s;
    _error = error;
    if (s == TransferState.running) startedAt = DateTime.now();
    if (s != TransferState.running && s != TransferState.queued) finishedAt = DateTime.now();
    notifyListeners();
  }
}

class TransferCancelled implements Exception {
  const TransferCancelled();
}

/// Queue of transfers with bounded concurrency.
class TransferManager {
  TransferManager({required ConnectionManager connections, required ActivityLog activity})
      : _connections = connections,
        _activity = activity;

  final ConnectionManager _connections;
  final ActivityLog _activity;
  static const _uuid = Uuid();
  static const int maxConcurrent = 2;

  final ValueNotifier<List<TransferTask>> tasks = ValueNotifier(const []);
  int _running = 0;

  /// Uploads a local file into [remoteDir]. The data is first written to a
  /// hidden temporary file which is renamed into place after its size was
  /// verified, so an interrupted upload never corrupts an existing file.
  TransferTask upload({
    required ServerConfig server,
    required String remoteDir,
    required String name,
    String? localPath,
    Stream<Uint8List> Function()? localStream,
    int? size,
    bool overwrite = false,
  }) {
    assert(localPath != null || localStream != null);
    final t = TransferTask._(
      id: _uuid.v4(),
      direction: TransferDirection.upload,
      server: server,
      remotePath: RemotePath.join(remoteDir, name),
      localPath: localPath ?? name,
      name: name,
      totalBytes: size ?? (localPath != null ? File(localPath).lengthSync() : null),
      overwrite: overwrite,
      localStream: localStream,
    );
    _enqueue(t);
    return t;
  }

  /// Downloads a remote folder as a gzip-compressed tar archive streamed from
  /// `tar` on the server (no temporary files on the server).
  TransferTask downloadFolderArchive({
    required ServerConfig server,
    required RemoteEntry folder,
    required String localPath,
    bool overwrite = false,
  }) {
    final t = TransferTask._(
      id: _uuid.v4(),
      direction: TransferDirection.download,
      server: server,
      remotePath: folder.path,
      localPath: localPath,
      name: '${folder.name}.tar.gz',
      totalBytes: null,
      overwrite: overwrite,
      archive: true,
    );
    _enqueue(t);
    return t;
  }

  /// Downloads [remote] to [localPath] via a `.part` file.
  TransferTask download({
    required ServerConfig server,
    required RemoteEntry remote,
    required String localPath,
    bool overwrite = false,
  }) {
    final t = TransferTask._(
      id: _uuid.v4(),
      direction: TransferDirection.download,
      server: server,
      remotePath: remote.path,
      localPath: localPath,
      name: remote.name,
      totalBytes: remote.size,
      overwrite: overwrite,
    );
    _enqueue(t);
    return t;
  }

  /// Waits until [task] finished (completed, failed or cancelled).
  Future<TransferState> wait(TransferTask task) {
    if (!task.isActive) return Future.value(task.state);
    final c = Completer<TransferState>();
    void l() {
      if (!task.isActive && !c.isCompleted) {
        task.removeListener(l);
        c.complete(task.state);
      }
    }

    task.addListener(l);
    return c.future;
  }

  void clearFinished() {
    tasks.value = List.unmodifiable(tasks.value.where((t) => t.isActive));
  }

  void _enqueue(TransferTask t) {
    tasks.value = List.unmodifiable([...tasks.value, t]);
    _pump();
  }

  void _pump() {
    while (_running < maxConcurrent) {
      final next = tasks.value.where((t) => t.state == TransferState.queued && !t.cancelRequested).firstOrNull;
      if (next == null) return;
      _running++;
      next._set(TransferState.running);
      unawaited(_run(next).whenComplete(() {
        _running--;
        _pump();
      }));
    }
  }

  Future<void> _run(TransferTask t) async {
    try {
      if (t.direction == TransferDirection.upload) {
        await _upload(t);
      } else if (t.archive) {
        await _downloadArchive(t);
      } else {
        await _download(t);
      }
      t._set(TransferState.completed);
      _activity.record(
        category: ActivityCategory.file,
        action: t.direction == TransferDirection.upload ? 'Uploaded' : 'Downloaded',
        outcome: ActivityOutcome.success,
        server: t.server,
        target: t.remotePath,
        message: '${t.transferred} bytes',
      );
    } on TransferCancelled {
      t._set(TransferState.cancelled);
    } catch (e) {
      final msg = e is SftpStatusError ? sftpMessage(e) : (e is FileSystemException ? e.message : e.toString());
      log.w('transfer', 'Transfer ${t.name} failed', e);
      t._set(TransferState.failed, error: msg);
      _activity.record(
        category: ActivityCategory.file,
        action: t.direction == TransferDirection.upload ? 'Upload failed' : 'Download failed',
        outcome: ActivityOutcome.failure,
        server: t.server,
        target: t.remotePath,
        message: msg,
      );
    }
  }

  static final _random = math.Random.secure();

  /// Removes the partial file of a download that did not finish. On Windows
  /// another program (a virus scanner) can hold a new file for a moment
  /// (found by the lab tests on 2 Dec): try again for up to 3 s, and never
  /// let the clean-up turn a cancelled transfer into a failed one.
  static Future<void> _removePart(File part) async {
    for (var i = 0; i < 10; i++) {
      try {
        if (await part.exists()) await part.delete();
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    log.w('transfer', 'Could not remove the partial file ${part.path}');
  }

  Future<void> _upload(TransferTask t) async {
    final h = await _connections.of(t.server).ensure(interactive: true);
    final sftp = await h.sftp();
    final dir = RemotePath.parent(t.remotePath);
    final tmp = RemotePath.join(dir, '.${t.name}.homeops-part-${_random.nextInt(1 << 32).toRadixString(16)}');

    int? existingMode;
    try {
      final st = await sftp.stat(t.remotePath, followLink: false);
      if (!t.overwrite) throw Exception('"${t.name}" already exists on the server.');
      if (st.isDirectory) throw Exception('A folder named "${t.name}" already exists.');
      existingMode = st.mode?.value;
    } on SftpStatusError catch (e) {
      if (e.code != 2) rethrow;
    }

    final file = await sftp.open(tmp, mode: SftpFileOpenMode.create | SftpFileOpenMode.exclusive | SftpFileOpenMode.write);
    var completedWrite = false;
    try {
      final source = t.localStream != null
          ? t.localStream!()
          : File(t.localPath).openRead().map((c) => c is Uint8List ? c : Uint8List.fromList(c));
      final writer = file.write(source, onProgress: (n) => t._progress(n));
      final cancelWatch = Timer.periodic(const Duration(milliseconds: 200), (timer) {
        if (t.cancelRequested) {
          timer.cancel();
          unawaited(writer.abort());
        }
      });
      try {
        await writer.done;
      } finally {
        cancelWatch.cancel();
      }
      if (t.cancelRequested) throw const TransferCancelled();
      completedWrite = true;
    } finally {
      await file.close();
      if (!completedWrite) {
        try {
          await sftp.remove(tmp);
        } catch (_) {}
      }
    }

    try {
      final st = await sftp.stat(tmp);
      final expected = t.totalBytes ?? t.transferred;
      if (st.size != expected) {
        throw Exception('Size verification failed (${st.size} of $expected bytes on the server).');
      }
      t.totalBytes = expected;
      if (existingMode != null) {
        await sftp.setStat(tmp, SftpFileAttrs(mode: SftpFileMode.value(existingMode & 0xFFF)));
      }
      await sftp.rename(tmp, t.remotePath);
      t._progress(expected);
    } catch (e) {
      try {
        await sftp.remove(tmp);
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _downloadArchive(TransferTask t) async {
    final h = await _connections.of(t.server).ensure(interactive: true);
    final target = File(t.localPath);
    if (await target.exists() && !t.overwrite) throw Exception('${target.path} already exists.');
    await target.parent.create(recursive: true);
    final part = File('${t.localPath}.part');
    final parent = RemotePath.parent(t.remotePath);
    final name = RemotePath.basename(t.remotePath);
    final session = await h.stream('tar -czf - -C ${shQuote(parent)} -- ${shQuote(name)}');
    final sink = part.openWrite();
    final errors = StringBuffer();
    final errSub = session.stderr.listen((d) => errors.write(String.fromCharCodes(d)));
    var ok = false;
    try {
      var received = 0;
      await for (final chunk in session.stdout) {
        if (t.cancelRequested) {
          session.close();
          throw const TransferCancelled();
        }
        sink.add(chunk);
        received += chunk.length;
        t._progress(received);
      }
      final code = await session.waitForExit(timeout: const Duration(seconds: 30));
      // tar exits with 1 when files changed while reading; the archive is still valid.
      if (code != null && code > 1) {
        throw Exception('tar failed (exit $code): ${errors.toString().trim()}');
      }
      await sink.flush();
      t.totalBytes = received;
      ok = true;
    } finally {
      await sink.close();
      await errSub.cancel();
      if (!ok) await _removePart(part);
    }
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
  }

  Future<void> _download(TransferTask t) async {
    final h = await _connections.of(t.server).ensure(interactive: true);
    final sftp = await h.sftp();
    final target = File(t.localPath);
    if (await target.exists() && !t.overwrite) {
      throw Exception('${target.path} already exists.');
    }
    await target.parent.create(recursive: true);
    final part = File('${t.localPath}.part');
    final remote = await sftp.open(t.remotePath);
    final sink = part.openWrite();
    var ok = false;
    try {
      final st = await remote.stat();
      t.totalBytes = st.size ?? t.totalBytes;
      var received = 0;
      await for (final chunk in remote.read()) {
        if (t.cancelRequested) throw const TransferCancelled();
        sink.add(chunk);
        received += chunk.length;
        t._progress(received);
      }
      await sink.flush();
      ok = true;
    } finally {
      await sink.close();
      await remote.close();
      if (!ok) await _removePart(part);
    }
    final len = await part.length();
    if (t.totalBytes != null && len != t.totalBytes) {
      await part.delete();
      throw Exception('Size verification failed ($len of ${t.totalBytes} bytes received).');
    }
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
  }
}
