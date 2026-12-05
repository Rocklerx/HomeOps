import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../../core/shell.dart';
import '../../models/activity.dart';
import '../../models/connection.dart';
import '../../models/remote_file.dart';
import '../../models/server.dart';
import '../../ssh/connection_manager.dart';
import '../../ssh/ssh_errors.dart';
import '../activity_log.dart';
import 'path_safety.dart';

class RemoteFileException implements Exception {
  const RemoteFileException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Text content of a remote file opened for editing.
class RemoteTextFile {
  const RemoteTextFile({
    required this.path,
    required this.content,
    required this.size,
    required this.modified,
    required this.mode,
    required this.hadCrlf,
  });

  final String path;
  final String content;
  final int size;
  final DateTime? modified;
  final int? mode;
  final bool hadCrlf;
}

/// Remote file management over SFTP (with a few safe `sh` helpers for
/// server-side copy, recursive search and moves across filesystems).
class SftpService {
  SftpService({required ConnectionManager connections, required ActivityLog activity})
      : _connections = connections,
        _activity = activity;

  final ConnectionManager _connections;
  final ActivityLog _activity;

  ConnectionManager get connections => _connections;

  Future<SftpClient> client(ServerConfig server) async {
    final h = await _connections.of(server).ensure(interactive: true);
    return h.sftp();
  }

  Future<T> _guard<T>(ServerConfig server, Future<T> Function(SftpClient sftp) op) async {
    final conn = _connections.of(server);
    for (var attempt = 0; attempt < 2; attempt++) {
      final h = await conn.ensure(interactive: true);
      try {
        final sftp = await h.sftp();
        return await op(sftp);
      } on SftpStatusError catch (e) {
        throw RemoteFileException(sftpMessage(e));
      } on RemoteFileException {
        rethrow;
      } on ConnectionFailure {
        rethrow;
      } catch (e) {
        h.resetSftp();
        if (attempt == 0 && (h.isClosed || e is SftpAbortError || e is SSHStateError)) continue;
        throw RemoteFileException(classifySshError(e, address: h.address).message);
      }
    }
    throw const RemoteFileException('The SFTP session was lost.');
  }

  Future<String> home(ServerConfig server) => _guard(server, (s) => s.absolute('.'));

  Future<String> realPath(ServerConfig server, String path) => _guard(server, (s) => s.absolute(path));

  Future<List<RemoteEntry>> list(ServerConfig server, String path) => _guard(server, (sftp) async {
        final names = await sftp.listdir(path);
        final entries = <RemoteEntry>[];
        final links = <int>[];
        for (final n in names) {
          if (n.filename == '.' || n.filename == '..') continue;
          final e = _entry(RemotePath.join(path, n.filename), n.filename, n.attr, n.longname);
          if (e.isSymlink) links.add(entries.length);
          entries.add(e);
        }
        // Resolve symlink targets (bounded concurrency).
        for (var i = 0; i < links.length; i += 8) {
          final batch = links.skip(i).take(8);
          await Future.wait(batch.map((idx) async {
            final e = entries[idx];
            try {
              final target = await sftp.readlink(e.path);
              final st = await sftp.stat(e.path);
              entries[idx] = RemoteEntry(
                name: e.name,
                path: e.path,
                type: RemoteEntryType.symlink,
                size: st.size,
                mode: e.mode,
                modified: e.modified,
                accessed: e.accessed,
                uid: e.uid,
                gid: e.gid,
                owner: e.owner,
                group: e.group,
                linkTarget: target,
                linkTargetIsDirectory: st.isDirectory,
              );
            } catch (_) {
              // Broken link: keep as is.
            }
          }));
        }
        return entries;
      });

  Future<RemoteEntry> stat(ServerConfig server, String path, {bool followLinks = false}) =>
      _guard(server, (sftp) async {
        final a = await sftp.stat(path, followLink: followLinks);
        return _entry(path, RemotePath.basename(path), a, null);
      });

  Future<bool> exists(ServerConfig server, String path) => _guard(server, (sftp) async {
        try {
          await sftp.stat(path, followLink: false);
          return true;
        } on SftpStatusError catch (e) {
          if (e.code == 2) return false;
          rethrow;
        }
      });

