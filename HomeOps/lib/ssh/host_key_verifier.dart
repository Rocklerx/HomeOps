import 'dart:convert';

import '../data/repositories.dart';
import '../models/activity.dart';
import '../models/host_key.dart';
import '../models/server.dart';
import '../services/activity_log.dart';
import 'ssh_errors.dart';

/// Trust-on-first-use host key verification with explicit user approval.
///
/// * An approved key that matches is accepted.
/// * An unknown key is rejected until the user approves its fingerprint.
/// * A key different from the approved one is rejected and logged as a
///   security event. It can only be replaced through an explicit user action.
///
/// The check never blocks on user input: the connection is aborted, the
/// pending prompt is exposed to the UI, and after approval the connection is
/// retried.
class HostKeyVerifier {
  HostKeyVerifier(this._repo, this._activity);

  final KnownHostRepository _repo;
  final ActivityLog _activity;

  KnownHostKey? known(String serverId) => _repo.get(serverId);

  /// Decodes the fingerprint bytes handed over by dartssh2
  /// (UTF-8 `SHA256:<base64>`).
  static String decodeFingerprint(List<int> bytes) => utf8.decode(bytes, allowMalformed: true);

  ({HostKeyVerdict verdict, HostKeyPrompt? prompt}) check({
    required ServerConfig server,
    required String address,
    required String keyType,
    required String fingerprint,
  }) {
    final existing = _repo.get(server.id);
    if (existing != null && existing.matches(keyType, fingerprint)) {
      _repo.touch(server.id, address);
      return (verdict: HostKeyVerdict.trusted, prompt: null);
    }
    final prompt = HostKeyPrompt(
      server: server,
      address: address,
      keyType: keyType,
      fingerprint: fingerprint,
      known: existing,
    );
    if (existing != null) {
      _activity.record(
        category: ActivityCategory.security,
        action: 'Host key mismatch',
        outcome: ActivityOutcome.failure,
        server: server,
        target: address,
        message: 'Expected ${existing.keyType} ${existing.fingerprint}, got $keyType $fingerprint. Connection blocked.',
      );
      return (verdict: HostKeyVerdict.mismatch, prompt: prompt);
    }
    return (verdict: HostKeyVerdict.unknown, prompt: prompt);
  }

  /// Stores the key from [prompt] as trusted (explicit user decision).
  void approve(HostKeyPrompt prompt) {
    final now = DateTime.now();
    _repo.put(
      KnownHostKey(
        serverId: prompt.server.id,
        keyType: prompt.keyType,
        fingerprint: prompt.fingerprint,
        approvedAt: now,
        lastSeenAt: now,
        lastAddress: prompt.address,
      ),
    );
    _activity.record(
      category: ActivityCategory.security,
      action: prompt.isChange ? 'Host key replaced' : 'Host key approved',
      outcome: prompt.isChange ? ActivityOutcome.warning : ActivityOutcome.success,
      server: prompt.server,
      target: prompt.address,
      message: prompt.isChange
          ? 'Replaced ${prompt.known!.fingerprint} with ${prompt.fingerprint} (${prompt.keyType})'
          : '${prompt.keyType} ${prompt.fingerprint}',
    );
  }

  void reject(HostKeyPrompt prompt) {
    _activity.record(
      category: ActivityCategory.security,
      action: prompt.isChange ? 'Changed host key rejected' : 'Host key rejected',
      outcome: ActivityOutcome.info,
      server: prompt.server,
      target: prompt.address,
      message: '${prompt.keyType} ${prompt.fingerprint}',
    );
  }

  /// Removes the approved key (e.g. before re-approving after a reinstall).
  void forget(ServerConfig server) {
    _repo.delete(server.id);
    _activity.record(
      category: ActivityCategory.security,
      action: 'Host key removed',
      outcome: ActivityOutcome.warning,
      server: server,
    );
  }
}
