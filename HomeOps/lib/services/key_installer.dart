import '../core/shell.dart';
import '../models/activity.dart';
import '../models/connection.dart';
import '../models/server.dart';
import '../ssh/connection_manager.dart';
import 'activity_log.dart';

/// Appends a public key to `~/.ssh/authorized_keys` of the connected user
/// (like `ssh-copy-id`). Only runs when the user explicitly asks for it.
/// Idempotent: the key is not added twice.
Future<void> installPublicKey({
  required ServerConnection connection,
  required SshKeyInfo key,
  required ActivityLog activity,
}) async {
  final line = key.publicKey.trim();
  if (!RegExp(r'^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/=]+( [^\n\r]*)?$').hasMatch(line)) {
    throw const ConnectionFailure(FailureKind.keyInvalid, 'The public key has an unexpected format.');
  }
  final q = shQuote(line);
  final cmd = 'umask 077; mkdir -p "\$HOME/.ssh" && touch "\$HOME/.ssh/authorized_keys" && '
      '{ grep -qxF $q "\$HOME/.ssh/authorized_keys" || printf \'%s\\n\' $q >> "\$HOME/.ssh/authorized_keys"; } && '
      'chmod 700 "\$HOME/.ssh" && chmod 600 "\$HOME/.ssh/authorized_keys" && echo HOMEOPS_KEY_OK';
  final r = await connection.run(cmd, interactive: true, timeout: const Duration(seconds: 30));
  final ok = r.ok && r.stdout.contains('HOMEOPS_KEY_OK');
  activity.record(
    category: ActivityCategory.security,
    action: 'Installed public key',
    outcome: ok ? ActivityOutcome.success : ActivityOutcome.failure,
    server: connection.server,
    target: key.fingerprint,
    message: ok ? 'Added to ~/.ssh/authorized_keys' : r.errorText,
  );
  if (!ok) throw ConnectionFailure(FailureKind.unknown, 'Could not install the key: ${r.errorText}');
}