  Future<void> mkdir(ServerConfig server, String path) async {
    await _guard(server, (s) => s.mkdir(path));
    _log(server, 'Created folder', path);
  }

  /// Creates an empty file; fails if it already exists.
  Future<void> createFile(ServerConfig server, String path) async {
    await _guard(server, (s) async {
      final f = await s.open(path, mode: SftpFileOpenMode.create | SftpFileOpenMode.exclusive | SftpFileOpenMode.write);
      await f.close();
    });
    _log(server, 'Created file', path);
  }

  Future<void> rename(ServerConfig server, String from, String to) async {
    if (from == to) return;
    await _guard(server, (s) async {
      try {
        await s.stat(to, followLink: false);
        throw RemoteFileException('"${RemotePath.basename(to)}" already exists.');
      } on SftpStatusError catch (e) {
        if (e.code != 2) rethrow;
      }
      await s.rename(from, to);
    });
    _log(server, 'Renamed', '$from -> $to');
  }

  Future<void> chmod(ServerConfig server, String path, int mode) async {
    await _guard(server, (s) => s.setStat(path, SftpFileAttrs(mode: SftpFileMode.value(mode & 0xFFF))));
    _log(server, 'Changed permissions', '$path ${(mode & 0xFFF).toRadixString(8)}');
  }

  /// Deletes files and (recursively) directories. Symlinks are removed, never
  /// followed. Returns the number of removed entries.
  Future<int> delete(
    ServerConfig server,
    List<RemoteEntry> entries, {
    void Function(String path)? onProgress,
    bool Function()? isCancelled,
  }) async {
    for (final e in entries) {
      if (PathSafety.isProtectedFromDeletion(e.path)) {
        throw RemoteFileException('${e.path} is a protected system directory and cannot be deleted from HomeOps.');
      }
    }
    var count = 0;
    try {
      count = await _guard(server, (sftp) async {
        var n = 0;
        Future<void> rm(String path, bool isDir) async {
          if (isCancelled?.call() ?? false) throw const RemoteFileException('Deletion cancelled.');
          if (isDir) {
            final children = await sftp.listdir(path);
            for (final c in children) {
              if (c.filename == '.' || c.filename == '..') continue;
              await rm(RemotePath.join(path, c.filename), c.attr.isDirectory);
            }
            await sftp.rmdir(path);
          } else {
            await sftp.remove(path);
          }
          n++;
          onProgress?.call(path);
        }

        for (final e in entries) {
          await rm(e.path, e.isDirectory);
        }
        return n;
      });
    } finally {
      _activity.record(
        category: ActivityCategory.file,
        action: 'Deleted',
        outcome: count > 0 ? ActivityOutcome.success : ActivityOutcome.failure,
        server: server,
        target: entries.map((e) => e.path).join(', '),
        message: '$count item(s) removed',
      );
    }
    return count;
  }

  /// Server-side copy with `cp -a` (fast, preserves attributes).
  Future<void> copy(ServerConfig server, List<String> sources, String destinationDir) async {
    if (sources.isEmpty) return;
    final cmd = 'cp -a -- ${sources.map(shQuote).join(' ')} ${shQuote('$destinationDir/')}';
    final r = await _connections.of(server).run(cmd, interactive: true, timeout: const Duration(minutes: 30));
    if (!r.ok) throw RemoteFileException(r.errorText);
    _log(server, 'Copied', '${sources.join(', ')} -> $destinationDir');
  }

  /// Moves entries into [destinationDir]; uses SFTP rename and falls back to
  /// `mv` when the destination is on another filesystem.
  Future<void> move(ServerConfig server, List<String> sources, String destinationDir) async {
    for (final src in sources) {
      final dst = RemotePath.join(destinationDir, RemotePath.basename(src));
      if (dst == src) continue;
      if (await exists(server, dst)) {
        throw RemoteFileException('"${RemotePath.basename(src)}" already exists in the destination.');
      }
      try {
        await _guard(server, (s) => s.rename(src, dst));
      } on RemoteFileException {
        final r = await _connections.of(server).run(
              'mv -n -- ${shQuote(src)} ${shQuote(dst)}',
              interactive: true,
              timeout: const Duration(minutes: 30),
            );
        if (!r.ok) throw RemoteFileException(r.errorText);
      }
    }
    _log(server, 'Moved', '${sources.join(', ')} -> $destinationDir');
  }

