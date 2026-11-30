import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/metrics.dart';
import '../../models/server.dart';
import '../../services/app_services.dart';
import '../../services/monitoring/disk_meters.dart';
import '../theme.dart';
import 'common.dart';

/// Lets the user choose which disks of [server] get their own meter (on the
/// server overview and the start page) and name them.
Future<void> showDiskMetersDialog(BuildContext context, AppServices services, ServerConfig server, List<DiskUsage> disks) {
  return showDialog<void>(
    context: context,
    builder: (_) => _DiskMetersDialog(services: services, server: server, disks: disks),
  );
}

class _DiskMetersDialog extends StatefulWidget {
  const _DiskMetersDialog({required this.services, required this.server, required this.disks});
  final AppServices services;
  final ServerConfig server;
  final List<DiskUsage> disks;

  @override
  State<_DiskMetersDialog> createState() => _DiskMetersDialogState();
}

class _DiskMetersDialogState extends State<_DiskMetersDialog> {
  final Map<String, TextEditingController> _labels = {};
  final Set<String> _selected = {};
  final List<String> _mounts = [];
  final _newMount = TextEditingController();
  String? _newMountError;

  @override
  void initState() {
    super.initState();
    final current = widget.server.diskMeters ?? automaticMeters(ServerMetrics(timestamp: DateTime.now(), disks: widget.disks));
    for (final d in widget.disks) {
      if (d.mount == '/') continue;
      _add(d.mount, '');
    }
    for (final m in current) {
      _add(m.mount, m.label);
      _selected.add(m.mount);
    }
  }

  void _add(String mount, String label) {
    if (!_mounts.contains(mount)) _mounts.add(mount);
    final c = _labels.putIfAbsent(mount, TextEditingController.new);
    if (label.isNotEmpty) c.text = label;
  }

  @override
  void dispose() {
    for (final c in _labels.values) {
      c.dispose();
    }
    _newMount.dispose();
    super.dispose();
  }

  DiskUsage? _usage(String mount) => widget.disks.where((d) => d.mountedAt(mount)).firstOrNull;

  void _addMount() {
    final v = _newMount.text.trim();
    if (!RegExp(r'^/[^\s]*$').hasMatch(v) || v.length > 200) {
      setState(() => _newMountError = 'A mount point starts with / (for example /mnt/hdd)');
      return;
    }
    setState(() {
      _newMountError = null;
      _add(v, '');
      _selected.add(v);
      _newMount.clear();
    });
  }

  void _save({bool automatic = false}) {
    final meters = [
      for (final m in _mounts)
        if (_selected.contains(m)) DiskMeter(mount: m, label: _labels[m]!.text.trim()),
    ];
    final updated = automatic ? widget.server.copyWith(automaticDiskMeters: true) : widget.server.copyWith(diskMeters: meters);
    widget.services.saveServer(updated);
    Navigator.of(context).pop();
    showSnack(context, automatic ? 'Disk meters are automatic again' : 'Disk meters saved');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Disk meters'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Chosen disks get their own meter on the server overview and the start page. '
                'A disk that is not mounted shows "Not connected".',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              if (_mounts.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('No other disks are mounted. Add a mount point below.', style: theme.textTheme.bodySmall),
                ),
              for (final mount in _mounts) _row(context, mount),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _newMount,
                      decoration: InputDecoration(labelText: 'Add a mount point', hintText: '/mnt/hdd', errorText: _newMountError),
                      onSubmitted: (_) => _addMount(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: OutlinedButton(onPressed: _addMount, child: const Text('Add')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.server.diskMeters != null)
          TextButton(onPressed: () => _save(automatic: true), child: const Text('Automatic')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }

  Widget _row(BuildContext context, String mount) {
    final theme = Theme.of(context);
    final usage = _usage(mount);
    final on = _selected.contains(mount);
    final facts = usage == null
        ? 'Not mounted now'
        : '${Fmt.bytes(usage.total)} · ${Fmt.percent(usage.percent)} used · ${usage.fsType}${usage.removable ? ' · USB' : ''}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Checkbox(
            value: on,
            onChanged: (v) => setState(() => v == true ? _selected.add(mount) : _selected.remove(mount)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(child: Text(mount, style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis)),
                    if (usage?.removable ?? false) ...[
                      const SizedBox(width: 6),
                      const Pill(label: 'External', color: AppColors.info, icon: Icons.usb, compact: true),
                    ],
                  ],
                ),
                Text(facts, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                if (on)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: TextField(
                      controller: _labels[mount],
                      decoration: InputDecoration(labelText: 'Name on the meter', hintText: DiskMeter.defaultLabel(mount)),
                      maxLength: 24,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
