import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../data/users.dart' show Perm;
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../state/providers.dart';
import '../shell/app_shell.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/fleet_summary.dart';
import '../widgets/page.dart';
import '../widgets/server_card.dart';
import '../widgets/wol_dialogs.dart';
import 'add_server_screen.dart';
import 'discovery_screen.dart';
import 'server_detail_screen.dart';

/// All servers. Since 1.4.0 it shows their meters (moved here from the start
/// page at the owner's request): the totals, then one card per server. The
/// compact list is one tap away.
class ServersScreen extends ConsumerStatefulWidget {
  const ServersScreen({super.key});

  @override
  ConsumerState<ServersScreen> createState() => _ServersScreenState();
}

class _ServersScreenState extends ConsumerState<ServersScreen> {
  bool _list = false;

  @override
  Widget build(BuildContext context) {
    final serversAsync = ref.watch(serversProvider);
    // 1.6.0: "server page they can see but cannot ingress into anything".
    final manage = canDo(ref, Perm.serversManage);
    return PageScaffold(
      scrollUnderBar: true,
      title: 'Servers',
      subtitle: 'Hosts managed directly over SSH',
      actions: [
        IconButton(
          tooltip: _list ? 'Show the meters' : 'Show as a list',
          icon: Icon(_list ? Icons.speed : Icons.view_list_outlined),
          onPressed: () => setState(() => _list = !_list),
        ),
        if (manage) ...[
          IconButton(
            tooltip: 'Discover hosts',
            icon: const Icon(Icons.radar),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DiscoveryScreen())),
          ),
          const SizedBox(width: 4),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AddServerScreen())),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add'),
          ),
        ],
      ],
      body: serversAsync.when(
        loading: () => const LoadingState(),
        error: (e, _) => ErrorState(message: '$e'),
        data: (servers) {
          if (servers.isEmpty) {
            if (!manage) {
              return const EmptyState(icon: Icons.dns_outlined, title: 'No servers yet', message: 'No servers have been added.');
            }
            return EmptyState(
              icon: Icons.dns_outlined,
              title: 'No servers yet',
              message: 'Add your first Linux server or discover hosts on your network and tailnet.',
              action: Wrap(
                spacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AddServerScreen())),
                    icon: const Icon(Icons.add),
                    label: const Text('Add server'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DiscoveryScreen())),
                    icon: const Icon(Icons.radar),
                    label: const Text('Discover'),
                  ),
                ],
              ),
            );
          }
          if (_list) {
            return ListView.separated(
              padding: pagePadding(context),
              itemCount: servers.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) => ServerRow(server: servers[i]),
            );
          }
          final services = ref.read(servicesProvider);
          return RefreshIndicator(
            onRefresh: () async {
              for (final s in servers) {
                await services.monitor.refreshNow(s.id);
              }
            },
            child: ListView(
              padding: pagePadding(context),
              children: [
                FleetMetersCard(servers: servers),
                const SizedBox(height: 16),
                ResponsiveGrid(
                  minItemWidth: 300,
                  children: [for (final s in servers) ServerCard(server: s, trailing: canDo(ref, Perm.serversOpen) ? ServerActionsMenu(server: s) : null)],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class ServerRow extends ConsumerWidget {
  const ServerRow({super.key, required this.server});
  final ServerConfig server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final conn = services.connections.of(server);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([conn.info, services.monitor.stateOf(server.id)]),
      builder: (context, _) {
        final info = conn.info.value;
        final mon = services.monitor.current(server.id);
        final m = mon.metrics;
        final wide = MediaQuery.sizeOf(context).width >= 900;
        final details = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Flexible(child: Text(server.name, style: theme.textTheme.titleMedium, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 10),
                StatusBadge(status: info.status),
                if (!server.monitoringEnabled) ...[
                  const SizedBox(width: 6),
                  const Pill(label: 'Monitoring off', color: AppColors.neutral, icon: Icons.pause_circle_outline, compact: true),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${server.username}@${server.displayAddress}'
              '${info.address != null && info.address != server.host ? '  (via ${info.address})' : ''}',
              style: monoStyle(context, size: 12, color: theme.colorScheme.onSurfaceVariant),
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              [
                mon.staticInfo?.osName,
                if (m?.uptimeSeconds != null && info.status.isOnline) 'up ${Fmt.uptime(m!.uptimeSeconds)}',
                if (!info.status.isOnline && info.lastSuccess != null) 'last seen ${Fmt.relative(info.lastSuccess)}',
                server.authMethod.label,
                if (server.tags.isNotEmpty) server.tags.join(', '),
              ].whereType<String>().join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              overflow: TextOverflow.ellipsis,
            ),
            if (info.failure != null && !info.status.isOnline) ...[
              const SizedBox(height: 6),
              Text(info.failure!.message,
                  style: theme.textTheme.bodySmall?.copyWith(color: StatusStyle.connection(info.status).color),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
            ],
          ],
        );
        final metrics = m == null
            ? const SizedBox.shrink()
            : SizedBox(
                width: 260,
                child: Opacity(
                  opacity: info.status.isOnline ? 1 : 0.5,
                  child: Column(
                    children: [
                      UsageBar(percent: m.cpuPercent, label: 'CPU', trailing: Fmt.percent(m.cpuPercent)),
                      const SizedBox(height: 6),
                      UsageBar(percent: m.memPercent, label: 'RAM', trailing: Fmt.percent(m.memPercent)),
                      const SizedBox(height: 6),
                      UsageBar(percent: m.maxDiskPercent, label: 'Fullest disk', trailing: Fmt.percent(m.maxDiskPercent)),
                    ],
                  ),
                ),
              );
        // 1.6.0: a user who may only see the servers does not go into one.
        final open = canDo(ref, Perm.serversOpen);
        return AppCard(
          onTap: open ? () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ServerDetailScreen(serverId: server.id))) : null,
          child: wide
              ? Row(
                  children: [
                    Expanded(child: details),
                    const SizedBox(width: 20),
                    metrics,
                    const SizedBox(width: 8),
                    if (open) ServerActionsMenu(server: server),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Expanded(child: details), if (open) ServerActionsMenu(server: server)],
                ),
        );
      },
    );
  }
}

