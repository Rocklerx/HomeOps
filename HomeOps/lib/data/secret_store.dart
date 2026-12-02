import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/redactor.dart';

/// Abstraction over OS secure storage so services can be tested without
/// platform channels.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<bool> contains(String key) async => (await read(key)) != null;
}

/// Backed by the OS credential vault:
/// * Windows: DPAPI-protected file in the per-user app data directory.
/// * Android: AES-GCM with a key wrapped by the Android Keystore.
/// * iOS: Keychain (accessible after first unlock, this device only).
class OsSecretStore extends SecretStore {
  OsSecretStore()
      : _storage = const FlutterSecureStorage(
          aOptions: AndroidOptions(),
          iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
        );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) async {
    final v = await _storage.read(key: key);
    Redactor.register(v);
    return v;
  }

  @override
  Future<void> write(String key, String value) async {
    Redactor.register(value);
    await _storage.write(key: key, value: value);
  }

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Volatile store used in tests.
class MemorySecretStore extends SecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    Redactor.register(value);
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Key naming for secrets. Keeping this in one place makes audits easy.
abstract final class SecretKeys {
  static String serverPassword(String serverId) => 'server.$serverId.password';
  static String serverSudoPassword(String serverId) => 'server.$serverId.sudo';
  static String privateKey(String keyId) => 'sshkey.$keyId.pem';
  static String keyPassphrase(String keyId) => 'sshkey.$keyId.passphrase';
  static const String tailscaleApiToken = 'tailscale.api_token';
  static const String tailscaleOAuthSecret = 'tailscale.oauth_secret';

  /// Long-lived access token of the Home Assistant user "homeops".
  static const String homeAssistantToken = 'ha.token';

  /// 1.6.0: the password of the music server (Navidrome).
  static const String musicPassword = 'music.password';
}
