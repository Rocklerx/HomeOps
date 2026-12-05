import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/server.dart';
import '../../services/web/web_link_service.dart';
import '../../state/providers.dart';
import '../../webapp/web_page.dart';
import '../../webapp/web_site.dart';
import '../widgets/common.dart';

/// Settings > Accounts > HomeOps Web (1.7.0, owner: "i want this exact app
/// 1-1 replica that i can open with any browsers on any devices ... make it
/// run in C1. I need that website to have a login screen and admin can
/// login with his creds").
class WebLinkPanel extends ConsumerStatefulWidget {
  const WebLinkPanel({super.key});

  @override
  ConsumerState<WebLinkPanel> createState() => _WebLinkPanelState();
}

class _WebLinkPanelState extends ConsumerState<WebLinkPanel> {
  String? _pick;

  static const serveCommand = 'sudo tailscale serve --bg ${WebLinkService.port}';

  ServerConfig? _default(List<ServerConfig> all, WebLinkState st) {
    final byId = all.where((s) => s.id == (_pick ?? st.serverId)).firstOrNull;
    return byId ?? all.where((s) => s.name.trim().toLowerCase() == 'c1').firstOrNull ?? all.firstOrNull;
  }

  Future<void> _connect(WebLinkService link, ServerConfig target) async {
    final err = await link.connect(target);
    if (!mounted) return;
    showSnack(context, err ?? 'HomeOps Web is connected to ${target.name}.', error: err != null);
  }

  Future<void> _disconnect(WebLinkService link) async {
    final ok = await confirmAction(
      context,
      title: 'Disconnect HomeOps Web?',
      message: 'Its settings are taken off the server: nobody can sign in to the website until you connect it again.',
      confirmLabel: 'Disconnect',
      destructive: true,
    );
    if (!ok) return;
    final err = await link.disconnect();
    if (mounted && err != null) showSnack(context, err, error: true);
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final session = services.webSession;
    const header = SectionHeader(title: 'HomeOps Web', icon: Icons.public, subtitle: 'This app in any browser, on any of your devices in your tailnet');
    if (session != null) {
      return AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          header,
          Text('You are using HomeOps Web, signed in as ${session.user}. Your data comes from the sync, as on a new device.', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.logout, size: 18),
              label: const Text('Sign out of the website'),
              onPressed: () async {
                await WebSite.current?.signOut();
                goToSignIn();
              },
            ),
          ),
        ]),
      );
    }
    final link = services.webLink;
    final servers = ref.watch(serversProvider).value ?? const <ServerConfig>[];
    return AppCard(
      child: ValueListenableBuilder<WebLinkState>(
        valueListenable: link.state,
        builder: (context, st, _) {
          final target = _default(servers, st);
          final connectedTo = servers.where((s) => s.id == st.serverId).firstOrNull;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            header,
            Text(
              'The website is this app, built for browsers. It runs on one of your servers (C1) and is shared only in your tailnet by Tailscale Serve, over HTTPS. '
              'Sign in there with the admin user name and password of HomeOps. The server reaches your servers, Home Assistant and Navidrome for the browser; '
              'SSH stays encrypted from the browser to each server.',
              style: muted,
            ),
            const SizedBox(height: 12),
            if (servers.isEmpty)
              Text('Add the server that should run the website first (Servers).', style: theme.textTheme.bodyMedium)
            else
              Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                DropdownButton<String>(
                  value: target?.id,
                  hint: const Text('Server'),
                  items: [for (final s in servers) DropdownMenuItem(value: s.id, child: Text(s.name))],
                  onChanged: st.busy ? null : (v) => setState(() => _pick = v),
                ),
                FilledButton.icon(
                  icon: st.busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.link, size: 18),
                  label: Text(connectedTo != null && connectedTo.id == target?.id ? 'Send the settings again' : 'Connect'),
                  onPressed: st.busy || target == null ? null : () => unawaited(_connect(link, target)),
                ),
                if (st.connected)
                  TextButton(
                    onPressed: st.busy ? null : () => unawaited(_disconnect(link)),
                    child: const Text('Disconnect'),
                  ),
              ]),
            if (connectedTo != null) ...[
              const SizedBox(height: 8),
              Text(
                'Connected to ${connectedTo.name}${st.sentAt == null ? '' : ', settings sent ${Fmt.relative(st.sentAt)}'}. '
                'They are sent again by themselves when your servers, Home Assistant, Navidrome or the admin password change.',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (st.message != null) ...[
              const SizedBox(height: 6),
              Text(st.message!, style: theme.textTheme.bodyMedium),
            ],
            if (st.error != null) ...[
              const SizedBox(height: 6),
              Text(st.error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 12),
            Text('Once, on the server, to share the website in your tailnet:', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 4),
            Row(children: [
              const Expanded(child: SelectableText(serveCommand, style: TextStyle(fontFamily: 'JetBrainsMono'))),
              IconButton(
                tooltip: 'Copy the command',
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () => unawaited(copyToClipboard(context, serveCommand, what: 'Command copied')),
              ),
            ]),
            Text(
              'Tailscale then shows the address (https://<server>.<your tailnet>.ts.net). Never use Tailscale Funnel for it: Funnel would make it public.',
              style: muted,
            ),
          ]);
        },
      ),
    );
  }
}
