import 'dart:convert';

import 'package:flutter/foundation.dart';

/// What a Home Assistant entity is to HomeOps.
enum DeviceKind {
  socket('Socket'),
  light('Light'),
  echo('Echo'),
  appletv('Apple TV'),
  media('Media player'),
  other('Other');

  const DeviceKind(this.label);
  final String label;

  static DeviceKind parse(String? s) => values.where((k) => k.name == s).firstOrNull ?? other;

  /// Can be switched on and off (and so by scenes and groups).
  bool get switchable => this == socket || this == light || this == other;
}

/// A Home Assistant entity the user shows in HomeOps (table home_devices,
/// synced). Its state lives in Home Assistant.
@immutable
class HomeDevice {
  const HomeDevice({
    required this.entityId,
    this.name = '',
    this.kind = DeviceKind.other,
    this.hidden = false,
    this.essential = false,
    this.confirmOff = false,
    this.extra = const {},
    this.sortOrder = 0,
  });

  factory HomeDevice.fromRow(Map<String, Object?> r) {
    Map<String, Object?> extra = const {};
    try {
      final e = jsonDecode((r['extra'] as String?) ?? '{}');
      if (e is Map) extra = e.cast<String, Object?>();
    } catch (_) {}
    return HomeDevice(
      entityId: r['entity_id']! as String,
      name: (r['name'] as String?) ?? '',
      kind: DeviceKind.parse(r['kind'] as String?),
      hidden: (r['hidden'] as int?) == 1,
      essential: (r['essential'] as int?) == 1,
      confirmOff: (r['confirm_off'] as int?) == 1,
      extra: extra,
      sortOrder: (r['sort_order'] as int?) ?? 0,
    );
  }

  final String entityId;

  /// Name chosen in HomeOps ('' = Home Assistant's name).
  final String name;
  final DeviceKind kind;
  final bool hidden;

  /// Never switched off by scenes, groups or "All off".
  final bool essential;

  /// Asks before it is switched off (by hand; essential devices always ask).
  final bool confirmOff;
  final Map<String, Object?> extra;
  final int sortOrder;

  /// Network check of an Echo (a Ping binary_sensor).
  String? get ping => extra['ping'] is String && (extra['ping']! as String).isNotEmpty ? extra['ping']! as String : null;

  String get domain => entityId.contains('.') ? entityId.substring(0, entityId.indexOf('.')) : entityId;

  HomeDevice copyWith({String? name, DeviceKind? kind, bool? hidden, bool? essential, bool? confirmOff, Map<String, Object?>? extra, int? sortOrder}) => HomeDevice(
        entityId: entityId,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        hidden: hidden ?? this.hidden,
        essential: essential ?? this.essential,
        confirmOff: confirmOff ?? this.confirmOff,
        extra: extra ?? this.extra,
        sortOrder: sortOrder ?? this.sortOrder,
      );

  /// Kind a new entity most likely is.
  static DeviceKind guessKind(String entityId, Map<String, Object?> attributes) {
    final domain = entityId.split('.').first;
    final name = '${attributes['friendly_name'] ?? entityId}'.toLowerCase();
    switch (domain) {
      case 'switch':
        return DeviceKind.socket;
      case 'light':
        return DeviceKind.light;
      case 'media_player':
        if (attributes.containsKey('app_id') || name.contains('apple tv') || name.contains('appletv') || entityId.contains('apple_tv')) return DeviceKind.appletv;
        if (name.contains('echo') || name.contains('alexa')) return DeviceKind.echo;
        return DeviceKind.media;
      default:
        return DeviceKind.other;
    }
  }
}

/// Several devices switched together (table home_groups, synced).
@immutable
class HomeGroup {
  const HomeGroup({required this.id, required this.name, this.entities = const [], this.sortOrder = 0});

  factory HomeGroup.fromRow(Map<String, Object?> r) {
    var list = const <String>[];
    try {
      final e = jsonDecode((r['entities'] as String?) ?? '[]');
      if (e is List) list = [for (final x in e) if (x is String) x];
    } catch (_) {}
    return HomeGroup(id: r['id']! as String, name: r['name']! as String, entities: list, sortOrder: (r['sort_order'] as int?) ?? 0);
  }

  final String id;
  final String name;
  final List<String> entities;
  final int sortOrder;
}

/// What a scene step does.
enum StepAction {
  /// Switch devices on or off ([SceneStep.on]).
  power,

  /// Light on with brightness / colour.
  light,

  /// Open an app on the Apple TV.
  app,

  /// Play / pause / stop media.
  media,

  /// HomeOps colour mode: red night mode or full colour.
  mode,

  /// Show a HomeOps page (morning view, night clock, Apple TV, status).
  page,

  /// Short pause.
  wait;

  static StepAction? parse(Object? s) => values.where((a) => a.name == s).firstOrNull;
}

/// One step of a scene. [target] is an entity id, `kind:<kind>` (every
/// device of that kind), `all` (every switchable device) or '' (not chosen
/// yet, e.g. "TV socket").
@immutable
class SceneStep {
  const SceneStep({required this.action, this.target = '', this.on, this.level, this.color, this.app, this.cmd, this.night, this.page, this.seconds, this.label});