  /// Finds entries whose name contains [query] below [dir] (case-insensitive).
  Future<List<RemoteEntry>> search(ServerConfig server, String dir, String query,
      {int maxDepth = 8, int limit = 500}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final pattern = '*${q.replaceAll(RegExp(r'[\[\]*?\\]'), '')}*';
    final cmd = 'find ${shQuote(dir)} -xdev -maxdepth ${maxDepth.clamp(1, 32)} -iname ${shQuote(pattern)} '
        "-printf '%y\\t%s\\t%T@\\t%m\\t%p\\n' 2>/dev/null | head -n ${limit.clamp(1, 5000)}";
    final r = await _connections.of(server).run(cmd, interactive: true, timeout: const Duration(seconds: 60));
    final out = <RemoteEntry>[];
    for (final line in const LineSplitter().convert(r.stdout)) {
      final p = line.split('\t');
      if (p.length < 5) continue;
      final path = p.sublist(4).join('\t');
      final type = switch (p[0]) {
        'd' => RemoteEntryType.directory,
        'f' => RemoteEntryType.file,
        'l' => RemoteEntryType.symlink,
        _ => RemoteEntryType.other,
      };
      final secs = double.tryParse(p[2]);
      out.add(RemoteEntry(
        name: RemotePath.basename(path),
        path: path,
        type: type,
        size: int.tryParse(p[1]),
        mode: int.tryParse(p[3], radix: 8),
        modified: secs == null ? null : DateTime.fromMillisecondsSinceEpoch((secs * 1000).round()),
      ));
    }
    return out;
  }

  /// Reads a whole file (HomeOps Web, 1.7.0: a download in the browser,
  /// which has no folder to write to). Refuses files over [maxBytes].
  Future<Uint8List> readBytes(ServerConfig server, String path, {int maxBytes = 512 * 1024 * 1024}) => _guard(server, (sftp) async {
        final st = await sftp.stat(path);
        if (st.isDirectory) throw const RemoteFileException('This is a folder.');
        final size = st.size ?? 0;
        if (size > maxBytes) {
          throw RemoteFileException('The file is too large for the browser (${size ~/ (1024 * 1024)} MB). Download it in the HomeOps app.');
        }
        final f = await sftp.open(path);
        try {
          return await f.readBytes();
        } finally {
          await f.close();
        }
      });

  /// Reads a text file for editing. Refuses binary or very large files.
  Future<RemoteTextFile> readText(ServerConfig server, String path) => _guard(server, (sftp) async {
        final st = await sftp.stat(path);
        if (st.isDirectory) throw const RemoteFileException('This is a folder.');
        final size = st.size ?? 0;
        if (size > TextDetect.maxEditableBytes) {
          throw RemoteFileException('The file is too large to edit (${size ~/ 1024} KB). Download it instead.');
        }
        final f = await sftp.open(path);
        try {
          final bytes = await f.readBytes();
          final sample = bytes.length > 8192 ? Uint8List.sublistView(bytes, 0, 8192) : bytes;
          if (!TextDetect.looksLikeText(sample)) {
            throw const RemoteFileException('This looks like a binary file and cannot be edited as text.');
          }
          String text;
          try {
            text = utf8.decode(bytes);
          } on FormatException {
            throw const RemoteFileException('The file is not valid UTF-8 text and cannot be edited safely.');
          }
          final crlf = text.contains('\r\n');
          return RemoteTextFile(
            path: path,
            content: crlf ? text.replaceAll('\r\n', '\n') : text,
            size: bytes.length,
            modified: st.modifyTime == null ? null : DateTime.fromMillisecondsSinceEpoch(st.modifyTime! * 1000),
            mode: st.mode?.value,
            hadCrlf: crlf,
          );
        } finally {
          await f.close();
        }
      });

