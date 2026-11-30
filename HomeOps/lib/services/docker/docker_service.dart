import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../../core/app_log.dart';
import '../../core/shell.dart';
import '../../core/validators.dart';
import '../../data/repositories.dart';
import '../../models/activity.dart';
import '../../models/connection.dart';
import '../../models/docker.dart';
import '../../models/server.dart';
import '../../ssh/connection_manager.dart';
import '../activity_log.dart';
import 'docker_parsers.dart';

/// Result of a container control action, after verifying the real state.
class ContainerActionResult {
  const ContainerActionResult({required this.success, required this.message, this.state});
  final bool success;
  final String message;
  final ContainerState? state;
}

/// Docker management through validated SSH commands. HomeOps never exposes or
/// forwards the Docker socket; only fixed `docker` sub-commands with
/// validated container ids are executed.
class DockerService {
  DockerService({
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

  final Map<String, ValueNotifier<DockerInventory?>> _state = {};
  final Map<String, Future<DockerInventory>> _inFlight = {};
  final StreamController<String> _changes = StreamController<String>.broadcast();

  /// Emits a server id whenever its Docker inventory changed.
  Stream<String> get changes => _changes.stream;

  void _publish(String serverId, DockerInventory inv) {
    _notifier(serverId).value = inv;
    if (!_changes.isClosed) _changes.add(serverId);
  }

  /// `index` is used instead of `.State.Health` because Docker evaluates
  /// inspect templates with missingkey=error, and `.Health` is absent for
  /// containers without a health check.
  static const inspectFormat =
      '{{.Id}}|{{.RestartCount}}|{{with index .State "Health"}}{{.Status}}{{end}}|{{.State.StartedAt}}|{{.State.Status}}'
      '|{{.HostConfig.NetworkMode}}';
  static const _inspectFormat = inspectFormat;

  static const String _listScript =
      "docker ps -a --no-trunc --format '{{json .}}' && echo '@@inspect' && "
      "ids=\$(docker ps -aq --no-trunc) && if [ -n \"\$ids\" ]; then docker inspect --format '$_inspectFormat' \$ids; fi";

  ValueListenable<DockerInventory?> stateOf(String serverId) => _notifier(serverId);

  DockerInventory? current(String serverId) => _notifier(serverId).value;

  ValueNotifier<DockerInventory?> _notifier(String serverId) => _state.putIfAbsent(serverId, () {
        final n = ValueNotifier<DockerInventory?>(null);
        final snap = _snapshots.get(serverId, 'docker');
        if (snap?.json is List) {
          final list = (snap!.json! as List)
              .whereType<Map>()
              .map((e) => DockerContainer.fromJson(e.cast<String, Object?>()))
              .toList();
          n.value = DockerInventory(
            availability: DockerAvailability.available,
            containers: list,
            fetchedAt: snap.time,
            message: 'cached',
          );
        }
        return n;
      });

  /// Lists containers (and optionally live CPU/memory stats).
  Future<DockerInventory> refresh(ServerConfig server, {bool withStats = false, bool interactive = false}) {
    final key = '${server.id}:$withStats';
    // The callback must not return the removed future: whenComplete would
    // then wait for itself and never complete.
    return _inFlight[key] ??= _refresh(server, withStats: withStats, interactive: interactive).whenComplete(() {
      _inFlight.remove(key);
    });
  }

  Future<DockerInventory> _refresh(ServerConfig server, {required bool withStats, required bool interactive}) async {
    final conn = _connections.of(server);
    DockerInventory inv;
    try {
      var useSudo = conn.dockerNeedsSudo && conn.usesSudo;
      var r = await conn.run(_listScript, privileged: useSudo, interactive: interactive, timeout: const Duration(seconds: 40));
      if (r.exitCode != 0 && !useSudo && conn.usesSudo &&
          DockerParsers.classifyError(r.errorText, r.exitCode) == DockerAvailability.permissionDenied) {
        useSudo = true;
        conn.dockerNeedsSudo = true;
        r = await conn.run(_listScript, privileged: true, interactive: interactive, timeout: const Duration(seconds: 40));
      }
      if (r.exitCode != 0 && !r.stdout.contains('@@inspect')) {
        final availability = DockerParsers.classifyError(r.errorText, r.exitCode);
        inv = DockerInventory(
          availability: availability,
          message: _availabilityMessage(availability, r.errorText, conn.usesSudo),
          fetchedAt: DateTime.now(),
        );
      } else {
        final parts = r.stdout.split('@@inspect');
        var containers = DockerParsers.parsePs(parts.first);
        if (parts.length > 1) {
          final details = DockerParsers.parseInspectLines(parts[1]);
          containers = containers.map((c) {
            final d = details[c.id];
            return d == null
                ? c
                : c.withInspect(
                    restartCount: d.restarts,
                    health: d.health,
                    startedAt: d.startedAt,
                    state: d.state,
                    networkMode: d.networkMode,
                  );
          }).toList();
        }
        if (withStats && containers.any((c) => c.isRunning)) {
          try {
            final s = await conn.run(
              "docker stats --no-stream --no-trunc --format '{{json .}}'",
              privileged: useSudo,
              timeout: const Duration(seconds: 30),
            );
            final stats = DockerParsers.parseStats(s.stdout);
            containers = containers.map((c) {
              final st = stats[c.id] ?? stats[c.shortId];
              return st == null ? c : c.withStats(cpu: st.cpu, mem: st.mem, limit: st.limit, memPct: st.memPct);
            }).toList();
          } catch (e) {
            log.w('docker', 'stats failed on ${server.name}', e);
          }
        }
        String? version;
        final v = current(server.id)?.version;
        version = v;
        if (version == null) {
          try {
            final vr = await conn.run("docker version --format '{{.Server.Version}}'",
                privileged: useSudo, timeout: const Duration(seconds: 15));
            if (vr.ok) version = vr.stdout.trim();
          } catch (_) {}
        }
        inv = DockerInventory(
          availability: DockerAvailability.available,
          containers: containers,
          version: version,
          fetchedAt: DateTime.now(),
          usedSudo: useSudo,
        );
        _snapshots.put(server.id, 'docker', containers.map((c) => c.toJson()).toList());
        final changes = _inventory.reconcile(server.id, 'docker', {
          for (final c in containers) c.name: (name: c.name, state: c.state.name),
        });
        if (!changes.isEmpty) {
          _activity.record(
            category: ActivityCategory.docker,
            action: 'Container inventory changed',
            outcome: ActivityOutcome.info,
            server: server,
            message: [
              if (changes.added.isNotEmpty) 'New: ${changes.added.join(', ')}',
              if (changes.removed.isNotEmpty) 'Removed: ${changes.removed.join(', ')}',
            ].join('. '),
          );
        }
      }
    } on ConnectionFailure catch (f) {
      final prev = current(server.id);
      if (prev != null && prev.availability == DockerAvailability.available) {
        inv = DockerInventory(
          availability: prev.availability,
          containers: prev.containers,
          version: prev.version,
          fetchedAt: prev.fetchedAt,
          message: 'offline: ${f.message}',
        );
      } else {
        inv = DockerInventory(availability: DockerAvailability.unknown, message: f.message, fetchedAt: DateTime.now());
      }
      _publish(server.id, inv);
      rethrow;
    }
    _publish(server.id, inv);
    return inv;
  }

  String _availabilityMessage(DockerAvailability a, String raw, bool sudoConfigured) {
    switch (a) {
      case DockerAvailability.notInstalled:
        return 'Docker is not installed on this server.';
      case DockerAvailability.permissionDenied:
        return sudoConfigured
            ? 'Docker refused access even with sudo. Check the sudo password / sudoers rules.'
            : 'This user cannot access Docker. Add it to the "docker" group (sudo usermod -aG docker <user>) '
                'or enable sudo for this server in its settings.';
      case DockerAvailability.daemonDown:
        return 'The Docker daemon is not running.';
      case DockerAvailability.unknown:
      case DockerAvailability.available:
        return raw.length > 300 ? '${raw.substring(0, 300)}…' : raw;
    }
  }

  String _checkedId(ServerConfig server, String containerId) {
    if (!Validators.isContainerId(containerId)) {
      throw ArgumentError('Invalid container id');
    }
    final inv = current(server.id);
    if (inv == null || !inv.containers.any((c) => c.id == containerId)) {
      throw StateError('Unknown container. Refresh the list and try again.');
    }
    return containerId;
  }

  /// Starts, stops or restarts a container and verifies the resulting state.
  Future<ContainerActionResult> action(ServerConfig server, DockerContainer container, ContainerAction action) async {
    final id = _checkedId(server, container.id);
    final conn = _connections.of(server);
    final sudo = conn.dockerNeedsSudo && conn.usesSudo;
    final cmd = 'docker ${action.verb} ${shQuote(id)}';
    ContainerActionResult result;
    try {
      final r = await conn.run(cmd, privileged: sudo, interactive: true, timeout: const Duration(seconds: 90));
      if (!r.ok) {
        result = ContainerActionResult(success: false, message: r.errorText);
      } else {
        final verify = await conn.run(
          "docker inspect --format '$_inspectFormat' ${shQuote(id)}",
          privileged: sudo,
          timeout: const Duration(seconds: 20),
        );
        final d = DockerParsers.parseInspectLines(verify.stdout)[id];
        final state = d?.state ?? ContainerState.unknown;
        final expected = action == ContainerAction.stop ? ContainerState.exited : ContainerState.running;
        final ok = state == expected;
        result = ContainerActionResult(
          success: ok,
          state: state,
          message: ok
              ? '${container.name}: ${action.label.toLowerCase()} completed (now ${state.label.toLowerCase()}).'
              : '${container.name}: ${action.label.toLowerCase()} was sent but the container is ${state.label.toLowerCase()}.',
        );
      }
    } on ConnectionFailure catch (f) {
      result = ContainerActionResult(success: false, message: f.message);
    }
    _activity.record(
      category: ActivityCategory.docker,
      action: '${action.label} container',
      outcome: result.success ? ActivityOutcome.success : ActivityOutcome.failure,
      server: server,
      target: container.name,
      message: result.message,
    );
    unawaited(refresh(server).then((_) {}, onError: (Object _) {}));
    return result;
  }

  Future<String> logs(ServerConfig server, DockerContainer container, {int tail = 500}) async {
    final id = _checkedId(server, container.id);
    final conn = _connections.of(server);
    final r = await conn.run(
      'docker logs --tail ${tail.clamp(1, 20000)} --timestamps ${shQuote(id)} 2>&1',
      privileged: conn.dockerNeedsSudo && conn.usesSudo,
      interactive: true,
      timeout: const Duration(seconds: 40),
      maxBytes: 8 * 1024 * 1024,
    );
    if (r.exitCode != 0 && r.stdout.trim().isEmpty) throw ConnectionFailure(FailureKind.unknown, r.errorText);
    return r.stdout;
  }

  /// Streams `docker logs -f`. Cancel the subscription to stop following.
  Stream<String> followLogs(ServerConfig server, DockerContainer container, {int tail = 200}) {
    final id = _checkedId(server, container.id);
    final conn = _connections.of(server);
    late StreamController<String> controller;
    SSHSession? session;
    controller = StreamController<String>(
      onListen: () async {
        try {
          final h = await conn.ensure(interactive: true);
          var cmd = 'docker logs -f --tail ${tail.clamp(1, 5000)} --timestamps ${shQuote(id)} 2>&1';
          String? sudoInput;
          if (conn.dockerNeedsSudo && conn.usesSudo) {
            switch (conn.server.sudoMode) {
              case SudoMode.passwordless:
                cmd = 'sudo -n -- sh -c ${shQuote(cmd)}';
              case SudoMode.password:
                // As in ServerConnection.run: the password goes to sudo's
                // stdin, never onto the command line.
                final pw = await _connections.credentials.sudoPassword(conn.server);
                if (pw != null) {
                  cmd = 'sudo -k -S -p "" -- sh -c ${shQuote(cmd)}';
                  sudoInput = '$pw\n';
                }
              case SudoMode.none:
                break;
            }
          }
          session = await h.stream(cmd);
          if (sudoInput != null) {
            session!.stdin.add(Uint8List.fromList(utf8.encode(sudoInput)));
          }
          unawaited(session!.stdin.close().catchError((Object _) {}));
          session!.stdout.cast<List<int>>().transform(const Utf8Decoder(allowMalformed: true)).listen(
                controller.add,
                onDone: controller.close,
                onError: (Object e) => controller.addError(e),
              );
        } catch (e) {
          controller.addError(e);
          await controller.close();
        }
      },
      onCancel: () {
        session?.close();
      },
    );
    return controller.stream;
  }

  Future<String> inspect(ServerConfig server, DockerContainer container, {bool revealEnv = false}) async {
    final id = _checkedId(server, container.id);
    final conn = _connections.of(server);
    final r = await conn.run(
      'docker inspect ${shQuote(id)}',
      privileged: conn.dockerNeedsSudo && conn.usesSudo,
      interactive: true,
      timeout: const Duration(seconds: 20),
    );
    if (!r.ok) throw ConnectionFailure(FailureKind.unknown, r.errorText);
    return revealEnv ? DockerParsers.pretty(r.stdout) : DockerParsers.maskInspect(r.stdout);
  }

  List<InventoryItem> removed(String serverId) => _inventory.removedItems(serverId, 'docker');

  void dispose() {
    _changes.close();
    for (final n in _state.values) {
      n.dispose();
    }
  }
}