  static SceneStep? fromJson(Object? j) {
    if (j is! Map) return null;
    final a = StepAction.parse(j['do']);
    if (a == null) return null;
    int? i(Object? v) => v is int ? v : (v is num ? v.round() : null);
    String? s(Object? v) => v is String && v.isNotEmpty ? v : null;
    return SceneStep(
      action: a,
      target: j['target'] is String ? j['target']! as String : '',
      on: j['on'] is bool ? j['on']! as bool : null,
      level: i(j['level']),
      color: s(j['color']),
      app: s(j['app']),
      cmd: s(j['cmd']),
      night: j['night'] is bool ? j['night']! as bool : null,
      page: s(j['page']),
      seconds: i(j['seconds']),
      label: s(j['label']),
    );
  }

  final StepAction action;
  final String target;
  final bool? on;

  /// Brightness in percent.
  final int? level;

  /// warm / cool / red.
  final String? color;
  final String? app;

  /// pause / play / stop.
  final String? cmd;
  final bool? night;

  /// morning / night_clock / appletv / status.
  final String? page;
  final int? seconds;

  /// Name of a target the user still has to choose ("TV socket").
  final String? label;

  bool get needsTarget => action == StepAction.power || action == StepAction.light || action == StepAction.app || action == StepAction.media;

  Map<String, Object?> toJson() => {
        'do': action.name,
        if (needsTarget) 'target': target,
        if (on != null) 'on': on,
        if (level != null) 'level': level,
        if (color != null) 'color': color,
        if (app != null) 'app': app,
        if (cmd != null) 'cmd': cmd,
        if (night != null) 'night': night,
        if (page != null) 'page': page,
        if (seconds != null) 'seconds': seconds,
        if (label != null) 'label': label,
      };

  SceneStep copyWith({String? target, bool? on, int? level, String? color, String? app}) =>
      SceneStep(action: action, target: target ?? this.target, on: on ?? this.on, level: level ?? this.level, color: color ?? this.color, app: app ?? this.app, cmd: cmd, night: night, page: page, seconds: seconds, label: label);
}

/// A scene (table scenes, synced).
@immutable
class Scene {
  const Scene({required this.id, required this.name, this.icon = '', this.steps = const [], this.confirm = false, this.enabled = true, this.schedule, this.sortOrder = 0});

  factory Scene.fromRow(Map<String, Object?> r) {
    var steps = const <SceneStep>[];
    try {
      final e = jsonDecode((r['steps'] as String?) ?? '[]');
      if (e is List) steps = [for (final x in e) ?SceneStep.fromJson(x)];
    } catch (_) {}
    return Scene(
      id: r['id']! as String,
      name: r['name']! as String,
      icon: (r['icon'] as String?) ?? '',
      steps: steps,
      confirm: (r['confirm'] as int?) == 1,
      enabled: (r['enabled'] as int?) != 0,
      schedule: r['schedule'] as String?,
      sortOrder: (r['sort_order'] as int?) ?? 0,
    );
  }

  final String id;
  final String name;

  /// morning / movie / night / away / scene.
  final String icon;
  final List<SceneStep> steps;

  /// Lists what it will do and asks before running.
  final bool confirm;
  final bool enabled;

  /// "HH:mm" to offer it at that time (as a message), or null.
  final String? schedule;
  final int sortOrder;

  String get stepsJson => jsonEncode([for (final s in steps) s.toJson()]);

  Scene copyWith({String? name, String? icon, List<SceneStep>? steps, bool? confirm, bool? enabled, String? schedule, bool clearSchedule = false}) => Scene(
        id: id,
        name: name ?? this.name,
        icon: icon ?? this.icon,
        steps: steps ?? this.steps,
        confirm: confirm ?? this.confirm,
        enabled: enabled ?? this.enabled,
        schedule: clearSchedule ? null : (schedule ?? this.schedule),
        sortOrder: sortOrder,
      );

  /// The four scenes of the approved plan (all can be changed).
  static List<Scene> defaults() => const [
        Scene(id: 'good-morning', name: 'Good morning', icon: 'morning', sortOrder: 0, steps: [
          SceneStep(action: StepAction.light, target: 'kind:light', on: true, level: 80, color: 'warm'),
          SceneStep(action: StepAction.mode, night: false),
          SceneStep(action: StepAction.page, page: 'morning'),
        ]),
        Scene(id: 'movie-time', name: 'Movie time', icon: 'movie', sortOrder: 1, steps: [
          SceneStep(action: StepAction.light, target: 'kind:light', on: true, level: 20, color: 'warm'),
          SceneStep(action: StepAction.power, target: '', on: true, label: 'TV socket'),
          SceneStep(action: StepAction.app, target: 'kind:appletv', app: 'Neptune'),
          SceneStep(action: StepAction.page, page: 'appletv'),
        ]),
        Scene(id: 'good-night', name: 'Good night', icon: 'night', confirm: true, sortOrder: 2, steps: [
          SceneStep(action: StepAction.power, target: 'kind:light', on: false),
          SceneStep(action: StepAction.power, target: 'kind:socket', on: false),
          SceneStep(action: StepAction.mode, night: true),
          SceneStep(action: StepAction.page, page: 'night_clock'),
        ]),
        Scene(id: 'away', name: 'Away', icon: 'away', confirm: true, sortOrder: 3, steps: [
          SceneStep(action: StepAction.power, target: 'all', on: false),
          SceneStep(action: StepAction.page, page: 'status'),
        ]),
      ];
}
