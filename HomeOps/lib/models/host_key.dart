import 'package:flutter/foundation.dart';

import 'server.dart';

/// A host key the user explicitly approved for a server.
@immutable
class KnownHostKey {
  const KnownHostKey({
    required this.serverId,
    required this.keyType,
    required this.fingerprint,
    required this.approvedAt,
    required this.lastSeenAt,
    this.lastAddress,
  });

  final String serverId;
  final String keyType;

  /// OpenSSH style `SHA256:<base64>` fingerprint.
  final String fingerprint;
  final DateTime approvedAt;
  final DateTime lastSeenAt;
  final String? lastAddress;

  bool matches(String type, String fp) => keyType == type && fingerprint == fp;

  Map<String, Object?> toRow() => {
        'server_id': serverId,
        'key_type': keyType,
        'fingerprint': fingerprint,
        'approved_at': approvedAt.millisecondsSinceEpoch,
        'last_seen_at': lastSeenAt.millisecondsSinceEpoch,
        'last_address': lastAddress,
      };

  factory KnownHostKey.fromRow(Map<String, Object?> r) => KnownHostKey(
        serverId: r['server_id']! as String,
        keyType: r['key_type']! as String,
        fingerprint: r['fingerprint']! as String,
        approvedAt: DateTime.fromMillisecondsSinceEpoch(r['approved_at']! as int),
        lastSeenAt: DateTime.fromMillisecondsSinceEpoch(r['last_seen_at']! as int),
        lastAddress: r['last_address'] as String?,
      );
}

/// Presented to the user when a server shows an unknown or changed key.
@immutable
class HostKeyPrompt {
  const HostKeyPrompt({
    required this.server,
    required this.address,
    required this.keyType,
    required this.fingerprint,
    this.known,
  });

  final ServerConfig server;
  final String address;
  final String keyType;
  final String fingerprint;

  /// The previously approved key when this prompt is about a changed key.
  final KnownHostKey? known;

  bool get isChange => known != null;
}

/// Result of user decision for a [HostKeyPrompt].
enum HostKeyDecision { reject, trust }