/// Overflow menu with server-level actions.
class ServerActionsMenu extends ConsumerWidget {
  const ServerActionsMenu({super.key, required this.server});
  final ServerConfig server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final conn = services.connections.of(server);
    return PopupMenuButton<String>(
      tooltip: 'Server actions',
      icon: const Icon(Icons.more_vert),
      onSelected: (v) async {
        switch (v) {
          case 'connect':
            try {
              await conn.ensure(interactive: true);
              services.monitor.refreshNow(server.id);
              if (context.mounted) showSnack(context, 'Connected to ${server.name}');
            } on ConnectionFailure catch (f) {
              if (context.mounted) showSnack(context, f.message, error: true);
            }
          case 'disconnect':
            conn.disconnect();
          case 'wake':
            await showWakeDialog(context, server);
          case 'wol':
            await showWolSettings(context, services.servers.get(server.id) ?? server);
          case 'terminal':
            services.terminals.open(server);
            ShellController.of(context).select(AppSection.terminal);
          case 'files':
            ref.read(selectedServerProvider.notifier).select(server.id);
            ShellController.of(context).select(AppSection.files);
          case 'edit':
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AddServerScreen(existing: server)));
          case 'monitoring':
            services.saveServer(server.copyWith(monitoringEnabled: !server.monitoringEnabled));
          case 'forgetkey':
            final ok = await confirmAction(
              context,
              title: 'Forget host key?',
              message: 'The approved host key of ${server.name} will be removed. On the next connection you will be asked '
                  'to verify the fingerprint again.',
              confirmLabel: 'Forget key',
              destructive: true,
            );
            if (ok) {
              conn.disconnect(reason: 'Host key forgotten');
              services.hostKeys.forget(server);
            }
          case 'delete':
            final ok = await confirmAction(
              context,
              title: 'Remove ${server.name}?',
              message: 'The server, its stored credentials, approved host key and monitoring history will be deleted from '
                  'this device. Nothing is changed on the server itself.',
              confirmLabel: 'Remove',
              destructive: true,
              requireTyping: server.name,
            );
            if (ok) await services.deleteServer(server);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: conn.isConnected ? 'disconnect' : 'connect',
          child: ListTile(
            leading: Icon(conn.isConnected ? Icons.link_off : Icons.link),
            title: Text(conn.isConnected ? 'Disconnect' : 'Connect now'),
          ),
        ),
        if (!conn.isConnected)
          const PopupMenuItem(value: 'wake', child: ListTile(leading: Icon(Icons.power_settings_new), title: Text('Wake up (Wake-on-LAN)'))),
        const PopupMenuItem(value: 'terminal', child: ListTile(leading: Icon(Icons.terminal), title: Text('Open terminal'))),
        const PopupMenuItem(value: 'files', child: ListTile(leading: Icon(Icons.folder_open), title: Text('Browse files'))),
        const PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edit'))),
        const PopupMenuItem(value: 'wol', child: ListTile(leading: Icon(Icons.settings_power), title: Text('Wake-on-LAN settings'))),
        PopupMenuItem(
          value: 'monitoring',
          child: ListTile(
            leading: Icon(server.monitoringEnabled ? Icons.pause_circle_outline : Icons.play_circle_outline),
            title: Text(server.monitoringEnabled ? 'Pause monitoring' : 'Resume monitoring'),
          ),
        ),
        const PopupMenuItem(value: 'forgetkey', child: ListTile(leading: Icon(Icons.key_off_outlined), title: Text('Forget host key'))),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'delete',
          child: ListTile(leading: Icon(Icons.delete_outline, color: AppColors.danger), title: Text('Remove server')),
        ),
      ],
    );
  }
}
