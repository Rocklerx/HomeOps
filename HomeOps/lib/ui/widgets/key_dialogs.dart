import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/connection.dart';
import '../../models/server.dart';
import '../../state/providers.dart';
import '../theme.dart';
import 'common.dart';

/// Generates an Ed25519 key and shows its public key. Returns the new key.
Future<SshKeyInfo?> showGenerateKeyDialog(BuildContext context, WidgetRef ref, {String? suggestedLabel}) async {
  final label = await promptText(
    context,
    title: 'Generate SSH key',
    label: 'Key name',
    initial: suggestedLabel ?? 'homeops',
    confirmLabel: 'Generate',
    validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter a name' : null,
  );
  if (label == null || !context.mounted) return null;
  final key = await ref.read(servicesProvider).credentials.generateEd25519(label: label.trim());
  if (!context.mounted) return key;
  await showPublicKeyDialog(context, key, justCreated: true);
  return key;
}

Future<void> showPublicKeyDialog(BuildContext context, SshKeyInfo key, {bool justCreated = false}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return AlertDialog(
        title: Text(justCreated ? 'Key created' : 'Public key'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Add this line to ~/.ssh/authorized_keys on each server, or use "Install key on server" in the server '
                'settings. The private key stays in this device\'s secure storage.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: SelectableText(key.publicKey, style: monoStyle(ctx, size: 12)),
              ),
              const SizedBox(height: 8),
              Text('Fingerprint: ${key.fingerprint}', style: monoStyle(ctx, size: 11, color: theme.colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => copyToClipboard(ctx, key.publicKey, what: 'Public key copied'),
            icon: const Icon(Icons.copy, size: 16),
            label: const Text('Copy'),
          ),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Done')),
        ],
      );
    },
  );
}

/// Imports a private key (pasted or loaded from a file).
Future<SshKeyInfo?> showImportKeyDialog(BuildContext context, WidgetRef ref) {
  return showDialog<SshKeyInfo>(context: context, builder: (_) => const _ImportKeyDialog());
}

class _ImportKeyDialog extends ConsumerStatefulWidget {
  const _ImportKeyDialog();

  @override
  ConsumerState<_ImportKeyDialog> createState() => _ImportKeyDialogState();
}

class _ImportKeyDialogState extends ConsumerState<_ImportKeyDialog> {
  final _label = TextEditingController(text: 'imported key');
  final _pem = TextEditingController();
  final _passphrase = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _showPass = false;

  @override
  void dispose() {
    _label.dispose();
    _pem.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _loadFile() async {
    final file = await FilePicker.pickFile(dialogTitle: 'Select private key file');
    if (file == null) return;
    final size = await file.length();
    if (size != null && size > 64 * 1024) {
      setState(() => _error = 'That file is too large to be an SSH private key.');
      return;
    }
    final bytes = await file.readAsBytes();
    setState(() {
      _pem.text = utf8.decode(bytes, allowMalformed: true);
      if (_label.text == 'imported key') _label.text = file.name;
      _error = null;
    });
  }

  Future<void> _import() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final key = await ref.read(servicesProvider).credentials.importKey(
            label: _label.text,
            pem: _pem.text,
            passphrase: _passphrase.text.isEmpty ? null : _passphrase.text,
          );
      if (mounted) Navigator.of(context).pop(key);
    } on ConnectionFailure catch (f) {
      setState(() => _error = f.message);
    } catch (e) {
      setState(() => _error = 'Import failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Import SSH private key'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, minWidth: 320),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(controller: _label, decoration: const InputDecoration(labelText: 'Name')),
              const SizedBox(height: 12),
              TextField(
                controller: _pem,
                onChanged: (_) => setState(() {}),
                minLines: 5,
                maxLines: 8,
                style: monoStyle(context, size: 11),
                decoration: const InputDecoration(
                  labelText: 'Private key',
                  hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
                  alignLabelWithHint: true,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: _loadFile, icon: const Icon(Icons.file_open, size: 16), label: const Text('Load from file')),
              ),
              TextField(
                controller: _passphrase,
                obscureText: !_showPass,
                decoration: InputDecoration(
                  labelText: 'Passphrase (if the key is encrypted)',
                  suffixIcon: IconButton(
                    tooltip: _showPass ? 'Hide' : 'Show',
                    icon: Icon(_showPass ? Icons.visibility_off : Icons.visibility),
                    onPressed: () => setState(() => _showPass = !_showPass),
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                StaleBanner(message: _error!, icon: Icons.error_outline, color: AppColors.danger),
              ],
              const SizedBox(height: 4),
              Text(
                'Supported: OpenSSH (Ed25519, ECDSA, RSA), PEM RSA and EC keys. The key is validated and stored only in '
                'secure storage on this device.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy || _pem.text.trim().isEmpty ? null : _import,
          child: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Import'),
        ),
      ],
    );
  }
}
