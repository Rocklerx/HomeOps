import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../services/wol/wol.dart';
import '../../services/wol/wol_service.dart';
import '../../state/providers.dart';
import '../theme.dart';
import 'common.dart';

/// Opens the wake-up progress dialog for [server].
Future<void> showWakeDialog(BuildContext context, ServerConfig server) =>
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => _WakeDialog(server: server));

/// Opens the Wake-on-LAN settings of [server].
Future<void> showWolSettings(BuildContext context, ServerConfig server) =>
    showDialog<void>(context: context, builder: (_) => _WolSettingsDialog(server: server));

class _WakeDialog extends ConsumerStatefulWidget {
  const _WakeDialog({required this.server});
  final ServerConfig server;

  @override
  ConsumerState<_WakeDialog> createState() => _WakeDialogState();
}

class _WakeDialogState extends ConsumerState<_WakeDialog> {
  final List<WakeEvent> _events = [];
  StreamSubscription<WakeEvent>? _sub;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _sub = ref.read(servicesProvider).wol.wake(widget.server).listen(
          (e) => setState(() => _events.add(e)),
          onDone: () => setState(() => _done = true),
          onError: (Object e) => setState(() {
            _events.add(WakeEvent(WakeStep.failed, '$e'));
            _done = true;
          }),
        );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final online = _events.any((e) => e.step == WakeStep.online);
    return AlertDialog(
      title: Text('Wake ${widget.server.name}'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final e in _events)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      switch (e.step) {
                        WakeStep.sent => Icons.check_circle_outline,
                        WakeStep.online => Icons.power,
                        WakeStep.waiting => Icons.hourglass_top,
                        WakeStep.skipped => Icons.info_outline,
                        WakeStep.failed || WakeStep.timeout => Icons.error_outline,
                      },
                      size: 18,
                      color: switch (e.step) {
                        WakeStep.sent || WakeStep.online => AppColors.success,
                        WakeStep.waiting || WakeStep.skipped => AppColors.info,
                        WakeStep.failed || WakeStep.timeout => AppColors.danger,
                      },
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: Text(e.message, style: theme.textTheme.bodyMedium)),
                  ],
                ),
              ),
            if (!_done) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
      actions: [
        if (!_done)
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close (keep trying in the background)'))
        else
          FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(online ? 'Done' : 'Close')),
      ],
    );
  }
}

class _WolSettingsDialog extends ConsumerStatefulWidget {
  const _WolSettingsDialog({required this.server});
  final ServerConfig server;

  @override
  ConsumerState<_WolSettingsDialog> createState() => _WolSettingsDialogState();
}

class _WolSettingsDialogState extends ConsumerState<_WolSettingsDialog> {
  late ServerConfig _s = widget.server;
  late final _mac = TextEditingController(text: widget.server.wolMac ?? '');
  late final _broadcast = TextEditingController(text: widget.server.wolBroadcast ?? '');
  late final _port = TextEditingController(text: '${widget.server.wolPort}');
  late final Set<String> _relays = {...widget.server.wolRelayIds};
  bool _detecting = false;
  String? _error;

  @override
  void dispose() {
    _mac.dispose();
    _broadcast.dispose();
    _port.dispose();
    super.dispose();
  }

