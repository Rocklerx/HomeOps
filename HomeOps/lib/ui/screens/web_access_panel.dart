import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/users.dart';
import '../../services/web/web_access.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';

/// Settings → Accounts → HomeOps Web (1.6.0, owner: "I need a website which
/// serves the same as this app, like whatsapp web for whatsapp").
class WebAccessPanel extends ConsumerStatefulWidget {
  const WebAccessPanel({super.key, this.windows});

  /// Tests: pretend to be Windows.
  final bool? windows;

  @override
  ConsumerState<WebAccessPanel> createState() => _WebAccessPanelState();
}

class _WebAccessPanelState extends ConsumerState<WebAccessPanel> {
  final _login = TextEditingController();
  // Made at once (not lazily): on a phone the port field is never built,
  // and reading the services while the panel closes is not allowed.
  late final TextEditingController _port;
  String? _userId;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _port = TextEditingController(text: '${ref.read(servicesProvider).web.port}');
  }

  @override
  void dispose() {
    _login.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _toggle(WebAccessService web, bool on) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await web.setEnabled(on, newPort: int.tryParse(_port.text.trim()));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    ref.watch(sharedSettingsProvider);
    final web = services.web;
    final me = ref.watch(currentUserProvider);
    final users = ref.watch(usersProvider).users;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final windows = widget.windows ?? Platform.isWindows;
    final logins = web.logins;
    String userName(String id) => users.where((u) => u.id == id).firstOrNull?.name ?? 'a removed user';

    return AppCard(
      child: ValueListenableBuilder<WebStatus>(
        valueListenable: web.status,
        builder: (context, st, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHeader(title: 'HomeOps Web', icon: Icons.public, subtitle: 'The start page, Home, Music and the medicine log in a browser, like WhatsApp Web'),
          Text(
            'A HomeOps on a Windows PC that stays on serves the page; it does the work itself. Only you decide who can open it: it listens on this PC only (127.0.0.1), you share it with your tailnet through Tailscale Serve, and only the Tailscale logins below get in, each as a HomeOps user with that user\'s permissions. Nothing is reachable from the internet.',
            style: muted,
          ),
          const SizedBox(height: 10),
          if (!windows)
            Text('Switch it on in HomeOps on your Windows PC (Tailscale Serve is not available on phones and tablets). The logins below are the same on all your devices.', style: theme.textTheme.bodyMedium)
          else ...[
            Row(children: [
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _port,
                  enabled: !st.on && me.admin,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Port', isDense: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(st.on ? 'On' : 'Off'),
                  subtitle: Text(st.on ? 'Listening on 127.0.0.1:${st.port} (this PC only)' : 'Not listening'),
                  value: st.on,
                  onChanged: !me.admin || _busy ? null : (v) => unawaited(_toggle(web, v)),
                ),
              ),
            ]),
            if (st.on) ...[
              const SizedBox(height: 6),
              Text('Then, once, in a terminal on this PC (with Tailscale installed and signed in):', style: theme.textTheme.bodyMedium),
              const SizedBox(height: 4),
              Row(children: [
                Expanded(child: SelectableText('tailscale serve --bg ${st.port}', style: const TextStyle(fontFamily: 'JetBrainsMono'))),
                IconButton(
                  tooltip: 'Copy the command',
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: () => unawaited(copyToClipboard(context, 'tailscale serve --bg ${st.port}', what: 'Command copied')),
                ),
              ]),
              Text('Tailscale shows the page\'s address (https://<this PC>.<your tailnet>.ts.net). Open it on any of your devices in the tailnet. Do not use Tailscale Funnel for it: Funnel is public, and HomeOps Web refuses its visitors.', style: muted),
            ],
          ],
          if (st.error != null || _error != null) ...[
            const SizedBox(height: 8),
            Text(_error ?? st.error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 14),
          Text('Who may use it (their Tailscale login)', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          if (logins.isEmpty) Text('Nobody yet: add your own Tailscale login first.', style: muted),
          for (final e in logins.entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.person_outline),
              title: Text(e.key),
              subtitle: Text('as ${userName(e.value)}'),
              trailing: me.admin
                  ? IconButton(
                      tooltip: 'Remove ${e.key}',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _error = web.setLogin(e.key, null)),
                    )
                  : null,
            ),
          if (me.admin) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(
                width: 260,
                child: TextField(
                  controller: _login,
                  decoration: const InputDecoration(labelText: 'Tailscale login', hintText: 'name@example.com', isDense: true),
                  autocorrect: false,
                  keyboardType: TextInputType.emailAddress,
                ),
              ),
              DropdownButton<String>(
                value: _userId ?? AppUser.adminId,
                items: [for (final u in users) DropdownMenuItem(value: u.id, child: Text(u.admin ? '${u.name} (admin)' : u.name))],
                onChanged: (v) => setState(() => _userId = v),
              ),
              FilledButton.tonal(
                onPressed: () {
                  final err = web.setLogin(_login.text, _userId ?? AppUser.adminId);
                  setState(() => _error = err);
                  if (err == null) _login.clear();
                },
                child: const Text('Add'),
              ),
            ]),
            const SizedBox(height: 6),
            Text('Your Tailscale login is the account you sign in to Tailscale with (see the Tailscale app or login.tailscale.com). Only the admin changes this list.', style: muted),
          ],
        ]),
      ),
    );
  }
}
