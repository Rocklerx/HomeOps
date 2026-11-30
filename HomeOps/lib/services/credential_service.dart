import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:pinenacl/ed25519.dart' as ed25519;
import 'package:uuid/uuid.dart';

import '../data/repositories.dart';
import '../data/secret_store.dart';
import '../models/connection.dart';
import '../models/server.dart';

/// Resolved credentials for one connection attempt. Lives only in memory for
/// the duration of the attempt.
class ResolvedCredentials {
  const ResolvedCredentials({this.password, this.identities});
  final String? password;
  final List<SSHKeyPair>? identities;
}

/// Manages SSH passwords, private keys and sudo passwords. Secret material is
/// written only to [SecretStore]; SQLite keeps non-secret key metadata.
class CredentialService {
  CredentialService(this._secrets, this._keys);

  final SecretStore _secrets;
  final KeyRepository _keys;
  static const _uuid = Uuid();

  // ---- passwords -------------------------------------------------------

  Future<void> setServerPassword(String serverId, String? password) async {
    if (password == null || password.isEmpty) {
      await _secrets.delete(SecretKeys.serverPassword(serverId));
    } else {
      await _secrets.write(SecretKeys.serverPassword(serverId), password);
    }
  }

  Future<bool> hasServerPassword(String serverId) => _secrets.contains(SecretKeys.serverPassword(serverId));

  Future<void> setSudoPassword(String serverId, String? password) async {
    if (password == null || password.isEmpty) {
      await _secrets.delete(SecretKeys.serverSudoPassword(serverId));
    } else {
      await _secrets.write(SecretKeys.serverSudoPassword(serverId), password);
    }
  }

  Future<bool> hasSudoPassword(String serverId) => _secrets.contains(SecretKeys.serverSudoPassword(serverId));

  /// The sudo password for [server]: an explicit sudo password if stored,
  /// otherwise the login password (common for single-user homelab servers).
  Future<String?> sudoPassword(ServerConfig server) async {
    final explicit = await _secrets.read(SecretKeys.serverSudoPassword(server.id));
    if (explicit != null && explicit.isNotEmpty) return explicit;
    if (server.authMethod == AuthMethod.password) {
      return _secrets.read(SecretKeys.serverPassword(server.id));
    }
    return null;
  }

  Future<void> deleteServerSecrets(String serverId) async {
    await _secrets.delete(SecretKeys.serverPassword(serverId));
    await _secrets.delete(SecretKeys.serverSudoPassword(serverId));
  }

  // ---- keys ------------------------------------------------------------

  List<SshKeyInfo> listKeys() => _keys.all();

  SshKeyInfo? key(String id) => _keys.get(id);

  /// Validates and stores a private key in PEM / OpenSSH format.
  /// Throws [ConnectionFailure] with [FailureKind.keyInvalid] on bad input.
  Future<SshKeyInfo> importKey({required String label, required String pem, String? passphrase}) async {
    final trimmed = pem.trim();
    late final List<SSHKeyPair> pairs;
    bool encrypted;
    try {
      encrypted = SSHKeyPair.isEncryptedPem(trimmed);
      if (encrypted && (passphrase == null || passphrase.isEmpty)) {
        throw const ConnectionFailure(FailureKind.keyInvalid, 'This key is encrypted. Enter its passphrase.');
      }
      pairs = SSHKeyPair.fromPem(trimmed, encrypted ? passphrase : null);
    } on ConnectionFailure {
      rethrow;
    } on SSHKeyDecryptError {
      throw const ConnectionFailure(FailureKind.keyInvalid, 'Wrong passphrase for this key.');
    } catch (e) {
      throw ConnectionFailure(
        FailureKind.keyInvalid,
        'Unsupported or malformed private key. Use an OpenSSH, PEM RSA or EC private key.',
        detail: e.runtimeType.toString(),
      );
    }
    if (pairs.isEmpty) {
      throw const ConnectionFailure(FailureKind.keyInvalid, 'No private key found in the input.');
    }
    final pair = pairs.first;
    final info = _describe(pair, label: label, hasPassphrase: encrypted);
    await _secrets.write(SecretKeys.privateKey(info.id), trimmed);
    if (encrypted) await _secrets.write(SecretKeys.keyPassphrase(info.id), passphrase!);
    _keys.insert(info);
    return info;
  }