  /// Saves text atomically: write a temporary file next to the original,
  /// verify its size, copy permissions, then rename over the original.
  ///
  /// When [original] is given and the remote file changed since it was opened
  /// (size or mtime), a [RemoteFileException] is thrown unless [force].
  Future<RemoteTextFile> writeText(
    ServerConfig server,
    String path,
    String content, {
    RemoteTextFile? original,
    bool force = false,
  }) async {
    final text = (original?.hadCrlf ?? false) ? content.replaceAll('\n', '\r\n') : content;
    final bytes = Uint8List.fromList(utf8.encode(text));
    final dir = RemotePath.parent(path);
    final tmp = RemotePath.join(dir, '.${RemotePath.basename(path)}.homeops-${_rand()}');
    final result = await _guard(server, (sftp) async {
      int? mode = original?.mode;
      try {
        final st = await sftp.stat(path);
        mode ??= st.mode?.value;
        if (original != null && !force) {
          final mtime = st.modifyTime == null ? null : DateTime.fromMillisecondsSinceEpoch(st.modifyTime! * 1000);
          if (st.size != original.size || (mtime != null && original.modified != null && mtime != original.modified)) {
            throw const RemoteFileException(
              'The file was changed on the server after you opened it. Reload it or save again to overwrite.',
            );
          }
        }
      } on SftpStatusError catch (e) {
        if (e.code != 2) rethrow;
      }
      final f = await sftp.open(tmp, mode: SftpFileOpenMode.create | SftpFileOpenMode.exclusive | SftpFileOpenMode.write);
      try {
        await f.writeBytes(bytes);
      } finally {
        await f.close();
      }
      try {
        final written = await sftp.stat(tmp);
        if (written.size != bytes.length) {
          throw RemoteFileException('Verification failed: wrote ${written.size} of ${bytes.length} bytes.');
        }
        if (mode != null) await sftp.setStat(tmp, SftpFileAttrs(mode: SftpFileMode.value(mode & 0xFFF)));
        await sftp.rename(tmp, path);
      } catch (_) {
        try {
          await sftp.remove(tmp);
        } catch (_) {}
        rethrow;
      }
      final st = await sftp.stat(path);
      return RemoteTextFile(
        path: path,
        content: content,
        size: st.size ?? bytes.length,
        modified: st.modifyTime == null ? null : DateTime.fromMillisecondsSinceEpoch(st.modifyTime! * 1000),
        mode: st.mode?.value,
        hadCrlf: original?.hadCrlf ?? false,
      );
    });
    _log(server, 'Saved', path);
    return result;
  }

  /// SHA-256 of a remote file computed on the server (`sha256sum`).
  Future<String?> remoteSha256(ServerConfig server, String path) async {
    final r = await _connections.of(server).run('sha256sum -- ${shQuote(path)}', timeout: const Duration(minutes: 10));
    if (!r.ok) return null;
    final h = r.stdout.trim().split(RegExp(r'\s+')).first;
    return RegExp(r'^[a-f0-9]{64}$').hasMatch(h) ? h : null;
  }

  void _log(ServerConfig server, String action, String target) => _activity.record(
        category: ActivityCategory.file,
        action: action,
        outcome: ActivityOutcome.success,
        server: server,
        target: target,
      );

  static final _random = math.Random.secure();
  static String _rand() => List.generate(8, (_) => _random.nextInt(36).toRadixString(36)).join();

  static RemoteEntry _entry(String path, String name, SftpFileAttrs a, String? longname) {
    final type = a.isDirectory
        ? RemoteEntryType.directory
        : a.isSymbolicLink
            ? RemoteEntryType.symlink
            : a.isFile
                ? RemoteEntryType.file
                : RemoteEntryType.other;
    String? owner;
    String? group;
    if (longname != null && longname.isNotEmpty) {
      final p = longname.trim().split(RegExp(r'\s+'));
      if (p.length >= 4) {
        owner = p[2];
        group = p[3];
      }
    }
    return RemoteEntry(
      name: name,
      path: path,
      type: type,
      size: a.size,
      mode: a.mode == null ? null : a.mode!.value & 0xFFF,
      modified: a.modifyTime == null ? null : DateTime.fromMillisecondsSinceEpoch(a.modifyTime! * 1000),
      accessed: a.accessTime == null ? null : DateTime.fromMillisecondsSinceEpoch(a.accessTime! * 1000),
      uid: a.userID,
      gid: a.groupID,
      owner: owner,
      group: group,
    );
  }
}
