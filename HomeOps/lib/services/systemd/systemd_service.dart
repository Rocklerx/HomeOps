import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/shell.dart';
import '../../core/validators.dart';
import '../../data/repositories.dart';
import '../../models/activity.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../models/systemd.dart';
import '../../ssh/connection_manager.dart';
import '../activity_log.dart';
import 'systemd_parsers.dart';

class ServiceActionResult {
  const ServiceActionResult({required this.success, required this.message, this.unit});
  final bool success;
  final String message;
  final SystemdUnit? unit;
}

/// systemd service discovery and control. Unit names come only from the
/// server's own listing and are validated and shell-quoted; verbs are fixed.
class SystemdService {
  SystemdService({
    required ConnectionManager connections,
    required InventoryRepository inventory,
    required SnapshotRepository snapshots,
    required ActivityLog activity,
  })  : _connections = connections,
        _inventory = inventory,
        _snapshots = snapshots,
        _activity = activity;

  final ConnectionManager _connections;
  final InventoryRepository _inventory;
  final SnapshotRepository _snapshots;
  final ActivityLog _activity;

  final Map<String, ValueNotifier<SystemdInventory?>> _state = {};
  final Map<String, Future<SystemdInventory>> _inFlight = {};
  final StreamController<String> _changes = StreamController<String>.broadcast();

  /// Emits a server id whenever its service inventory changed.
  Stream<String> get changes => _changes.stream;

  void _publish(String serverId, SystemdInventory inv) {
    _notifier(serverId).value = inv;
    if (!_changes.isClosed) _changes.add(serverId);
  }

  static const String _listScript =
      'export SYSTEMD_COLORS=0 LC_ALL=C; command -v systemctl >/dev/null 2>&1 || { echo "@@nosystemd"; exit 0; }; '
      'systemctl list-units --type=service --all --no-legend --no-pager --plain 2>/dev/null; '
      "echo '@@files'; systemctl list-unit-files --type=service --no-legend --no-pager 2>/dev/null; true";

  ValueListenable<SystemdInventory?> stateOf(String serverId) => _notifier(serverId);
  SystemdInventory? current(String serverId) => _notifier(serverId).value;

  ValueNotifier<SystemdInventory?> _notifier(String serverId) => _state.putIfAbsent(serverId, () {
        final n = ValueNotifier<SystemdInventory?>(null);
        final snap = _snapshots.get(serverId, 'systemd');
        if (snap?.json is List) {
          n.value = SystemdInventory(
            available: true,
            units: (snap!.json! as List)
                .whereType<Map>()
                .map((e) => SystemdUnit.fromJson(e.cast<String, Object?>()))
                .toList(),
            fetchedAt: snap.time,
            message: 'cached',
          );
        }
        return n;
      });

  Future<SystemdInventory> refresh(ServerConfig server, {bool interactive = false}) {
    // The callback must not return the removed future: whenComplete would
    // then wait for itself and never complete.
    return _inFlight[server.id] ??= _refresh(server, interactive: interactive).whenComplete(() {
      _inFlight.remove(server.id);
    });
  }

  Future<SystemdInventory> _refresh(ServerConfig server, {required bool interactive}) async {
    final conn = _connections.of(server);
    try {
      final r = await conn.run(_listScript, interactive: interactive, timeout: const Duration(seconds: 40));
      SystemdInventory inv;
      if (r.stdout.contains('@@nosystemd')) {
        inv = SystemdInventory(available: false, message: 'systemd is not available on this server.', fetchedAt: DateTime.now());
      } else {
        final units = SystemdParsers.parseUnits(r.stdout);
        inv = SystemdInventory(available: true, units: units, fetchedAt: DateTime.now());
        _snapshots.put(server.id, 'systemd', units.map((u) => u.toJson()).toList());
        final changes = _inventory.reconcile(server.id, 'systemd', {
          for (final u in units)
            if (!u.isNotFound) u.name: (name: u.name, state: '${u.active}/${u.sub}'),
        });
        if (!changes.isEmpty) {
          _activity.record(
            category: ActivityCategory.service,
            action: 'Service inventory changed',
            outcome: ActivityOutcome.info,
            server: server,
            message: [
              if (changes.added.isNotEmpty) 'New: ${changes.added.join(', ')}',
              if (changes.removed.isNotEmpty) 'Removed: ${changes.removed.join(', ')}',
            ].join('. '),
          );
        }
      }
      _publish(server.id, inv);
      return inv;
    } on ConnectionFailure catch (f) {
      final prev = current(server.id);
      _publish(
        server.id,
        prev == null
            ? SystemdInventory(available: false, message: f.message, fetchedAt: DateTime.now())
            : SystemdInventory(available: prev.available, units: prev.units, fetchedAt: prev.fetchedAt, message: 'offline: ${f.message}'),
      );
      rethrow;
    }
  }

  String _checked(ServerConfig server, String unit) {
    if (!Validators.isServiceUnit(unit)) throw ArgumentError('Invalid service name');
    final inv = current(server.id);
    if (inv == null || !inv.units.any((u) => u.name == unit)) {
      throw StateError('Unknown service. Refresh the list and try again.');
    }
    return unit;
  }

