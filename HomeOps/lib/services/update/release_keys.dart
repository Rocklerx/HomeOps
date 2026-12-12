import 'dart:convert';
import 'dart:typed_data';

import 'package:pinenacl/ed25519.dart' as ed;

/// The public keys of HomeOps releases (1.8.0). A release's SHA256SUMS.txt
/// is signed with the private key, which never leaves the owner's PC
/// (tool/release_key.dart); HomeOps installs only files whose checksum is
/// in a list signed with one of these keys. Pure Dart: the release tools use
/// it too.
abstract final class ReleaseKeys {
  /// Made on 12 Dec 2026 (the private seed: homeops-signing\release-ed25519.key
  /// on the owner's PC).
  static const keys = <String>['3EHeW/M9EOdMdFBN8rwrqvnaZ81SAIJcC1tiyQgz1ko='];

  /// Whether [signature] (the text of a .sig file: base64 of 64 bytes) is a
  /// signature of [message] by one of [keys] (or of [trusted] instead).
  static bool verify(List<int> message, List<int> signature, {List<String>? trusted}) {
    final Uint8List sig;
    try {
      sig = Uint8List.fromList(base64.decode(utf8.decode(signature).trim()));
    } catch (_) {
      return false;
    }
    if (sig.length != 64) return false;
    for (final k in trusted ?? keys) {
      final Uint8List pub;
      try {
        pub = Uint8List.fromList(base64.decode(k));
      } catch (_) {
        continue;
      }
      if (pub.length != 32) continue;
      try {
        if (ed.VerifyKey(pub).verify(signature: ed.Signature(sig), message: Uint8List.fromList(message))) return true;
      } catch (_) {
        // A wrong signature throws in pinenacl: not this key.
      }
    }
    return false;
  }
}