  Future<void> _detect() async {
    setState(() {
      _detecting = true;
      _error = null;
    });
    try {
      final services = ref.read(servicesProvider);
      // Detection keeps hand-entered values, so clear the flag first.
      final cleared = _s.copyWith(wolManual: false);
      services.servers.upsert(cleared);
      final d = await services.wol.detect(cleared, interactive: true);
      setState(() {
        _s = d;
        _mac.text = d.wolMac ?? '';
        _broadcast.text = d.wolBroadcast ?? '';
      });
    } on ConnectionFailure catch (f) {
      setState(() => _error = f.message);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  void _save() {
    final macText = _mac.text.trim();
    final mac = macText.isEmpty ? null : Wol.normalizeMac(macText);
    if (macText.isNotEmpty && mac == null) {
      setState(() => _error = 'That is not a valid MAC address (e.g. 3c:7c:3f:12:ab:cd).');
      return;
    }
    final bText = _broadcast.text.trim();
    if (bText.isNotEmpty && !Wol.isIPv4(bText)) {
      setState(() => _error = 'The broadcast address must look like 192.168.1.255.');
      return;
    }
    final port = int.tryParse(_port.text.trim());
    if (port == null || port < 1 || port > 65535) {
      setState(() => _error = 'The port must be a number from 1 to 65535 (usually 9).');
      return;
    }
    final manual = mac != _s.wolMac || (bText.isEmpty ? null : bText) != _s.wolBroadcast;
    final updated = _s.copyWith(
      wolMac: mac,
      clearWolMac: mac == null,
      wolBroadcast: bText.isEmpty ? null : bText,
      clearWolBroadcast: bText.isEmpty,
      wolPort: port,
      wolRelayIds: _relays.toList(),
      wolManual: _s.wolManual || manual,
    );
    final services = ref.read(servicesProvider);
    services.servers.upsert(updated);
    services.connections.of(updated);
    Navigator.of(context).pop();
    showSnack(context, 'Wake-on-LAN settings saved');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final services = ref.watch(servicesProvider);
    final others = (ref.watch(serversProvider).value ?? const <ServerConfig>[]).where((s) => s.id != _s.id).toList();
    final auto = Wol.relaysFor(_s.copyWith(wolRelayIds: const []), others.followedBy([_s]).toList());
    final connected = services.connections.of(_s).isConnected;
    final armed = Wol.isArmed(_s.wolArmed);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return AlertDialog(
      title: Text('Wake-on-LAN · ${_s.name}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'HomeOps reads these details by itself while the server is on. To wake it, the "magic packet" is sent '
                'from this device and through other servers on the same network.',
                style: muted,
              ),
              const SizedBox(height: 12),
              TextField(controller: _mac, decoration: const InputDecoration(labelText: 'Network card address (MAC)')),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(controller: _broadcast, decoration: const InputDecoration(labelText: 'Broadcast address')),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _port,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Port'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text('Wake through', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                _relays.isEmpty
                    ? (auto.isEmpty
                        ? 'Automatic: no other server is known to be on the same network yet.'
                        : 'Automatic: ${auto.map((s) => s.name).join(', ')} (same network).')
                    : 'Only the servers selected below.',
                style: muted,
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final o in others)
                    FilterChip(
                      label: Text(o.name),
                      selected: _relays.contains(o.id),
                      onSelected: (v) => setState(() => v ? _relays.add(o.id) : _relays.remove(o.id)),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              _info(context, 'Network interface', _s.wolInterface ?? Fmt.unknown),
              _info(
                context,
                'Wake-on-LAN on the card',
                switch (armed) {
                  true => 'On',
                  false => 'Off - switch it on in the BIOS and with ethtool',
                  null => 'Unknown (needs sudo and ethtool to check)',
                },
                color: armed == false ? AppColors.danger : null,
              ),
              if (_s.wolWireless)
                _info(context, 'Connection', 'Wi-Fi - Wake-on-LAN usually needs a network cable', color: AppColors.warning),
              _info(context, 'Can wake other servers with', _s.wolTools.where((t) => t != 'ethtool').join(', ').ifEmpty('nothing found')),
              _info(context, 'Last checked', _s.wolCheckedAt == null ? 'never' : Fmt.relative(_s.wolCheckedAt)),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.danger)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: connected && !_detecting ? _detect : null,
          icon: _detecting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.search, size: 18),
          label: Text(connected ? 'Detect again' : 'Detect (server must be on)'),
        ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }

  Widget _info(BuildContext context, String label, String value, {Color? color}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 190, child: Text(label, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
          Expanded(child: Text(value, style: theme.textTheme.bodySmall?.copyWith(color: color))),
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
