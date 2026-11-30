import 'package:flutter/foundation.dart';

enum ConnectionStatus {
  disconnected('Not connected'),
  connecting('Connecting'),
  connected('Online'),
  hostKeyUnknown('Host key approval needed'),
  hostKeyChanged('Host key changed'),
  authFailed('Authentication failed'),
  unreachable('Offline'),
  failed('Connection error');

  const ConnectionStatus(this.label);
  final String label;

  bool get isOnline => this == ConnectionStatus.connected;

  /// States that need the user to act (credentials, host keys).
  bool get needsAttention =>
      this == ConnectionStatus.hostKeyUnknown ||
      this == ConnectionStatus.hostKeyChanged ||
      this == ConnectionStatus.authFailed;
}

enum FailureKind {
  unreachable,
  timeout,
  hostKeyUnknown,
  hostKeyChanged,
  authFailed,
  credentialsMissing,
  keyInvalid,
  protocol,
  permissionDenied,
  cancelled,
  unknown,
}

/// A classified connection or command failure with a user-facing message.
/// [detail] carries the (already redacted) technical cause for diagnostics.
class ConnectionFailure implements Exception {
  const ConnectionFailure(this.kind, this.message, {this.detail});

  final FailureKind kind;
  final String message;
  final String? detail;

  ConnectionStatus get status => switch (kind) {
        FailureKind.hostKeyUnknown => ConnectionStatus.hostKeyUnknown,
        FailureKind.hostKeyChanged => ConnectionStatus.hostKeyChanged,
        FailureKind.authFailed ||
        FailureKind.credentialsMissing ||
        FailureKind.keyInvalid =>
          ConnectionStatus.authFailed,
        FailureKind.unreachable || FailureKind.timeout => ConnectionStatus.unreachable,
        _ => ConnectionStatus.failed,
      };

  /// Whether retrying automatically can help. Security and credential
  /// problems require user action and are never retried in the background.
  bool get retryable =>
      kind == FailureKind.unreachable ||
      kind == FailureKind.timeout ||
      kind == FailureKind.protocol ||
      kind == FailureKind.unknown;

  @override
  String toString() => detail == null ? message : '$message ($detail)';
}

/// Snapshot of a server's connection state for the UI.
@immutable
class ConnectionInfo {
  const ConnectionInfo({
    required this.status,
    this.failure,
    this.address,
    this.since,
    this.lastSuccess,
    this.nextRetryAt,
    this.serverVersion,
    this.latencyMs,
  });

  const ConnectionInfo.initial() : this(status: ConnectionStatus.disconnected);

  final ConnectionStatus status;
  final ConnectionFailure? failure;

  /// Address used for the current/last connection.
  final String? address;

  /// When the current status began.
  final DateTime? since;
  final DateTime? lastSuccess;
  final DateTime? nextRetryAt;

  /// Remote SSH identification, e.g. `SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13`.
  final String? serverVersion;
  final int? latencyMs;

  ConnectionInfo copyWith({
    ConnectionStatus? status,
    ConnectionFailure? failure,
    bool clearFailure = false,
    String? address,
    DateTime? since,
    DateTime? lastSuccess,
    DateTime? nextRetryAt,
    bool clearNextRetry = false,
    String? serverVersion,
    int? latencyMs,
  }) =>
      ConnectionInfo(
        status: status ?? this.status,
        failure: clearFailure ? null : (failure ?? this.failure),
        address: address ?? this.address,
        since: since ?? this.since,
        lastSuccess: lastSuccess ?? this.lastSuccess,
        nextRetryAt: clearNextRetry ? null : (nextRetryAt ?? this.nextRetryAt),
        serverVersion: serverVersion ?? this.serverVersion,
        latencyMs: latencyMs ?? this.latencyMs,
      );
}
