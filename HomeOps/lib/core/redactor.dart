/// Removes secrets from text before it is logged, exported or displayed in
/// diagnostics. Pattern based masking is combined with an explicit registry of
/// secret values loaded at runtime (passwords, passphrases, API tokens).
abstract final class Redactor {
  static final Set<String> _secrets = <String>{};

  static final RegExp _pem = RegExp(
    r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----',
  );
  static final RegExp _tsKey = RegExp(r'tskey-[A-Za-z0-9_-]+');
  static final RegExp _bearer = RegExp(r'(bearer\s+)[A-Za-z0-9._~+/=-]+', caseSensitive: false);
  static final RegExp _assign = RegExp(
    r'((?:password|passwd|passphrase|secret|token|api[_-]?key)\s*[=:]\s*)("[^"]*"|\S+)',
    caseSensitive: false,
  );

  /// Registers a secret value so that it is masked wherever it appears.
  static void register(String? secret) {
    if (secret == null || secret.length < 4) return;
    _secrets.add(secret);
  }

  static void forget(String? secret) {
    if (secret == null) return;
    _secrets.remove(secret);
  }

  static String redact(String input) {
    var out = input.replaceAll(_pem, '[REDACTED PRIVATE KEY]');
    out = out.replaceAll(_tsKey, 'tskey-[REDACTED]');
    out = out.replaceAllMapped(_bearer, (m) => '${m[1]}[REDACTED]');
    out = out.replaceAllMapped(_assign, (m) => '${m[1]}[REDACTED]');
    for (final s in _secrets) {
      if (out.contains(s)) out = out.replaceAll(s, '[REDACTED]');
    }
    return out;
  }
}
