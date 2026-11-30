import 'package:flutter/foundation.dart';

enum RemoteEntryType { directory, file, symlink, other }

@immutable
class RemoteEntry {
  const RemoteEntry({
    required this.name,
    required this.path,
    required this.type,
    this.size,
    this.mode,
    this.modified,
    this.accessed,
    this.uid,
    this.gid,
    this.owner,
    this.group,
    this.linkTarget,
    this.linkTargetIsDirectory = false,
  });

  final String name;
  final String path;
  final RemoteEntryType type;
  final int? size;

  /// Permission bits (lower 12 bits of st_mode).
  final int? mode;
  final DateTime? modified;
  final DateTime? accessed;
  final int? uid;
  final int? gid;
  final String? owner;
  final String? group;
  final String? linkTarget;
  final bool linkTargetIsDirectory;

  bool get isDirectory => type == RemoteEntryType.directory;
  bool get isFile => type == RemoteEntryType.file;
  bool get isSymlink => type == RemoteEntryType.symlink;
  bool get isHidden => name.startsWith('.');

  /// Directories and links to directories can be navigated into.
  bool get isBrowsable => isDirectory || (isSymlink && linkTargetIsDirectory);

  String get extension {
    final i = name.lastIndexOf('.');
    return (i <= 0 || i == name.length - 1) ? '' : name.substring(i + 1).toLowerCase();
  }
}

/// Remote path helpers (always POSIX separators, independent of the client OS).
abstract final class RemotePath {
  static String join(String dir, String name) {
    if (dir.isEmpty) return name;
    if (dir.endsWith('/')) return '$dir$name';
    return '$dir/$name';
  }

  static String parent(String path) {
    if (path == '/' || path.isEmpty) return '/';
    final trimmed = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
    final i = trimmed.lastIndexOf('/');
    if (i <= 0) return '/';
    return trimmed.substring(0, i);
  }

  static String basename(String path) {
    final trimmed = path.length > 1 && path.endsWith('/') ? path.substring(0, path.length - 1) : path;
    final i = trimmed.lastIndexOf('/');
    return i < 0 ? trimmed : trimmed.substring(i + 1);
  }

  /// Normalizes `.` and `..` segments of an absolute path.
  static String normalize(String path) {
    final abs = path.startsWith('/');
    final parts = <String>[];
    for (final seg in path.split('/')) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') {
        if (parts.isNotEmpty) parts.removeLast();
        continue;
      }
      parts.add(seg);
    }
    final joined = parts.join('/');
    return abs ? '/$joined' : (joined.isEmpty ? '.' : joined);
  }

  /// Breadcrumb segments: `/a/b` -> [`/`, `/a`, `/a/b`].
  static List<String> crumbs(String path) {
    final norm = normalize(path);
    final out = <String>['/'];
    var acc = '';
    for (final seg in norm.split('/')) {
      if (seg.isEmpty) continue;
      acc = '$acc/$seg';
      out.add(acc);
    }
    return out;
  }
}
