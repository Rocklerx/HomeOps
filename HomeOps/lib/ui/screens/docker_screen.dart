import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/formatters.dart';
import '../../models/connection.dart';
import '../../models/docker.dart';
import '../../models/server.dart';
import '../../services/docker/docker_service.dart';
import '../../services/docker/web_links.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'log_viewer_screen.dart';

class DockerScreen extends ConsumerWidget {
  const DockerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serversProvider).value ?? const [];
    final server = resolveSelectedServer(ref, servers);
    return PageScaffold(
      scrollUnderBar: true,
      title: 'Docker',
      subtitle: 'Containers over SSH (no Docker socket exposure)',
      actions: [if (servers.isNotEmpty) ServerPicker(servers: servers, selected: server)],
      body: server == null
          ? const EmptyState(icon: Icons.dns_outlined, title: 'No servers', message: 'Add a server to manage its containers.')
          : DockerView(key: ValueKey(server.id), server: server),
    );
  }
}

enum _DFilter { all, running, stopped, unhealthy }

class DockerView extends ConsumerStatefulWidget {
  const DockerView({super.key, required this.server, this.embedded = false});
  final ServerConfig server;
  final bool embedded;

  @override
  ConsumerState<DockerView> createState() => _DockerViewState();
}

class _DockerViewState extends ConsumerState<DockerView> {
  final _search = TextEditingController();
  _DFilter _filter = _DFilter.all;
  bool _loading = false;
  bool _stats = false;
  bool _showRemoved = false;
  String? _error;
  final Set<String> _busy = {};
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _stats = ref.read(settingsProvider).dockerStats;
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && !_loading) _refresh(quiet: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool quiet = false}) async {
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      await ref.read(servicesProvider).docker.refresh(widget.server, withStats: _stats, interactive: !quiet);
      if (mounted && _error != null) setState(() => _error = null);
    } on ConnectionFailure catch (f) {
      if (mounted) setState(() => _error = f.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted && !quiet) setState(() => _loading = false);
    }
  }

  Future<void> _act(DockerContainer c, ContainerAction action) async {
    if (action != ContainerAction.start) {
      final ok = await confirmAction(
        context,
        title: '${action.label} ${c.name}?',
        message: '${action.label} container "${c.name}" (${c.image}) on ${widget.server.name}.',
        confirmLabel: action.label,
        destructive: true,
      );
      if (!ok) return;
    }
    setState(() => _busy.add(c.id));
    try {
      final r = await ref.read(servicesProvider).docker.action(widget.server, c, action);
      if (mounted) showSnack(context, r.message, error: !r.success);
    } catch (e) {
      if (mounted) showSnack(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(c.id));
    }
  }

  void _logs(DockerContainer c) {
    final docker = ref.read(servicesProvider).docker;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LogViewerScreen(
        title: 'Logs · ${c.name}',
        subtitle: '${widget.server.name} · ${c.image}',
        load: () => docker.logs(widget.server, c),
        follow: () => docker.followLogs(widget.server, c),
      ),
    ));
  }

  void _inspect(DockerContainer c) {
    final docker = ref.read(servicesProvider).docker;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _InspectScreen(server: widget.server, container: c, docker: docker)));
  }

  /// Web addresses of [c]: the user's own address first, then the ones
  /// worked out from Docker for the address HomeOps uses right now.
  List<WebLink> _linksFor(DockerContainer c, List<DockerContainer> all, Map<String, String> custom) {
    final services = ref.read(servicesProvider);
    final host = services.connections.info(widget.server.id).address ?? widget.server.lastGoodAddress ?? widget.server.host;
    final derived = WebLinks.derive(c, host: host, all: all);
    final own = custom[c.name];
    final u = own == null ? null : Uri.tryParse(own);
    return [
      if (u != null) WebLink(url: u, source: WebLinkSource.custom),
      ...derived.where((l) => l.url.toString() != own),
    ];
  }

  Future<void> _open(WebLink link) async {
    var ok = false;
    try {
      ok = await launchUrl(link.url, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) showSnack(context, 'Could not open ${link.url}', error: true);
  }

  static String _sourceText(WebLink l) {
    if (l.localOnly) return 'Only reachable on the server itself';
    return switch (l.source) {
      WebLinkSource.custom => 'Your own address',
      WebLinkSource.label => 'From the container\'s labels',
      WebLinkSource.published => 'Published port',
      WebLinkSource.hostNetwork => 'Host network: the usual port of this app',
      WebLinkSource.sharedNetwork => 'Port published by the container it shares its network with',
    };
  }

  Future<void> _editLinks(DockerContainer c, List<WebLink> links) async {
    final services = ref.read(servicesProvider);
    final current = services.webLinks.forServer(widget.server.id)[c.name];
    final ctrl = TextEditingController(text: current ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Web page · ${c.name}'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (links.isEmpty) const Text('HomeOps found no web address for this container.'),
              for (final l in links)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(l.localOnly ? Icons.lock_outline : Icons.open_in_new, size: 20),
                  title: Text(l.label),
                  subtitle: Text(_sourceText(l)),
                  onTap: l.localOnly
                      ? null
                      : () {
                          Navigator.of(ctx).pop();
                          _open(l);
                        },
                ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Your own address (optional)', hintText: 'http://192.168.1.20:8096'),
              ),
            ],
          ),
        ),
        actions: [
          if (current != null) TextButton(onPressed: () => Navigator.of(ctx).pop(''), child: const Text('Remove own address')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    ctrl.dispose();
    if (result == null || !mounted) return;
    if (result.isEmpty) {
      services.webLinks.remove(widget.server.id, c.name);
    } else {
      final u = Uri.tryParse(result);
      if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) {
        showSnack(context, 'Enter a full address starting with http:// or https://', error: true);
        return;
      }
      services.webLinks.set(widget.server.id, c.name, u.toString());
    }
    setState(() {});
  }

  bool _matches(DockerContainer c) {
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty &&
        !c.name.toLowerCase().contains(q) &&
        !c.image.toLowerCase().contains(q) &&
        !(c.composeProject ?? '').toLowerCase().contains(q) &&
        !c.id.startsWith(q)) {
      return false;
    }
    return switch (_filter) {
      _DFilter.all => true,
      _DFilter.running => c.isRunning,
      _DFilter.stopped => !c.isRunning,
      _DFilter.unhealthy => c.isUnhealthy || c.state == ContainerState.restarting,
    };
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    final theme = Theme.of(context);
    return ValueListenableBuilder<DockerInventory?>(
      valueListenable: services.docker.stateOf(widget.server.id),
      builder: (context, inv, _) {
        final header = Padding(
          padding: pagePadding(context).copyWith(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (inv?.message != null && inv!.message!.startsWith('offline'))
                StaleBanner(message: 'Server unreachable. Showing containers from ${Fmt.relative(inv.fetchedAt)}.'),
              if (inv?.message == 'cached')
                StaleBanner(message: 'Cached list from ${Fmt.relative(inv!.fetchedAt)}. Refreshing…', icon: Icons.history, color: AppColors.info),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 240,
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(prefixIcon: Icon(Icons.search, size: 18), hintText: 'Search containers'),
                    ),
                  ),
                  for (final f in _DFilter.values)
                    ChoiceChip(
                      label: Text(switch (f) {
                        _DFilter.all => 'All ${inv?.containers.length ?? 0}',
                        _DFilter.running => 'Running ${inv?.running ?? 0}',
                        _DFilter.stopped => 'Stopped ${inv?.stopped ?? 0}',
                        _DFilter.unhealthy => 'Unhealthy ${inv?.unhealthy ?? 0}',
                      }),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  FilterChip(
                    label: const Text('Live stats'),
                    avatar: const Icon(Icons.speed, size: 16),
                    selected: _stats,
                    onSelected: (v) {
                      setState(() => _stats = v);
                      _refresh();
                    },
                  ),
                  FilterChip(
                    label: const Text('Removed'),
                    avatar: const Icon(Icons.history, size: 16),
                    selected: _showRemoved,
                    onSelected: (v) => setState(() => _showRemoved = v),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: _loading ? null : _refresh,
                    icon: _loading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh),
                  ),
                  if (inv?.version != null)
                    Text('Docker ${inv!.version}${inv.usedSudo ? ' · via sudo' : ''}',
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ],
          ),
        );

        if (inv == null) {
          return Column(children: [
            header,
            Expanded(
              child: _error != null
                  ? ErrorState(message: _error!, onRetry: _refresh, icon: Icons.cloud_off, title: 'Could not load containers')
                  : const LoadingState(message: 'Listing containers…'),
            ),
          ]);
        }
        if (inv.availability != DockerAvailability.available) {
          final (icon, title) = switch (inv.availability) {
            DockerAvailability.notInstalled => (Icons.inventory_2_outlined, 'Docker is not installed'),
            DockerAvailability.permissionDenied => (Icons.lock_outline, 'No permission to use Docker'),
            DockerAvailability.daemonDown => (Icons.power_settings_new, 'Docker daemon is not running'),
            _ => (Icons.error_outline, 'Docker unavailable'),
          };
          return Column(children: [
            header,
            Expanded(child: ErrorState(icon: icon, title: title, message: inv.message ?? '', onRetry: _refresh)),
          ]);
        }
        final shown = inv.containers.where(_matches).toList();
        final groups = <String, List<DockerContainer>>{};
        for (final c in shown) {
          groups.putIfAbsent(c.composeProject ?? '', () => []).add(c);
        }
        final keys = groups.keys.toList()..sort((a, b) => a.isEmpty ? 1 : (b.isEmpty ? -1 : a.compareTo(b)));
        final removed = _showRemoved ? services.docker.removed(widget.server.id) : const [];
        final custom = services.webLinks.forServer(widget.server.id);
        return Column(
          children: [
            header,
            Expanded(
              child: shown.isEmpty && removed.isEmpty
                  ? EmptyState(
                      icon: Icons.view_in_ar_outlined,
                      title: inv.containers.isEmpty ? 'No containers' : 'No matching containers',
                      message: inv.containers.isEmpty ? 'This server has no Docker containers.' : null,
                    )
                  : ListView(
                      padding: pagePadding(context).copyWith(top: 0),
                      children: [
                        for (final k in keys) ...[
                          if (keys.length > 1 || k.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
                              child: Row(
                                children: [
                                  Icon(k.isEmpty ? Icons.view_in_ar_outlined : Icons.layers_outlined, size: 16,
                                      color: theme.colorScheme.onSurfaceVariant),
                                  const SizedBox(width: 6),
                                  Text(k.isEmpty ? 'Standalone' : k, style: theme.textTheme.titleSmall),
                                  const SizedBox(width: 6),
                                  Text('${groups[k]!.where((c) => c.isRunning).length}/${groups[k]!.length} running',
                                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                                ],
                              ),
                            ),
                          for (final c in groups[k]!)
                            Builder(builder: (context) {
                              final links = _linksFor(c, inv.containers, custom);
                              return _ContainerTile(
                                container: c,
                                busy: _busy.contains(c.id),
                                link: c.isRunning ? WebLinks.primary(links) : null,
                                onAction: (a) => _act(c, a),
                                onLogs: () => _logs(c),
                                onInspect: () => _inspect(c),
                                onOpen: _open,
                                onLinks: () => _editLinks(c, links),
                              );
                            }),
                        ],
                        if (removed.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                            child: Text('Removed containers', style: theme.textTheme.titleSmall),
                          ),
                          for (final r in removed)
                            ListTile(
                              leading: const Icon(Icons.delete_outline),
                              title: Text(r.name),
                              subtitle: Text('Last seen ${Fmt.dateTimeShort(r.lastSeen)} (${r.lastState ?? 'unknown'}) · removed ${Fmt.relative(r.removedAt)}'),
                              trailing: const Pill(label: 'Removed', color: AppColors.neutral, compact: true),
                            ),
                        ],
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _ContainerTile extends StatelessWidget {
  const _ContainerTile({
    required this.container,
    required this.busy,
    required this.onAction,
    required this.onLogs,
    required this.onInspect,
    required this.onOpen,
    required this.onLinks,
    this.link,
  });

  final DockerContainer container;
  final bool busy;
  final ValueChanged<ContainerAction> onAction;
  final VoidCallback onLogs;
  final VoidCallback onInspect;

  /// Web page to open with one tap (running containers only).
  final WebLink? link;
  final ValueChanged<WebLink> onOpen;
  final VoidCallback onLinks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = container;
    final statePill = switch (c.state) {
      ContainerState.running => const Pill(label: 'Running', color: AppColors.success, icon: Icons.play_circle, compact: true),
      ContainerState.restarting => const Pill(label: 'Restarting', color: AppColors.warning, icon: Icons.sync_problem, compact: true),
      ContainerState.paused => const Pill(label: 'Paused', color: AppColors.info, icon: Icons.pause_circle, compact: true),
      ContainerState.exited || ContainerState.dead => Pill(label: c.state.label, color: AppColors.neutral, icon: Icons.stop_circle_outlined, compact: true),
      _ => Pill(label: c.state.label, color: AppColors.neutral, icon: Icons.circle_outlined, compact: true),
    };
    final healthPill = switch (c.health) {
      'healthy' => const Pill(label: 'Healthy', color: AppColors.success, icon: Icons.favorite, compact: true),
      'unhealthy' => const Pill(label: 'Unhealthy', color: AppColors.danger, icon: Icons.heart_broken, compact: true),
      'starting' => const Pill(label: 'Health: starting', color: AppColors.info, icon: Icons.hourglass_top, compact: true),
      _ => null,
    };
    final details = <String>[
      c.image,
      Fmt.shortId(c.id),
      if (c.ports.isNotEmpty) c.ports,
      if (c.createdAt != null) 'created ${Fmt.relative(c.createdAt)}',
      if (c.restartCount != null && c.restartCount! > 0) '${c.restartCount} restarts',
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(c.name, style: theme.textTheme.titleSmall),
                      statePill,
                      ?healthPill,
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(details.join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  Text(c.status, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  if (c.cpuPercent != null || c.memUsage != null) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 16,
                      children: [
                        Text('CPU ${Fmt.percent(c.cpuPercent, decimals: 1)}', style: theme.textTheme.bodySmall?.copyWith(fontFeatures: tabularFigures)),
                        Text(
                          'Memory ${Fmt.bytes(c.memUsage)}${c.memLimit != null ? ' / ${Fmt.bytes(c.memLimit)}' : ''}'
                          '${c.memPercent != null ? ' (${Fmt.percent(c.memPercent, decimals: 1)})' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(fontFeatures: tabularFigures),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (busy)
              const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
            else ...[
              if (link != null)
                IconButton(
                  tooltip: 'Open ${link!.label} in the browser',
                  icon: Icon(Icons.open_in_new, color: Theme.of(context).colorScheme.primary),
                  onPressed: () => onOpen(link!),
                ),
              if (!c.isRunning)
                IconButton(tooltip: 'Start', icon: const Icon(Icons.play_arrow, color: AppColors.success), onPressed: () => onAction(ContainerAction.start)),
              if (c.isRunning)
                IconButton(tooltip: 'Restart', icon: const Icon(Icons.restart_alt), onPressed: () => onAction(ContainerAction.restart)),
              PopupMenuButton<String>(
                tooltip: 'Container actions',
                onSelected: (v) {
                  switch (v) {
                    case 'logs':
                      onLogs();
                    case 'inspect':
                      onInspect();
                    case 'links':
                      onLinks();
                    default:
                      onAction(ContainerAction.values.firstWhere((a) => a.name == v));
                  }
                },
                itemBuilder: (_) => [
                  if (!c.isRunning) const PopupMenuItem(value: 'start', child: ListTile(leading: Icon(Icons.play_arrow), title: Text('Start'))),
                  if (c.isRunning || c.state == ContainerState.restarting)
                    const PopupMenuItem(value: 'stop', child: ListTile(leading: Icon(Icons.stop), title: Text('Stop'))),
                  const PopupMenuItem(value: 'restart', child: ListTile(leading: Icon(Icons.restart_alt), title: Text('Restart'))),
                  const PopupMenuDivider(),
                  const PopupMenuItem(value: 'logs', child: ListTile(leading: Icon(Icons.article_outlined), title: Text('Logs'))),
                  const PopupMenuItem(value: 'inspect', child: ListTile(leading: Icon(Icons.data_object), title: Text('Inspect'))),
                  const PopupMenuItem(value: 'links', child: ListTile(leading: Icon(Icons.link), title: Text('Web page…'))),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InspectScreen extends StatefulWidget {
  const _InspectScreen({required this.server, required this.container, required this.docker});
  final ServerConfig server;
  final DockerContainer container;
  final DockerService docker;

  @override
  State<_InspectScreen> createState() => _InspectScreenState();
}

class _InspectScreenState extends State<_InspectScreen> {
  bool _reveal = false;

  @override
  Widget build(BuildContext context) {
    return LogViewerScreen(
      key: ValueKey(_reveal),
      title: 'Inspect · ${widget.container.name}',
      subtitle: _reveal ? 'Environment values visible' : 'Environment values hidden',
      load: () => widget.docker.inspect(widget.server, widget.container, revealEnv: _reveal),
      actions: [
        IconButton(
          tooltip: _reveal ? 'Hide environment values' : 'Reveal environment values',
          icon: Icon(_reveal ? Icons.visibility_off : Icons.visibility),
          onPressed: () async {
            if (!_reveal) {
              final ok = await confirmAction(
                context,
                title: 'Reveal environment values?',
                message: 'Environment variables can contain passwords and API keys. Make sure nobody is looking at your screen.',
                confirmLabel: 'Reveal',
              );
              if (!ok) return;
            }
            setState(() => _reveal = !_reveal);
          },
        ),
      ],
    );
  }
}
