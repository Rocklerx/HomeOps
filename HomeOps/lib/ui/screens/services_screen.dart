import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../models/systemd.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'log_viewer_screen.dart';

class ServicesScreen extends ConsumerWidget {
  const ServicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serversProvider).value ?? const [];
    final server = resolveSelectedServer(ref, servers);
    return PageScaffold(
      scrollUnderBar: true,
      title: 'Services',
      subtitle: 'systemd services',
      actions: [if (servers.isNotEmpty) ServerPicker(servers: servers, selected: server)],
      body: server == null
          ? const EmptyState(icon: Icons.dns_outlined, title: 'No servers', message: 'Add a server to manage its services.')
          : ServicesView(key: ValueKey(server.id), server: server),
    );
  }
}

enum _Filter { all, running, failed, inactive, enabled, disabled }

class ServicesView extends ConsumerStatefulWidget {
  const ServicesView({super.key, required this.server, this.embedded = false});
  final ServerConfig server;
  final bool embedded;

  @override
  ConsumerState<ServicesView> createState() => _ServicesViewState();
}

class _ServicesViewState extends ConsumerState<ServicesView> {
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;
  bool _loading = false;
  String? _error;
  final Set<String> _busy = {};
  bool _showRemoved = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(servicesProvider).systemd.refresh(widget.server, interactive: true);
    } on ConnectionFailure catch (f) {
      if (mounted) setState(() => _error = f.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static const _critical = {'ssh.service', 'sshd.service', 'systemd-networkd.service', 'NetworkManager.service', 'tailscaled.service', 'networking.service', 'dbus.service', 'systemd-journald.service', 'systemd-logind.service'};

  Future<void> _act(SystemdUnit unit, ServiceAction action) async {
    if (action.disruptive) {
      final critical = _critical.contains(unit.name);
      final ok = await confirmAction(
        context,
        title: '${action.label} ${unit.shortName}?',
        message: '${action.label} "${unit.name}" on ${widget.server.name}.',
        confirmLabel: action.label,
        destructive: true,
        warning: critical
            ? 'This service is needed for remote access or core system functions. You may lose the connection to the server.'
            : null,
        requireTyping: critical ? unit.shortName : null,
      );
      if (!ok) return;
    }
    setState(() => _busy.add(unit.name));
    try {
      final r = await ref.read(servicesProvider).systemd.action(widget.server, unit, action);
      if (mounted) showSnack(context, r.message, error: !r.success);
    } catch (e) {
      if (mounted) showSnack(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(unit.name));
    }
  }

  void _openLogs(SystemdUnit unit) {
    final svc = ref.read(servicesProvider).systemd;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LogViewerScreen(
        title: 'Logs · ${unit.shortName}',
        subtitle: '${widget.server.name} · journalctl -u ${unit.name}',
        load: () => svc.logs(widget.server, unit),
      ),
    ));
  }

  void _openStatus(SystemdUnit unit) {
    final svc = ref.read(servicesProvider).systemd;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LogViewerScreen(
        title: 'Status · ${unit.shortName}',
        subtitle: '${widget.server.name} · systemctl status ${unit.name}',
        load: () => svc.status(widget.server, unit),
      ),
    ));
  }

  bool _matches(SystemdUnit u) {
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty && !u.name.toLowerCase().contains(q) && !u.description.toLowerCase().contains(q)) return false;
    return switch (_filter) {
      _Filter.all => true,
      _Filter.running => u.isActive,
      _Filter.failed => u.isFailed,
      _Filter.inactive => !u.isActive && !u.isFailed,
      _Filter.enabled => u.isEnabled,
      _Filter.disabled => u.unitFileState == 'disabled',
    };
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    final theme = Theme.of(context);
    return ValueListenableBuilder<SystemdInventory?>(
      valueListenable: services.systemd.stateOf(widget.server.id),
      builder: (context, inv, _) {
        final units = (inv?.units ?? const <SystemdUnit>[]).where((u) => !u.isNotFound).toList();
        final shown = units.where(_matches).toList();
        final removed = _showRemoved ? services.systemd.removed(widget.server.id) : const [];
        final header = Padding(
          padding: pagePadding(context).copyWith(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (inv?.message != null && inv!.message!.startsWith('offline'))
                StaleBanner(message: 'Server unreachable. Showing the list from ${Fmt.relative(inv.fetchedAt)}.'),
              if (inv?.message == 'cached')
                StaleBanner(message: 'Cached list from ${Fmt.relative(inv!.fetchedAt)}. Refreshing…', icon: Icons.history, color: AppColors.info),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 260,
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(prefixIcon: Icon(Icons.search, size: 18), hintText: 'Search services'),
                    ),
                  ),
                  for (final f in _Filter.values)
                    ChoiceChip(
                      label: Text(switch (f) {
                        _Filter.all => 'All ${units.length}',
                        _Filter.running => 'Running ${inv?.active ?? 0}',
                        _Filter.failed => 'Failed ${inv?.failed ?? 0}',
                        _Filter.inactive => 'Inactive',
                        _Filter.enabled => 'Enabled',
                        _Filter.disabled => 'Disabled',
                      }),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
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
                  ? ErrorState(message: _error!, onRetry: _refresh, icon: Icons.cloud_off, title: 'Could not load services')
                  : const LoadingState(message: 'Reading systemd units…'),
            ),
          ]);
        }
        if (!inv.available) {
          return Column(children: [
            header,
            Expanded(
              child: ErrorState(
                title: 'Services unavailable',
                message: inv.message ?? 'systemd is not available.',
                onRetry: _refresh,
                icon: Icons.settings_suggest_outlined,
              ),
            ),
          ]);
        }
        return Column(
          children: [
            header,
            Expanded(
              child: shown.isEmpty && removed.isEmpty
                  ? const EmptyState(icon: Icons.search_off, title: 'No matching services')
                  : ListView.builder(
                      padding: pagePadding(context).copyWith(top: 0),
                      itemCount: shown.length + (removed.isEmpty ? 0 : removed.length + 1),
                      itemBuilder: (context, i) {
                        if (i >= shown.length) {
                          final j = i - shown.length;
                          if (j == 0) {
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
                              child: Text('Removed services', style: theme.textTheme.titleSmall),
                            );
                          }
                          final r = removed[j - 1];
                          return ListTile(
                            leading: const Icon(Icons.delete_outline),
                            title: Text(r.name),
                            subtitle: Text('Last seen ${Fmt.dateTimeShort(r.lastSeen)} · removed ${Fmt.relative(r.removedAt)}'),
                            trailing: const Pill(label: 'Removed', color: AppColors.neutral, compact: true),
                          );
                        }
                        final u = shown[i];
                        return _UnitTile(
                          unit: u,
                          busy: _busy.contains(u.name),
                          onAction: (a) => _act(u, a),
                          onLogs: () => _openLogs(u),
                          onStatus: () => _openStatus(u),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _UnitTile extends StatelessWidget {
  const _UnitTile({required this.unit, required this.busy, required this.onAction, required this.onLogs, required this.onStatus});

  final SystemdUnit unit;
  final bool busy;
  final ValueChanged<ServiceAction> onAction;
  final VoidCallback onLogs;
  final VoidCallback onStatus;

  static Pill activePill(SystemdUnit u) {
    if (u.isFailed) return const Pill(label: 'Failed', color: AppColors.danger, icon: Icons.error, compact: true);
    if (u.isActive) {
      return Pill(
        label: u.sub == 'running' ? 'Running' : 'Active (${u.sub})',
        color: AppColors.success,
        icon: Icons.play_circle,
        compact: true,
      );
    }
    if (u.active == 'activating' || u.active == 'deactivating' || u.active == 'reloading') {
      return Pill(label: u.active, color: AppColors.info, icon: Icons.sync, compact: true);
    }
    return const Pill(label: 'Stopped', color: AppColors.neutral, icon: Icons.stop_circle_outlined, compact: true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final file = unit.unitFileState;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        onTap: onStatus,
        title: Row(
          children: [
            Flexible(child: Text(unit.shortName, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall)),
            const SizedBox(width: 8),
            activePill(unit),
            if (file != null) ...[
              const SizedBox(width: 6),
              Pill(
                label: file,
                color: file.startsWith('enabled') ? AppColors.primary : (file == 'masked' ? AppColors.danger : AppColors.neutral),
                icon: file.startsWith('enabled') ? Icons.toggle_on_outlined : Icons.toggle_off_outlined,
                compact: true,
              ),
            ],
          ],
        ),
        subtitle: Text(
          unit.description.isEmpty ? unit.name : unit.description,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: busy
            ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
            : PopupMenuButton<String>(
                tooltip: 'Service actions',
                onSelected: (v) {
                  switch (v) {
                    case 'logs':
                      onLogs();
                    case 'status':
                      onStatus();
                    default:
                      onAction(ServiceAction.values.firstWhere((a) => a.name == v));
                  }
                },
                itemBuilder: (_) => [
                  if (!unit.isActive)
                    const PopupMenuItem(value: 'start', child: ListTile(leading: Icon(Icons.play_arrow), title: Text('Start'))),
                  if (unit.isActive)
                    const PopupMenuItem(value: 'stop', child: ListTile(leading: Icon(Icons.stop), title: Text('Stop'))),
                  const PopupMenuItem(value: 'restart', child: ListTile(leading: Icon(Icons.restart_alt), title: Text('Restart'))),
                  if (unit.canToggleEnable && !unit.isEnabled)
                    const PopupMenuItem(value: 'enable', child: ListTile(leading: Icon(Icons.toggle_on_outlined), title: Text('Enable at boot'))),
                  if (unit.canToggleEnable && unit.isEnabled)
                    const PopupMenuItem(value: 'disable', child: ListTile(leading: Icon(Icons.toggle_off_outlined), title: Text('Disable at boot'))),
                  const PopupMenuDivider(),
                  const PopupMenuItem(value: 'status', child: ListTile(leading: Icon(Icons.info_outline), title: Text('Status'))),
                  const PopupMenuItem(value: 'logs', child: ListTile(leading: Icon(Icons.article_outlined), title: Text('Logs'))),
                ],
              ),
      ),
    );
  }
}
