/// Static application metadata.
///
/// Keep [version] and [build] in sync with `pubspec.yaml`
/// (enforced by `test/core/core_test.dart`).
abstract final class AppInfo {
  static const String name = 'HomeOps';
  static const String version = '1.5.1';
  static const int build = 10;
  static const String fullVersion = '$version+$build';

  /// Identification string sent during the SSH version exchange
  /// (the part after `SSH-2.0-`). Must not contain spaces or dashes.
  static const String sshIdent = 'HomeOps_1.5.1';

  static const String description =
      'Agentless homelab management over SSH and SFTP.';
}
