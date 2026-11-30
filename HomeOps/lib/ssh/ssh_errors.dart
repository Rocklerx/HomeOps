import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';

import '../core/redactor.dart';
import '../models/connection.dart';

/// Outcome of the host key check performed during a connection attempt.
enum HostKeyVerdict { notChecked, trusted, unknown, mismatch }

/// Maps any exception raised while connecting or running commands to a
/// user-facing [ConnectionFailure]. Messages never include secrets.
ConnectionFailure classifySshError(
  Object error, {
  String? address,
  HostKeyVerdict hostKey = HostKeyVerdict.notChecked,
}) {
  final where = address == null ? '' : ' ($address)';
  if (error is ConnectionFailure) return error;

  if (hostKey == HostKeyVerdict.mismatch) {
    return ConnectionFailure(
      FailureKind.hostKeyChanged,
      'The server$where presented a DIFFERENT host key than the one you approved. '
      'This can mean the server was reinstalled, or that someone is intercepting the connection. '
      'The connection was blocked.',
    );
  }
  if (hostKey == HostKeyVerdict.unknown) {
    return ConnectionFailure(
      FailureKind.hostKeyUnknown,
      'The host key of this server$where has not been approved yet. Verify its fingerprint to continue.',
    );
  }

  final detail = Redactor.redact(error.toString());
  if (error is SSHSocketError) {
    return classifySshError(error.error, address: address, hostKey: hostKey);
  }
  if (error is SSHAuthFailError) {
    return ConnectionFailure(
      FailureKind.authFailed,
      'Authentication failed$where. The server rejected the user name, password or key.',
      detail: detail,
    );
  }
  if (error is SSHAuthAbortError) {
    final reason = error.reason;
    if (reason != null) return classifySshError(reason, address: address, hostKey: hostKey);
    return ConnectionFailure(FailureKind.unreachable, 'The connection was lost during login$where.', detail: detail);
  }
  if (error is SSHKeyDecryptError) {
    return const ConnectionFailure(FailureKind.keyInvalid, 'The SSH key passphrase is wrong.');
  }
  if (error is SSHKeyDecodeError) {
    return ConnectionFailure(FailureKind.keyInvalid, 'The SSH key could not be read.', detail: detail);
  }
  if (error is SSHHostkeyError) {
    return ConnectionFailure(FailureKind.protocol, 'Host key verification failed$where.', detail: detail);
  }
  if (error is TimeoutException) {
    return ConnectionFailure(FailureKind.timeout, 'Timed out connecting to the server$where.', detail: detail);
  }
  if (error is SocketException) {
    final msg = error.message.toLowerCase();
    final os = (error.osError?.message ?? '').toLowerCase();
    final code = error.osError?.errorCode;
    if (msg.contains('failed host lookup') || os.contains('no such host') || os.contains('name or service')) {
      return ConnectionFailure(
        FailureKind.unreachable,
        'The host name could not be resolved$where. Check the address or your DNS / Tailscale connection.',
        detail: detail,
      );
    }
    if (os.contains('refused') || code == 10061 || code == 111) {
      return ConnectionFailure(
        FailureKind.unreachable,
        'Connection refused$where. The server is up but SSH is not listening on that port.',
        detail: detail,
      );
    }
    if (msg.contains('timed out') || os.contains('timed out') || code == 10060 || code == 110) {
      return ConnectionFailure(FailureKind.timeout, 'The server did not respond$where.', detail: detail);
    }
    if (os.contains('unreachable') || code == 10065 || code == 10051 || code == 113 || code == 101) {
      return ConnectionFailure(FailureKind.unreachable, 'No route to the server$where.', detail: detail);
    }
    return ConnectionFailure(FailureKind.unreachable, 'Network error$where.', detail: detail);
  }
  if (error is SSHDisconnectError) {
    return ConnectionFailure(FailureKind.protocol, 'The server closed the connection$where: ${error.message}');
  }
  if (error is SSHHandshakeError) {
    final m = error.message.toLowerCase();
    if (m.contains('timeout') || m.contains('timed out')) {
      return ConnectionFailure(FailureKind.timeout, 'SSH handshake timed out$where.', detail: detail);
    }
    return ConnectionFailure(
      FailureKind.protocol,
      'SSH handshake failed$where. The server may not support the required algorithms.',
      detail: detail,
    );
  }
  if (error is SSHChannelOpenError || error is SSHChannelRequestError) {
    return ConnectionFailure(FailureKind.protocol, 'The server refused to open a session channel$where.', detail: detail);
  }
  if (error is SSHStateError || error is SSHPacketError || error is SSHInternalError) {
    final m = detail.toLowerCase();
    if (m.contains('timeout') || m.contains('timed out')) {
      return ConnectionFailure(FailureKind.timeout, 'The SSH connection timed out$where.', detail: detail);
    }
    return ConnectionFailure(FailureKind.protocol, 'SSH protocol error$where.', detail: detail);
  }
  if (error is SftpStatusError) {
    return ConnectionFailure(FailureKind.unknown, sftpMessage(error), detail: detail);
  }
  return ConnectionFailure(FailureKind.unknown, 'Unexpected error$where.', detail: detail);
}

/// Human message for SFTP status codes (RFC draft-ietf-secsh-filexfer-02).
String sftpMessage(SftpStatusError e) {
  switch (e.code) {
    case 2:
      return 'No such file or directory.';
    case 3:
      return 'Permission denied.';
    case 4:
      final m = e.message.trim();
      return m.isEmpty || m.toLowerCase() == 'failure' ? 'The server reported a failure.' : m;
    case 8:
      return 'The server does not support this operation.';
    default:
      return e.message.isEmpty ? 'SFTP error ${e.code}.' : e.message;
  }
}
