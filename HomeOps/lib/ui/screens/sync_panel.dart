import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../services/sync/sync_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../widgets/common.dart';

/// Settings panel for the end-to-end encrypted Google Drive sync.
class SyncPanel extends ConsumerWidget {
  const SyncPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(servicesProvider).sync;
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: sync.status,
      builder: (context, st, _) {
        final theme = Theme.of(context);
        final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
        final ready = st.phase == SyncPhase.ready;
        final color = switch (st.phase) {
          SyncPhase.ready => Neon.cpu,
          SyncPhase.notConfigured => Neon.cyan,
          _ => Neon.load,
        };
        final children = <Widget>[
          Text(
            'Keeps servers, passwords, SSH keys, approved host keys, web addresses and the medicine log the same '
            'on all your devices. Everything is encrypted on the device with your sync passphrase before it goes to '
            'a hidden HomeOps folder in your Google Drive: Google cannot read it, and HomeOps cannot see your other files.',
            style: muted,
          ),
          const SizedBox(height: 12),
        ];

        if (st.busy) {
          children.add(Row(children: [
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Expanded(child: Text(st.busyText ?? 'Working…')),
            if (st.phase == SyncPhase.signedOut || st.phase == SyncPhase.needsPassphrase)
              TextButton(onPressed: () => sync.signOut(), child: const Text('Cancel')),
          ]));
        } else {
          switch (st.phase) {
            case SyncPhase.notConfigured:
              children.add(Text('This build of HomeOps has no Google sign-in configured.', style: muted));
            case SyncPhase.signedOut:
              children.add(Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: sync.signIn,
                  icon: const Icon(Icons.login),
                  label: const Text('Sign in with Google'),
                ),
              ));
              children.add(const SizedBox(height: 6));
              children.add(Text('Opens Google in your browser. HomeOps never sees your Google password.', style: muted));
            case SyncPhase.needsNewPassphrase:
              children.addAll([
                Text('Signed in as ${st.account ?? 'your Google account'}. No synced data yet: this is the first device.', style: muted),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: () => _passphraseDialog(context, sync, create: true),
                    icon: const Icon(Icons.lock_outline),
                    label: const Text('Choose a sync passphrase'),
                  ),
                ),
              ]);
            case SyncPhase.needsPassphrase:
              children.addAll([
                Text('Signed in as ${st.account ?? 'your Google account'}. Enter the sync passphrase you chose on your first device.', style: muted),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: () => _passphraseDialog(context, sync, create: false),
                    icon: const Icon(Icons.key),
                    label: const Text('Enter sync passphrase'),
                  ),
                ),
              ]);
            case SyncPhase.ready:
              children.addAll([
                InfoTable(rows: [
                  ('Google account', st.account),
                  ('Last sync', st.lastSync == null ? 'Not yet' : '${Fmt.dateTime(st.lastSync)} (${Fmt.relative(st.lastSync)})'),
                  ('Other devices', st.devices.isEmpty ? 'None yet' : st.devices.map((d) => d.name).join(', ')),
                ]),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(onPressed: () => sync.syncNow(), icon: const Icon(Icons.sync), label: const Text('Sync now')),
                    OutlinedButton.icon(
                      onPressed: () => _passphraseDialog(context, sync, create: true, change: true),
                      icon: const Icon(Icons.password),
                      label: const Text('Change passphrase'),
                    ),
                    OutlinedButton.icon(onPressed: () => sync.signOut(), icon: const Icon(Icons.logout), label: const Text('Sign out')),
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: Neon.danger),
                      onPressed: () async {
                        final ok = await confirmAction(
                          context,
                          title: 'Delete the synced data from Google Drive?',
                          message: 'Your devices keep their own data, but stop syncing until you set up sync again.',
                          confirmLabel: 'Delete',
                          destructive: true,
                        );
                        if (ok) await sync.deleteCloudData();
                      },
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete synced data'),
                    ),
                  ],
                ),
              ]);
          }
        }
        if (st.error != null) {
          children.add(Padding(
            padding: const EdgeInsets.only(top: 10),
            child: StaleBanner(message: st.error!, icon: Icons.error_outline, color: Neon.thermal),
          ));
        }
        for (final w in st.warnings) {
          children.add(Padding(padding: const EdgeInsets.only(top: 6), child: Text(w, style: muted)));
        }
        if (ready || st.phase == SyncPhase.signedOut) {
          children.add(Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'While the HomeOps Google project is in testing mode, Google ends the sign-in after 7 days; HomeOps then asks you to sign in again.',
              style: muted,
            ),
          ));
        }
        return NeonCard(
          title: 'Sync (Google Drive)',
          icon: Icons.cloud_sync_outlined,
          color: color,
          tint: 0.03,
          titleSize: 15,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        );
      },
    );
  }

  static Future<void> _passphraseDialog(BuildContext context, SyncService sync, {required bool create, bool change = false}) async {
    final a = TextEditingController();
    final b = TextEditingController();
    var hide = true;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
        final p = a.text;
        final ok = create ? p.length >= 10 && p == b.text : p.isNotEmpty;
        return AlertDialog(
          title: Text(change ? 'New sync passphrase' : (create ? 'Choose a sync passphrase' : 'Enter the sync passphrase')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  create
                      ? 'Your data is encrypted with this passphrase before it leaves the device. You need it once on '
                          'every new device. It cannot be recovered: if you forget it, the synced copy cannot be read '
                          '(each device keeps its own data). Use at least 10 characters, for example four random words.'
                      : 'The passphrase you chose when you set up sync on your first device.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: a,
                  autofocus: true,
                  obscureText: hide,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'Passphrase',
                    suffixIcon: IconButton(
                      tooltip: hide ? 'Show' : 'Hide',
                      icon: Icon(hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      onPressed: () => setState(() => hide = !hide),
                    ),
                  ),
                ),
                if (create) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: b,
                    obscureText: hide,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Repeat passphrase',
                      errorText: b.text.isNotEmpty && b.text != a.text ? 'Does not match' : null,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('${p.length} characters${p.length < 10 ? ' (at least 10)' : ''}', style: Theme.of(ctx).textTheme.labelSmall),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            FilledButton(onPressed: ok ? () => Navigator.of(ctx).pop(a.text) : null, child: Text(create ? 'Save' : 'Unlock')),
          ],
        );
      }),
    );
    a.dispose();
    b.dispose();
    if (result == null) return;
    if (change) {
      await sync.changePassphrase(result);
      if (context.mounted) showSnack(context, 'Passphrase changed. New devices need the new one.');
    } else if (create) {
      await sync.createPassphrase(result);
    } else {
      await sync.unlock(result);
    }
  }
}
