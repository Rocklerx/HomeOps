import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'gzip_io.dart' if (dart.library.js_interop) 'gzip_web.dart';

import 'package:crypto/crypto.dart';
import 'package:pinenacl/x25519.dart' show EncryptedMessage, SecretBox;
import 'package:pointycastle/export.dart' show Argon2BytesGenerator, Argon2Parameters;

/// End-to-end encryption of the Google Drive sync.
///
/// * A random 32-byte data key encrypts every synced file with NaCl
///   secretbox (XSalsa20-Poly1305, a fresh random 24-byte nonce per file).
///   Google only ever stores encrypted bytes.
/// * The data key is uploaded only wrapped (encrypted) with a key derived
///   from the user's sync passphrase with Argon2id. A device that knows the
///   passphrase unwraps the data key once and keeps it in the operating
///   system's secure storage.
/// * The passphrase itself is never stored or uploaded. Lost passphrase =
///   the synced copy cannot be read (each device keeps its own data).
class SyncDecryptError implements Exception {
  const SyncDecryptError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Argon2id parameters, stored next to the wrapped key.
class KdfParams {
  const KdfParams({required this.salt, this.memoryKiB = 19456, this.iterations = 2, this.lanes = 1});

  /// OWASP's minimum recommendation for Argon2id (19 MiB, 2 passes, 1 lane):
  /// strong against guessing, still a few seconds on an older tablet.
  factory KdfParams.generate() => KdfParams(salt: SyncCrypto.randomBytes(16));

  final Uint8List salt;
  final int memoryKiB;
  final int iterations;
  final int lanes;

  Map<String, Object?> toJson() => {
        'alg': 'argon2id',
        'v': 19,
        'm': memoryKiB,
        't': iterations,
        'p': lanes,
        'salt': base64.encode(salt),
      };

  factory KdfParams.fromJson(Map<String, Object?> j) {
    if (j['alg'] != 'argon2id') throw SyncDecryptError('Unknown key derivation "${j['alg']}".');
    int i(String k, int min, int max) {
      final v = j[k];
      if (v is! int || v < min || v > max) throw SyncDecryptError('Invalid key derivation setting "$k".');
      return v;
    }

    return KdfParams(
      salt: base64.decode(j['salt']! as String),
      memoryKiB: i('m', 8192, 1 << 20),
      iterations: i('t', 1, 20),
      lanes: i('p', 1, 8),
    );
  }
}

abstract final class SyncCrypto {
  static final _random = math.Random.secure();
  static final Uint8List _magic = Uint8List.fromList(ascii.encode('HOS1'));

  static Uint8List randomBytes(int n) => Uint8List.fromList(List<int>.generate(n, (_) => _random.nextInt(256)));

  /// Argon2id(passphrase) in a background isolate (takes a few seconds).
  static Future<Uint8List> deriveKey(String passphrase, KdfParams p) {
    final salt = Uint8List.fromList(p.salt);
    final m = p.memoryKiB, t = p.iterations, l = p.lanes;
    final pw = Uint8List.fromList(utf8.encode(passphrase));
    // Browsers have no isolates for Dart code: there it runs on the page.
    if (kIsWeb) return Future(() => argon2id(pw, salt, memoryKiB: m, iterations: t, lanes: l));
    return Isolate.run(() => argon2id(pw, salt, memoryKiB: m, iterations: t, lanes: l));
  }

  static Uint8List argon2id(Uint8List password, Uint8List salt, {required int memoryKiB, required int iterations, required int lanes}) {
    final params = Argon2Parameters(
      Argon2Parameters.ARGON2_id,
      salt,
      desiredKeyLength: 32,
      iterations: iterations,
      memory: memoryKiB,
      lanes: lanes,
      version: Argon2Parameters.ARGON2_VERSION_13,
    );
    final gen = Argon2BytesGenerator()..init(params);
    return gen.process(password);
  }

  /// Encrypts [plain] with [key]: "HOS1" + nonce + secretbox.
  static Uint8List seal(Uint8List key, Uint8List plain) {
    _checkKey(key);
    final msg = SecretBox(key).encrypt(plain);
    final body = Uint8List.fromList(msg);
    final out = Uint8List(_magic.length + body.length)
      ..setAll(0, _magic)
      ..setAll(_magic.length, body);
    return out;
  }

