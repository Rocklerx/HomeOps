import 'package:flutter/foundation.dart';

enum ActivityOutcome { success, failure, warning, info }

enum ActivityCategory {
  connection('Connection'),
  security('Security'),
  docker('Docker'),
  service('Service'),
  file('Files'),
  terminal('Terminal'),
  discovery('Discovery'),
  server('Server'),
  app('App');

  const ActivityCategory(this.label);
  final String label;

  static ActivityCategory parse(String? v) =>
      ActivityCategory.values.firstWhere((e) => e.name == v, orElse: () => ActivityCategory.app);
}

@immutable
class ActivityEntry {
  const ActivityEntry({
    this.id,
    required this.time,
    this.serverId,
    this.serverName,
    required this.category,
    required this.action,
    this.target,
    required this.outcome,
    this.message,
  });

  final int? id;
  final DateTime time;
  final String? serverId;
  final String? serverName;
  final ActivityCategory category;
  final String action;
  final String? target;
  final ActivityOutcome outcome;
  final String? message;

  Map<String, Object?> toRow() => {
        'ts': time.millisecondsSinceEpoch,
        'server_id': serverId,
        'server_name': serverName,
        'category': category.name,
        'action': action,
        'target': target,
        'outcome': outcome.name,
        'message': message,
      };

  factory ActivityEntry.fromRow(Map<String, Object?> r) => ActivityEntry(
        id: r['id'] as int?,
        time: DateTime.fromMillisecondsSinceEpoch(r['ts']! as int),
        serverId: r['server_id'] as String?,
        serverName: r['server_name'] as String?,
        category: ActivityCategory.parse(r['category'] as String?),
        action: r['action']! as String,
        target: r['target'] as String?,
        outcome: ActivityOutcome.values.firstWhere(
          (e) => e.name == r['outcome'],
          orElse: () => ActivityOutcome.info,
        ),
        message: r['message'] as String?,
      );
}
