import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/discovery.dart';
import '../../services/discovery/lan_scanner.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'add_server_screen.dart';
import 'server_detail_screen.dart';

class DiscoveryScreen extends ConsumerStatefulWidget {
  const DiscoveryScreen({super.key});

  @override
  ConsumerState<DiscoveryScreen> createState() => _DiscoveryScreenState();
}

class _DiscoveryScreenState extends ConsumerState<DiscoveryScreen> {
  bool _tailscale = true;
  bool _lan = true;
  bool _mdns = true;
  bool _showIgnored = false;
  List<({String prefix, String self})> _subnets = const [];

  @override
  void initState() {
    super.initState();
    LanScanner.localSubnets().then((s) => mounted ? setState(() => _subnets = s) : null);
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    ref.watch(discoveryTickProvider);
    ref.watch(serversProvider);
    final theme = Theme.of(context);
    final hosts = services.discovery.hosts().where((h) => _showIgnored || h.status != DiscoveryStatus.ignored).toList()
      ..sort((a, b) {
        int rank(DiscoveredHost h) => h.matchedServerId != null ? 2 : (h.status == DiscoveryStatus.ignored ? 3 : (h.hasSsh ? 0 : 1));
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return PageScaffold(
      scrollUnderBar: true,
      title: 'Discover hosts',
      subtitle: 'Read-only scan. Nothing is trusted until you approve it.',
      body: ValueListenableBuilder(
        valueListenable: services.discovery.state,
        builder: (context, state, _) {
          return ListView(
            padding: pagePadding(context),
            children: [
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionHeader(title: 'Sources', icon: Icons.radar),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilterChip(
                          label: const Text('Tailscale'),
                          avatar: const Icon(Icons.hub_outlined, size: 16),
                          selected: _tailscale,
                          onSelected: state.running ? null : (v) => setState(() => _tailscale = v),
                        ),
                        FilterChip(
                          label: Text(_subnets.isEmpty ? 'LAN scan' : 'LAN scan (${_subnets.map((s) => '${s.prefix}.0/24').join(', ')})'),
                          avatar: const Icon(Icons.lan_outlined, size: 16),
                          selected: _lan,
                          onSelected: state.running ? null : (v) => setState(() => _lan = v),
                        ),
                        FilterChip(
                          label: const Text('mDNS'),
                          avatar: const Icon(Icons.wifi_tethering, size: 16),
                          selected: _mdns,
                          onSelected: state.running ? null : (v) => setState(() => _mdns = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Tailscale: uses the local Tailscale client on desktop, or an API token / OAuth client (devices:core:read) '
                      'configured in Settings. LAN scan: probes port ${ref.watch(settingsProvider).lanScanPorts.join(', ')} on your '
                      'local /24 networks and reads the SSH banner and host key fingerprint without logging in.',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (state.running) ...[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(state.phase, style: theme.textTheme.bodySmall),
                                const SizedBox(height: 6),
                                LinearProgressIndicator(value: state.progress),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton(onPressed: services.discovery.cancel, child: const Text('Stop')),
                        ] else ...[
                          Expanded(
                            child: Text(
                              state.lastScan == null ? 'Not scanned yet.' : 'Last scan ${Fmt.relative(state.lastScan)}.',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: (_tailscale || _lan || _mdns)
                                ? () => services.discovery.scan(tailscale: _tailscale, lan: _lan, mdns: _mdns)
                                : null,
                            icon: const Icon(Icons.search),
                            label: const Text('Scan now'),
                          ),
                        ],
                      ],
                    ),
                    if (state.messages.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      for (final m in state.messages)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text('• $m', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(child: Text('Discovered hosts (${hosts.length})', style: theme.textTheme.titleMedium)),
                  Text('Show ignored', style: theme.textTheme.bodySmall),
                  Switch(value: _showIgnored, onChanged: (v) => setState(() => _showIgnored = v)),
                ],
              ),
              const SizedBox(height: 8),
              if (hosts.isEmpty)
                const EmptyState(
                  icon: Icons.travel_explore,
                  title: 'No hosts discovered yet',
                  message: 'Run a scan to find Linux hosts with SSH on your LAN and tailnet.',
                )
              else
                for (final h in hosts) _HostTile(host: h),
            ],
          );
        },
      ),
    );
  }
}

class _HostTile extends ConsumerWidget {
  const _HostTile({required this.host});
  final DiscoveredHost host;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final theme = Theme.of(context);
    final matched = host.matchedServerId != null ? services.servers.get(host.matchedServerId!) : null;
    final ignored = host.status == DiscoveryStatus.ignored;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(host.tailscaleNodeId != null ? Icons.hub : Icons.computer, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(host.name, style: theme.textTheme.titleSmall),
                      Text(
                        [host.tailscaleName, ...host.addresses].whereType<String>().toSet().join(' · '),
                        style: monoStyle(context, size: 11, color: theme.colorScheme.onSurfaceVariant),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (matched != null)
                  Pill(label: 'Known: ${matched.name}', color: AppColors.success, icon: Icons.verified_outlined)
                else if (ignored)
                  const Pill(label: 'Ignored', color: AppColors.neutral, icon: Icons.visibility_off_outlined)
                else
                  const Pill(label: 'New · not trusted', color: AppColors.warning, icon: Icons.new_releases_outlined),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in host.sources) Pill(label: s.label, color: AppColors.info, compact: true),
                if (host.online != null)
                  Pill(
                    label: host.online! ? 'Online in tailnet' : 'Offline in tailnet',
                    color: host.online! ? AppColors.success : AppColors.neutral,
                    icon: host.online! ? Icons.check_circle_outline : Icons.cloud_off,
                    compact: true,
                  ),
                if (host.sshBanner != null) Pill(label: host.sshBanner!, color: AppColors.neutral, compact: true),
              ],
            ),
            if (host.hostKeyFingerprint != null) ...[
              const SizedBox(height: 8),
              Text('${host.hostKeyType}  ${host.hostKeyFingerprint}', style: monoStyle(context, size: 11, color: theme.colorScheme.onSurfaceVariant)),
            ],
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (matched != null)
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => ServerDetailScreen(serverId: matched.id)),
                    ),
                    child: const Text('Open server'),
                  )
                else ...[
                  TextButton(
                    onPressed: () => ignored ? services.discovery.restore(host.key) : services.discovery.ignore(host.key),
                    child: Text(ignored ? 'Restore' : 'Ignore'),
                  ),
                  TextButton(onPressed: () => services.discovery.forget(host.key), child: const Text('Forget')),
                  const SizedBox(width: 6),
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => AddServerScreen(
                          draft: ServerDraft(
                            name: host.name.split('.').first,
                            host: host.preferredAddress,
                            port: host.port,
                            alternateAddresses: host.addresses.where((a) => a != host.preferredAddress && !a.contains(':')).toList(),
                            tailscaleNodeId: host.tailscaleNodeId,
                            tailscaleName: host.tailscaleName,
                            discoveryKey: host.key,
                          ),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add as server'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