  /// Decrypts data made by [seal]. Throws [SyncDecryptError] when the key
  /// is wrong or the data was changed.
  static Uint8List open(Uint8List key, Uint8List sealed) {
    _checkKey(key);
    if (sealed.length < _magic.length + EncryptedMessage.nonceLength + 16) {
      throw const SyncDecryptError('The synced data is incomplete.');
    }
    for (var i = 0; i < _magic.length; i++) {
      if (sealed[i] != _magic[i]) throw const SyncDecryptError('This is not HomeOps sync data.');
    }
    try {
      final msg = EncryptedMessage.fromList(Uint8List.sublistView(sealed, _magic.length));
      return SecretBox(key).decrypt(msg);
    } catch (_) {
      throw const SyncDecryptError('The synced data could not be decrypted (wrong key or damaged data).');
    }
  }

  /// JSON -> gzip -> sealed.
  static Uint8List sealJson(Uint8List key, Object json) =>
      seal(key, Uint8List.fromList(gzipEncode(utf8.encode(jsonEncode(json)))));

  static Object? openJson(Uint8List key, Uint8List sealed) {
    final plain = open(key, sealed);
    try {
      return jsonDecode(utf8.decode(gzipDecode(plain)));
    } catch (_) {
      throw const SyncDecryptError('The synced data is damaged.');
    }
  }

  /// Short public identifier of a data key (to notice a reset elsewhere).
  static String keyId(Uint8List key) => sha256.convert([...ascii.encode('homeops-key-id'), ...key]).toString().substring(0, 16);

  static void _checkKey(Uint8List key) {
    if (key.length != 32) throw ArgumentError('Sync keys are 32 bytes.');
  }
}

/// The unencrypted description file on Google Drive: how to turn the
/// passphrase into the key that unwraps the data key.
class SyncMeta {
  const SyncMeta({required this.kdf, required this.wrappedKey, required this.keyId, required this.created});

  final KdfParams kdf;

  /// The data key, sealed with the passphrase key.
  final Uint8List wrappedKey;
  final String keyId;
  final DateTime created;

  static const fileName = 'homeops-sync-meta.json';

  /// New data key protected by [passphrase]. Returns the meta file and the
  /// plain data key.
  static Future<(SyncMeta, Uint8List)> create(String passphrase) async {
    final dataKey = SyncCrypto.randomBytes(32);
    final kdf = KdfParams.generate();
    final kek = await SyncCrypto.deriveKey(passphrase, kdf);
    return (
      SyncMeta(kdf: kdf, wrappedKey: SyncCrypto.seal(kek, dataKey), keyId: SyncCrypto.keyId(dataKey), created: DateTime.now().toUtc()),
      dataKey,
    );
  }

  /// The data key, or [SyncDecryptError] for a wrong passphrase.
  Future<Uint8List> unlock(String passphrase) async {
    final kek = await SyncCrypto.deriveKey(passphrase, kdf);
    try {
      final key = SyncCrypto.open(kek, wrappedKey);
      if (key.length != 32 || SyncCrypto.keyId(key) != keyId) throw const SyncDecryptError('x');
      return key;
    } on SyncDecryptError {
      throw const SyncDecryptError('Wrong sync passphrase.');
    }
  }

  /// Same data key, new passphrase.
  static Future<SyncMeta> rewrap(Uint8List dataKey, String newPassphrase, {DateTime? created}) async {
    final kdf = KdfParams.generate();
    final kek = await SyncCrypto.deriveKey(newPassphrase, kdf);
    return SyncMeta(
      kdf: kdf,
      wrappedKey: SyncCrypto.seal(kek, dataKey),
      keyId: SyncCrypto.keyId(dataKey),
      created: created ?? DateTime.now().toUtc(),
    );
  }

  Map<String, Object?> toJson() => {
        'app': 'HomeOps',
        'format': 1,
        'kdf': kdf.toJson(),
        'wrappedKey': base64.encode(wrappedKey),
        'keyId': keyId,
        'created': created.toIso8601String(),
      };

  factory SyncMeta.fromJson(Map<String, Object?> j) {
    if (j['app'] != 'HomeOps' || j['format'] != 1) throw const SyncDecryptError('The synced data was made by an unknown app version.');
    return SyncMeta(
      kdf: KdfParams.fromJson((j['kdf']! as Map).cast<String, Object?>()),
      wrappedKey: base64.decode(j['wrappedKey']! as String),
      keyId: j['keyId']! as String,
      created: DateTime.tryParse('${j['created']}') ?? DateTime.now().toUtc(),
    );
  }
}
