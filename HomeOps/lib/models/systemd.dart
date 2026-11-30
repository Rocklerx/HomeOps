import 'package:flutter/foundation.dart';

enum ServiceAction {
  start('Start', 'start', false),
  stop('Stop', 'stop', true),
  restart('Restart', 'restart', true),
  enable('Enable', 'enable', false),
  disable('Disable', 'disable', true);

  const ServiceAction(this.label, this.verb, this.disruptive);
  final String label;

  /// The systemctl verb. Only these constants are ever executed.
  final String verb;

  /// Whether the action can interrupt a running service (needs confirmation).
  final bool disruptive;
}

@immutable
class SystemdUnit {
  const SystemdUnit({
    required this.name,
    this.description = '',
    this.load = '',
    this.active = 'inactive',
    this.sub = 'dead',
    this.unitFileState,
  });

  /// e.g. `nginx.service`.
  final String name;
  final String description;

  /// LOAD column: loaded, not-found, masked, error.
  final String load;

  /// ACTIVE column: active, inactive, failed, activating, deactivating.
  final String active;

  /// SUB column: running, exited, dead, failed, ...
  final String sub;

  /// enabled, disabled, static, masked, indirect, generated, alias, ...
  final String? unitFileState;

  bool get isActive => active == 'active';
  bool get isFailed => active == 'failed' || sub == 'failed';
  bool get isEnabled => unitFileState == 'enabled' || unitFileState == 'enabled-runtime';
  bool get canToggleEnable =>
      unitFileState == 'enabled' || unitFileState == 'disabled';
  bool get isMasked => unitFileState == 'masked' || load == 'masked';
  bool get isNotFound => load == 'not-found';

  String get shortName => name.endsWith('.service') ? name.substring(0, name.length - 8) : name;

  SystemdUnit copyWith({String? active, String? sub, String? unitFileState, String? description}) =>
      SystemdUnit(
        name: name,
        description: description ?? this.description,
        load: load,
        active: active ?? this.active,
        sub: sub ?? this.sub,
        unitFileState: unitFileState ?? this.unitFileState,
      );

  Map<String, Object?> toJson() => {
        'name': name,
        'desc': description,
        'load': load,
        'active': active,
        'sub': sub,
        'file': unitFileState,
      };

  factory SystemdUnit.fromJson(Map<String, Object?> j) => SystemdUnit(
        name: j['name'] as String? ?? '',
        description: j['desc'] as String? ?? '',
        load: j['load'] as String? ?? '',
        active: j['active'] as String? ?? '',
        sub: j['sub'] as String? ?? '',
        unitFileState: j['file'] as String?,
      );
}

@immutable
class SystemdInventory {
  const SystemdInventory({
    required this.available,
    this.units = const [],
    this.message,
    required this.fetchedAt,
  });

  final bool available;
  final List<SystemdUnit> units;
  final String? message;
  final DateTime fetchedAt;

  int get active => units.where((u) => u.isActive).length;
  int get failed => units.where((u) => u.isFailed).length;
}
