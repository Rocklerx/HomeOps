import '../../models/remote_file.dart';

/// Warnings for operations on system locations and privileged files.
abstract final class PathSafety {
  static const List<String> _systemPrefixes = [
    '/bin',
    '/boot',
    '/dev',
    '/etc',
    '/lib',
    '/lib32',
    '/lib64',
    '/libx32',
    '/proc',
    '/root',
    '/run',
    '/sbin',
    '/sys',
    '/usr',
    '/var/lib',
    '/var/log',
    '/snap',
  ];

  static const List<String> _criticalFiles = [
    '/etc/passwd',
    '/etc/shadow',
    '/etc/group',
    '/etc/gshadow',
    '/etc/sudoers',
    '/etc/fstab',
    '/etc/hosts',
    '/etc/ssh/sshd_config',
    '/etc/crypttab',
  ];

  /// Returns a warning when [path] is inside a system location, or null.
  static String? warningFor(String path) {
    final p = RemotePath.normalize(path);
    if (p == '/') return 'This is the root of the filesystem.';
    if (_criticalFiles.contains(p) || p.startsWith('/etc/sudoers.d/')) {
      return '$p is a critical system file. Mistakes here can lock you out of the server.';
    }
    if (p.endsWith('/.ssh/authorized_keys') || p.endsWith('/.ssh') || p.contains('/.ssh/')) {
      return 'This affects SSH access. A mistake can lock you out of the server.';
    }
    for (final prefix in _systemPrefixes) {
      if (p == prefix || p.startsWith('$prefix/')) {
        return '$p is inside the system directory $prefix. Changing it can break the operating system.';
      }
    }
    return null;
  }

  /// Paths that must never be deleted recursively from the UI.
  static bool isProtectedFromDeletion(String path) {
    final p = RemotePath.normalize(path);
    if (p == '/') return true;
    const exact = ['/bin', '/boot', '/dev', '/etc', '/home', '/lib', '/lib64', '/proc', '/root', '/run', '/sbin', '/sys', '/usr', '/var'];
    return exact.contains(p);
  }
}

/// Heuristics to decide whether a file can be edited as text.
abstract final class TextDetect {
  static const int maxEditableBytes = 5 * 1024 * 1024;

  static const Set<String> _binaryExtensions = {
    'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'ico', 'heic', 'tif', 'tiff', 'raw', 'cr2', 'nef', 'dng',
    'mp3', 'flac', 'wav', 'ogg', 'm4a', 'aac', 'mp4', 'mkv', 'avi', 'mov', 'webm', 'm4v', 'ts',
    'zip', 'gz', 'tgz', 'bz2', 'xz', 'zst', '7z', 'rar', 'tar', 'iso', 'img', 'qcow2', 'vmdk', 'vdi',
    'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt', 'ods',
    'exe', 'dll', 'so', 'o', 'a', 'bin', 'deb', 'rpm', 'apk', 'jar', 'class', 'pyc', 'wasm',
    'db', 'sqlite', 'sqlite3', 'kdbx', 'gpg', 'p12', 'pfx', 'der',
  };

  static bool hasBinaryExtension(String name) {
    final i = name.lastIndexOf('.');
    if (i < 0) return false;
    return _binaryExtensions.contains(name.substring(i + 1).toLowerCase());
  }

  /// True when [sample] (the first bytes of a file) looks like text:
  /// no NUL bytes and mostly printable or whitespace characters.
  static bool looksLikeText(List<int> sample) {
    if (sample.isEmpty) return true;
    var control = 0;
    for (final b in sample) {
      if (b == 0) return false;
      if (b < 7 || (b > 13 && b < 32 && b != 27)) control++;
    }
    return control * 100 / sample.length < 5;
  }
}