  Future<ServiceActionResult> action(ServerConfig server, SystemdUnit unit, ServiceAction action) async {
    final name = _checked(server, unit.name);
    final conn = _connections.of(server);
    ServiceActionResult result;
    try {
      final r = await conn.run(
        'SYSTEMD_COLORS=0 systemctl ${action.verb} -- ${shQuote(name)}',
        privileged: true,
        interactive: true,
        timeout: const Duration(seconds: 120),
      );
      if (!r.ok) {
        final text = r.errorText;
        final hint = SystemdParsers.isPermissionError(text)
            ? (conn.usesSudo
                ? ' The sudo credentials were rejected.'
                : ' This action needs root. Enable sudo in the server settings or connect as a user with rights.')
            : '';
        result = ServiceActionResult(success: false, message: '$text$hint');
      } else {
        final verified = await _show(server, name);
        final ok = switch (action) {
          ServiceAction.start || ServiceAction.restart => verified?.isActive ?? false,
          ServiceAction.stop => !(verified?.isActive ?? true),
          ServiceAction.enable => verified?.unitFileState?.startsWith('enabled') ?? false,
          ServiceAction.disable => verified?.unitFileState == 'disabled',
        };
        result = ServiceActionResult(
          success: ok,
          unit: verified,
          message: ok
              ? '${unit.shortName}: ${action.label.toLowerCase()} succeeded (${verified?.active}/${verified?.sub}, ${verified?.unitFileState}).'
              : '${unit.shortName}: ${action.label.toLowerCase()} returned success but the service is '
                  '${verified?.active}/${verified?.sub} (${verified?.unitFileState}).',
        );
        if (verified != null) _replace(server.id, verified);
      }
    } on ConnectionFailure catch (f) {
      result = ServiceActionResult(success: false, message: f.message);
    }
    _activity.record(
      category: ActivityCategory.service,
      action: '${action.label} service',
      outcome: result.success ? ActivityOutcome.success : ActivityOutcome.failure,
      server: server,
      target: unit.name,
      message: result.message,
    );
    return result;
  }

  Future<SystemdUnit?> _show(ServerConfig server, String name) async {
    final r = await _connections.of(server).run(
          'SYSTEMD_COLORS=0 systemctl show -p Id -p Description -p LoadState -p ActiveState -p SubState -p UnitFileState -- ${shQuote(name)}',
          timeout: const Duration(seconds: 20),
        );
    final m = SystemdParsers.parseShow(r.stdout);
    if (m.isEmpty) return null;
    return SystemdUnit(
      name: name,
      description: m['Description'] ?? '',
      load: m['LoadState'] ?? '',
      active: m['ActiveState'] ?? '',
      sub: m['SubState'] ?? '',
      unitFileState: (m['UnitFileState'] ?? '').isEmpty ? null : m['UnitFileState'],
    );
  }

  void _replace(String serverId, SystemdUnit unit) {
    final inv = current(serverId);
    if (inv == null) return;
    _publish(
      serverId,
      SystemdInventory(
        available: inv.available,
        units: inv.units.map((u) => u.name == unit.name ? unit : u).toList(),
        fetchedAt: DateTime.now(),
      ),
    );
  }

  Future<String> status(ServerConfig server, SystemdUnit unit) async {
    final name = _checked(server, unit.name);
    final r = await _connections.of(server).run(
          'SYSTEMD_COLORS=0 systemctl status --no-pager -l -n 40 -- ${shQuote(name)} 2>&1',
          interactive: true,
          timeout: const Duration(seconds: 30),
        );
    // Exit code 3 means "inactive" and is not an error for status.
    return r.stdout.trim().isEmpty ? r.errorText : r.stdout;
  }

  Future<String> logs(ServerConfig server, SystemdUnit unit, {int lines = 300}) async {
    final name = _checked(server, unit.name);
    final conn = _connections.of(server);
    final cmd = 'journalctl -u ${shQuote(name)} -n ${lines.clamp(10, 10000)} --no-pager -o short-iso 2>&1';
    var r = await conn.run(cmd, interactive: true, timeout: const Duration(seconds: 40), maxBytes: 8 * 1024 * 1024);
    if (SystemdParsers.isJournalRestricted(r.stdout) && conn.usesSudo) {
      r = await conn.run(cmd, privileged: true, interactive: true, timeout: const Duration(seconds: 40), maxBytes: 8 * 1024 * 1024);
    }
    var text = r.stdout.trim().isEmpty ? r.errorText : r.stdout;
    if (SystemdParsers.isJournalRestricted(text)) {
      text = '$text\n\nHint: add the user to the "systemd-journal" or "adm" group, or enable sudo for this server, '
          'to see all log entries.';
    }
    return text;
  }

  List<InventoryItem> removed(String serverId) => _inventory.removedItems(serverId, 'systemd');

  void dispose() {
    _changes.close();
    for (final n in _state.values) {
      n.dispose();
    }
  }
}