  /// Generates a new Ed25519 key pair and stores it. Returns the metadata
  /// including the public key to add to `~/.ssh/authorized_keys`.
  Future<SshKeyInfo> generateEd25519({required String label}) async {
    final signing = ed25519.SigningKey.generate();
    final publicKey = Uint8List.fromList(signing.verifyKey.asTypedList);
    final privateKey = Uint8List.fromList(signing.asTypedList);
    final pair = OpenSSHEd25519KeyPair(publicKey, privateKey, label.isEmpty ? 'homeops' : 'homeops-$label');
    final pem = pair.toPem();
    final info = _describe(pair, label: label, hasPassphrase: false);
    await _secrets.write(SecretKeys.privateKey(info.id), pem);
    _keys.insert(info);
    return info;
  }

  Future<void> deleteKey(String id) async {
    if (_keys.usageCount(id) > 0) {
      throw StateError('This key is used by one or more servers.');
    }
    await _secrets.delete(SecretKeys.privateKey(id));
    await _secrets.delete(SecretKeys.keyPassphrase(id));
    _keys.delete(id);
  }

  /// Exports the private key PEM (user-initiated backup only).
  Future<String?> exportPrivateKey(String id) => _secrets.read(SecretKeys.privateKey(id));

  SshKeyInfo _describe(SSHKeyPair pair, {required String label, required bool hasPassphrase}) {
    final blob = pair.toPublicKey().encode();
    final type = SSHHostKey.getType(blob);
    final fp = 'SHA256:${base64.encode(sha256.convert(blob).bytes).replaceAll('=', '')}';
    final comment = label.trim().isEmpty ? 'homeops' : label.trim().replaceAll(RegExp(r'\s+'), '-');
    return SshKeyInfo(
      id: _uuid.v4(),
      label: label.trim().isEmpty ? type : label.trim(),
      keyType: type,
      publicKey: '$type ${base64.encode(blob)} $comment',
      fingerprint: fp,
      hasPassphrase: hasPassphrase,
      createdAt: DateTime.now(),
    );
  }

  // ---- resolution ------------------------------------------------------

  /// Loads what is needed to authenticate as [server]. Throws a
  /// [ConnectionFailure] when the configured credentials are missing.
  Future<ResolvedCredentials> resolve(ServerConfig server) async {
    switch (server.authMethod) {
      case AuthMethod.password:
        final pw = await _secrets.read(SecretKeys.serverPassword(server.id));
        if (pw == null || pw.isEmpty) {
          throw const ConnectionFailure(
            FailureKind.credentialsMissing,
            'No password is stored for this server. Edit the server to enter one.',
          );
        }
        return ResolvedCredentials(password: pw);
      case AuthMethod.key:
        final keyId = server.keyId;
        if (keyId == null) {
          throw const ConnectionFailure(
            FailureKind.credentialsMissing,
            'No SSH key is selected for this server. Edit the server to choose one.',
          );
        }
        final pem = await _secrets.read(SecretKeys.privateKey(keyId));
        if (pem == null) {
          throw const ConnectionFailure(
            FailureKind.credentialsMissing,
            'The selected SSH key is missing from secure storage. Re-import it in Settings > Security > SSH keys.',
          );
        }
        final passphrase = await _secrets.read(SecretKeys.keyPassphrase(keyId));
        try {
          final pairs = SSHKeyPair.fromPem(pem, passphrase);
          // A stored password (if any) is offered as a fallback method.
          final pw = await _secrets.read(SecretKeys.serverPassword(server.id));
          return ResolvedCredentials(identities: pairs, password: pw);
        } on SSHKeyDecryptError {
          throw const ConnectionFailure(FailureKind.keyInvalid, 'The stored passphrase does not unlock the SSH key.');
        } catch (e) {
          throw ConnectionFailure(FailureKind.keyInvalid, 'The stored SSH key could not be loaded.',
              detail: e.runtimeType.toString());
        }
    }
  }
}
