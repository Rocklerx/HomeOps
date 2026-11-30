import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/server.dart';
import '../../services/storage/drive_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import 'common.dart';

/// Mount, check, "why" and safe unmount for one external drive (1.5.0).
///
/// Mount runs `mount <mount point>` on the server as its /etc/fstab says,
/// then checks that the drive in fstab is what got mounted. While it runs
/// the button says so; afterwards the result stays in words (never only a
/// colour), with the server's own output under "Details".
class DriveActions extends ConsumerStatefulWidget {
  const DriveActions({super.key, required this.server, required this.mount, required this.mounted, this.autoStart = false});
  final ServerConfig server;
  final String mount;

  /// What the last metrics said.
  final bool mounted;

  /// Start mounting right away (the "Mount" of a message).
  final bool autoStart;

  @override
  ConsumerState<DriveActions> createState() => _DriveActionsState();
}

class _DriveActionsState extends ConsumerState<DriveActions> {
  String? _busy;
  DriveResult? _result;
  DriveCheck? _check;
  List<DriveContainer> _containers = const [];
  List<String>? _restarted;

  @override
  void initState() {
    super.initState();
    if (widget.autoStart && !widget.mounted) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_mount()));
  }

  DriveService get _drives => ref.read(servicesProvider).drives;

  Future<void> _mount() async {
    if (_busy != null) return;
    setState(() {
      _busy = 'Mounting…';
      _result = null;
      _restarted = null;
      _containers = const [];
    });
    final r = await _drives.mount(widget.server, widget.mount);
    var containers = const <DriveContainer>[];
    if (r.success) {
      unawaited(ref.read(servicesProvider).monitor.refreshNow(widget.server.id));
      containers = await _drives.containersUsing(widget.server, widget.mount);
    }
    if (!mounted) return;
    setState(() {
      _busy = null;
      _result = r;
      _check = r.check;
      _containers = [for (final c in containers) if (c.running) c];
    });
  }

  Future<void> _checkNow() async {
    setState(() => _busy = 'Checking…');
    final c = await _drives.check(widget.server, widget.mount);
    if (!mounted) return;
    setState(() {
      _busy = null;
      _check = c;
      _result = null;
    });
  }

  Future<void> _unmount() async {
    final ok = await confirmAction(
      context,
      title: 'Unmount ${widget.mount}?',
      message: 'HomeOps first checks that no program and no container uses the drive; nothing is forced. '
          'Services that keep their data there (Nextcloud, backups, media) stop seeing it until it is mounted again.',
      confirmLabel: 'Unmount',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = 'Unmounting…';
      _result = null;
    });
    final r = await _drives.unmount(widget.server, widget.mount);
    if (r.success) unawaited(ref.read(servicesProvider).monitor.refreshNow(widget.server.id));
    if (!mounted) return;
    setState(() {
      _busy = null;
      _result = r;
      _check = r.check;
    });
  }

  Future<void> _why() async {
    setState(() => _busy = 'Reading the system log…');
    final text = await _drives.why(widget.server, widget.mount);
    if (!mounted) return;
    setState(() => _busy = null);
    await _showText(context, 'Why ${widget.mount} is not mounted', text);
  }

  Future<void> _restart() async {
    setState(() => _busy = 'Restarting containers…');
    final out = await _drives.restartContainers(widget.server, [for (final c in _containers) c.name]);
    if (!mounted) return;
    setState(() {
      _busy = null;
      _restarted = out;
      _containers = const [];
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final c = _check;
    final isMounted = c?.isMounted ?? (r?.success == true ? true : widget.mounted);
    final notDetected = c?.state == DriveState.notDetected;
    final failed = r != null && !r.success;
    final busy = _busy != null;
    final mountLabel = notDetected ? 'Check again' : (failed ? 'Retry mount' : 'Mount');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (!isMounted)
          FilledButton.icon(
            onPressed: busy ? null : (notDetected ? _checkNow : _mount),
            icon: busy && _busy == 'Mounting…'
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(notDetected ? Icons.refresh : Icons.usb, size: 18),
            label: Text(busy && _busy == 'Mounting…' ? 'Mounting…' : mountLabel),
          ),
        if (!isMounted) TextButton(onPressed: busy ? null : _why, child: const Text('Why?')),
        if (isMounted) TextButton.icon(onPressed: busy ? null : _checkNow, icon: const Icon(Icons.fact_check_outlined, size: 18), label: const Text('Check')),
        if (isMounted) TextButton.icon(onPressed: busy ? null : _unmount, icon: const Icon(Icons.eject, size: 18), label: const Text('Safely unmount')),
        if (busy && _busy != 'Mounting…') Text(_busy!, style: Neon.muted(context, size: 12)),
      ]),
      if (r != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(r.success ? Icons.check_circle_outline : Icons.error_outline, size: 16, color: r.success ? AppColors.success : AppColors.danger),
            const SizedBox(width: 6),
            Expanded(child: Text(r.message, style: TextStyle(fontSize: 12.5, color: r.success ? null : AppColors.danger))),
            if (r.output.isNotEmpty) TextButton(onPressed: () => _showText(context, 'What the server said', r.output.replaceAll(RegExp(r'^@@.*$', multiLine: true), '').trim()), child: const Text('Details')),
          ]),
        )
      else if (c != null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(c.message, style: TextStyle(fontSize: 12.5, color: c.state == DriveState.wrongDevice || c.state == DriveState.unknown ? AppColors.warning : null)),
        ),
      if (_containers.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('Running while the drive was away: ${_containers.map((c) => c.name).join(', ')}', style: const TextStyle(fontSize: 12.5)),
            OutlinedButton(onPressed: busy ? null : _restart, child: Text('Restart ${_containers.length == 1 ? 'it' : 'them'}')),
          ]),
        ),
      if (_restarted != null) for (final l in _restarted!) Text(l, style: Neon.muted(context, size: 12)),
    ]);
  }
}

Future<void> _showText(BuildContext context, String title, String text) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(child: SelectableText(text.isEmpty ? '(nothing)' : text, style: const TextStyle(fontFamily: 'monospace', fontSize: 12))),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close'))],
      ),
    );

/// The Mount of a "not connected" message or a server card: a sheet that
/// mounts right away and shows how it went.
Future<void> showDriveMountSheet(BuildContext context, ServerConfig server, String mount) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${server.name}: $mount', style: Neon.heading(ctx, size: 16)),
            const SizedBox(height: 4),
            Text('HomeOps mounts it as the server\'s /etc/fstab says and then checks that it is the right drive. It never repairs or formats a drive.',
                style: Neon.muted(ctx, size: 12.5)),
            const SizedBox(height: 10),
            DriveActions(server: server, mount: mount, mounted: false, autoStart: true),
          ]),
        ),
      ),
    );
