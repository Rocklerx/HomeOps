/// Input validation used at trust boundaries (UI input and remote listings).
abstract final class Validators {
  static final RegExp _hostname = RegExp(
    r'^(?=.{1,253}$)([A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?)(\.[A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?)*\.?$',
  );
  static final RegExp _ipv4 = RegExp(
    r'^((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)$',
  );
  static final RegExp _ipv6 = RegExp(r'^[0-9A-Fa-f:.]+(%[A-Za-z0-9_.-]+)?$');
  static final RegExp _digitsAndDots = RegExp(r'^[0-9.]+$');
  static final RegExp _username = RegExp(r'^[A-Za-z0-9._][A-Za-z0-9._-]{0,63}\$?$');
  static final RegExp _unit = RegExp(r'^[A-Za-z0-9:_.@\\-]{1,250}\.service$');
  static final RegExp _containerId = RegExp(r'^[a-f0-9]{12,64}$');
  static final RegExp _containerName = RegExp(r'^/?[A-Za-z0-9][A-Za-z0-9_.-]{0,254}$');

  static bool isIPv4(String v) => _ipv4.hasMatch(v);

  static bool isIPv6(String v) => v.contains(':') && _ipv6.hasMatch(v);

  /// Accepts host names, fully qualified names, IPv4 and IPv6 literals.
  static bool isHost(String v) {
    final s = v.trim();
    if (s.isEmpty || s.length > 253) return false;
    if (isIPv4(s)) return true;
    // Something made only of digits and dots is meant as an IPv4 address,
    // so an invalid one must not be accepted as a host name.
    if (_digitsAndDots.hasMatch(s)) return false;
    return isIPv6(s) || _hostname.hasMatch(s);
  }

  static bool isPort(int? port) => port != null && port > 0 && port < 65536;

  static bool isUsername(String v) => _username.hasMatch(v);

  /// systemd service unit names as listed by `systemctl`.
  static bool isServiceUnit(String v) =>
      _unit.hasMatch(v) && !v.startsWith('-') && !v.contains('..');

  static bool isContainerId(String v) => _containerId.hasMatch(v);

  static bool isContainerName(String v) => _containerName.hasMatch(v);

  /// Returns an error message or null for form fields.
  static String? hostField(String? v) {
    if (v == null || v.trim().isEmpty) return 'Enter a host name or IP address';
    if (!isHost(v.trim())) return 'Not a valid host name or IP address';
    return null;
  }

  static String? portField(String? v) {
    final p = int.tryParse((v ?? '').trim());
    if (!isPort(p)) return 'Port must be between 1 and 65535';
    return null;
  }

  static String? usernameField(String? v) {
    if (v == null || v.trim().isEmpty) return 'Enter the SSH user name';
    if (!isUsername(v.trim())) return 'User name contains unsupported characters';
    return null;
  }

  static String? requiredField(String? v, String label) {
    if (v == null || v.trim().isEmpty) return '$label is required';
    return null;
  }

  /// Validates a single remote file name (no path separators).
  static String? fileNameField(String? v) {
    final s = v ?? '';
    if (s.trim().isEmpty) return 'Enter a name';
    if (s.contains('/') || s.contains('\u0000')) {
      return 'Names cannot contain "/"';
    }
    if (s == '.' || s == '..') return 'Reserved name';
    if (s.length > 255) return 'Name is too long';
    return null;
  }
}
