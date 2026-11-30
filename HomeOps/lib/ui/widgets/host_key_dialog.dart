import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/host_key.dart';
import '../theme.dart';

/// Shows an unknown or changed host key and asks the user to decide.
///
/// Unknown keys: the fingerprint must be compared with the one printed by
/// `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the server.
/// Changed keys: replacing requires typing the server name.
Future<HostKeyDecision> showHostKeyDialog(BuildContext context, HostKeyPrompt prompt) async {
  final result = await showDialog<HostKeyDecision>(
    context: context,
    barrierDismissible: false,
    builder: (_) => HostKeyDialog(prompt: prompt),
  );
  return result ?? HostKeyDecision.reject;
}

class HostKeyDialog extends StatefulWidget {
  const HostKeyDialog({super.key, required this.prompt});
  final HostKeyPrompt prompt;

  @override
  State<HostKeyDialog> createState() => _HostKeyDialogState();
}

class _HostKeyDialogState extends State<HostKeyDialog> {
  final _confirm = TextEditingController();

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  Widget _fingerprint(BuildContext context, String label, String type, String fp, {Color? color}) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: (color ?? theme.colorScheme.outlineVariant).withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label · $type', style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          SelectableText(fp, style: monoStyle(context, size: 13, color: color)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.prompt;
    final theme = Theme.of(context);
    final change = p.isChange;
    final canReplace = !change || _confirm.text.trim() == p.server.name;
    return AlertDialog(
      icon: Icon(change ? Icons.gpp_bad : Icons.key, color: change ? AppColors.danger : AppColors.warning, size: 32),
      title: Text(change ? 'WARNING: host key has changed' : 'Verify new server'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                change
                    ? '${p.server.name} (${p.address}) presented a different host key than the one you approved '
                        '${Fmt.relative(p.known!.approvedAt)}. If you did not reinstall the server or regenerate its keys, '
                        'someone may be intercepting the connection. The connection is blocked.'
                    : 'HomeOps has not connected to ${p.server.name} (${p.address}) before. Compare this fingerprint with '
                        'the one shown on the server before trusting it.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              if (change) ...[
                _fingerprint(context, 'Approved key', p.known!.keyType, p.known!.fingerprint),
                const SizedBox(height: 8),
                _fingerprint(context, 'Key presented now', p.keyType, p.fingerprint, color: AppColors.danger),
              ] else
                _fingerprint(context, 'Fingerprint', p.keyType, p.fingerprint, color: AppColors.warning),
              const SizedBox(height: 12),
              Text('Check on the server with:', style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              SelectableText(
                'ssh-keygen -lf /etc/ssh/ssh_host_${_keyFileName(p.keyType)}_key.pub',
                style: monoStyle(context, size: 12, color: theme.colorScheme.onSurfaceVariant),
              ),
              if (change) ...[
                const SizedBox(height: 16),
                Text('To replace the stored key, type the server name "${p.server.name}":', style: theme.textTheme.bodySmall),
                const SizedBox(height: 6),
                TextField(controller: _confirm, onChanged: (_) => setState(() {})),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(HostKeyDecision.reject),
          child: Text(change ? 'Keep blocked' : 'Cancel'),
        ),
        FilledButton(
          style: change ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
          onPressed: canReplace ? () => Navigator.of(context).pop(HostKeyDecision.trust) : null,
          child: Text(change ? 'Replace key and connect' : 'Trust and connect'),
        ),
      ],
    );
  }

  static String _keyFileName(String type) {
    if (type.contains('ed25519')) return 'ed25519';
    if (type.contains('ecdsa')) return 'ecdsa';
    return 'rsa';
  }
}
