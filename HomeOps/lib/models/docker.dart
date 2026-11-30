import 'package:flutter/foundation.dart';

enum ContainerState {
  running('Running'),
  restarting('Restarting'),
  paused('Paused'),
  created('Created'),
  exited('Exited'),
  removing('Removing'),
  dead('Dead'),
  unknown('Unknown');

  const ContainerState(this.label);
  final String label;

  static ContainerState parse(String? v) {
    final s = (v ?? '').toLowerCase().trim();
    return ContainerState.values.firstWhere((e) => e.name == s, orElse: () => ContainerState.unknown);
  }
}

enum ContainerAction {
  start('Start', 'start'),
  stop('Stop', 'stop'),
  restart('Restart', 'restart');

  const ContainerAction(this.label, this.verb);
  final String label;

  /// The docker sub-command. Only these constant verbs are ever executed.
  final String verb;
}

@immutable
class DockerContainer {
  const DockerContainer({
    required this.id,
    required this.name,
    required this.image,
    required this.state,
    required this.status,
    this.health,
    this.ports = '',
    this.createdAt,
    this.startedAt,
    this.restartCount,
    this.command = '',
    this.composeProject,
    this.cpuPercent,
    this.memUsage,
    this.memLimit,
    this.memPercent,
    this.networks = '',
    this.networkMode,
    this.labels = const {},
  });

  /// Full 64 character id.
  final String id;
  final String name;
  final String image;
  final ContainerState state;

  /// Human status from `docker ps`, e.g. `Up 3 hours (healthy)`.
  final String status;

  /// `healthy`, `unhealthy`, `starting` or null when no health check exists.
  final String? health;
  final String ports;
  final DateTime? createdAt;
  final DateTime? startedAt;
  final int? restartCount;
  final String command;
  final String? composeProject;
  final double? cpuPercent;
  final int? memUsage;
  final int? memLimit;
  final double? memPercent;

  /// Networks from `docker ps`, e.g. `media_default` or `host`.
  final String networks;

  /// `HostConfig.NetworkMode`: `bridge`, `host`, `container:<id>`, or a
  /// network name.
  final String? networkMode;

  /// The labels HomeOps uses (web addresses, Compose service and folder,
  /// dependencies); other labels are not kept.
  final Map<String, String> labels;

  String get shortId => id.length > 12 ? id.substring(0, 12) : id;
  bool get usesHostNetwork => networkMode == 'host' || networks == 'host';

  /// Id of the container whose network this one shares (Compose
  /// `network_mode: service:x`), or null.
  String? get sharedNetworkWith =>
      (networkMode != null && networkMode!.startsWith('container:')) ? networkMode!.substring('container:'.length) : null;
  bool get isRunning => state == ContainerState.running;
  bool get isUnhealthy => health == 'unhealthy';

  DockerContainer withStats({double? cpu, int? mem, int? limit, double? memPct}) => DockerContainer(
        id: id,
        name: name,
        image: image,
        state: state,
        status: status,
        health: health,
        ports: ports,
        createdAt: createdAt,
        startedAt: startedAt,
        restartCount: restartCount,
        command: command,
        composeProject: composeProject,
        cpuPercent: cpu,
        memUsage: mem,
        memLimit: limit,
        memPercent: memPct,
        networks: networks,
        networkMode: networkMode,
        labels: labels,
      );

  DockerContainer withInspect({
    int? restartCount,
    String? health,
    DateTime? startedAt,
    ContainerState? state,
    String? networkMode,
  }) =>
      DockerContainer(
        id: id,
        name: name,
        image: image,
        state: state ?? this.state,
        status: status,
        health: health ?? this.health,
        ports: ports,
        createdAt: createdAt,
        startedAt: startedAt ?? this.startedAt,
        restartCount: restartCount ?? this.restartCount,
        command: command,
        composeProject: composeProject,
        cpuPercent: cpuPercent,
        memUsage: memUsage,
        memLimit: memLimit,
        memPercent: memPercent,
        networks: networks,
        networkMode: networkMode ?? this.networkMode,
        labels: labels,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'image': image,
        'state': state.name,
        'status': status,
        'health': health,
        'ports': ports,
        'created': createdAt?.millisecondsSinceEpoch,
        'restarts': restartCount,
        'compose': composeProject,
        'networks': networks,
        'netmode': networkMode,
        'labels': labels,
      };

  factory DockerContainer.fromJson(Map<String, Object?> j) => DockerContainer(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        image: j['image'] as String? ?? '',
        state: ContainerState.parse(j['state'] as String?),
        status: j['status'] as String? ?? '',
        health: j['health'] as String?,
        ports: j['ports'] as String? ?? '',
        createdAt: j['created'] is int ? DateTime.fromMillisecondsSinceEpoch(j['created']! as int) : null,
        restartCount: j['restarts'] as int?,
        composeProject: j['compose'] as String?,
        networks: j['networks'] as String? ?? '',
        networkMode: j['netmode'] as String?,
        labels: j['labels'] is Map
            ? (j['labels']! as Map).map((k, v) => MapEntry(k.toString(), v.toString()))
            : const {},
      );
}

/// Availability of Docker on a host for the connected user.
enum DockerAvailability { available, notInstalled, permissionDenied, daemonDown, unknown }

@immutable
class DockerInventory {
  const DockerInventory({
    required this.availability,
    this.containers = const [],
    this.version,
    this.message,
    required this.fetchedAt,
    this.usedSudo = false,
  });

  final DockerAvailability availability;
  final List<DockerContainer> containers;
  final String? version;
  final String? message;
  final DateTime fetchedAt;
  final bool usedSudo;

  int get running => containers.where((c) => c.isRunning).length;
  int get unhealthy => containers.where((c) => c.isUnhealthy).length;
  int get stopped => containers.where((c) => !c.isRunning).length;
}
