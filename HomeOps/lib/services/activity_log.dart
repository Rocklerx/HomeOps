import '../core/app_log.dart';
import '../core/redactor.dart';
import '../data/repositories.dart';
import '../models/activity.dart';
import '../models/server.dart';

/// Records user-visible actions (connections, host key decisions, service and
/// container control, file operations) in the local activity log.
class ActivityLog {
  ActivityLog(this._repo);

  final ActivityRepository _repo;

  void record({
    required ActivityCategory category,
    required String action,
    required ActivityOutcome outcome,
    ServerConfig? server,
    String? target,
    String? message,
  }) {
    final safeMessage = message == null ? null : Redactor.redact(message);
    try {
      _repo.add(
        ActivityEntry(
          time: DateTime.now(),
          serverId: server?.id,
          serverName: server?.name,
          category: category,
          action: action,
          target: target,
          outcome: outcome,
          message: safeMessage,
        ),
      );
    } catch (e) {
      log.e('activity', 'Failed to record activity', e);
    }
    log.i('activity', '[${category.name}] $action ${target ?? ''} -> ${outcome.name} ${safeMessage ?? ''}');
  }

  List<ActivityEntry> list({String? serverId, ActivityCategory? category, int limit = 200, String? search}) =>
      _repo.list(serverId: serverId, category: category, limit: limit, search: search);

  int purge(Duration retention) => _repo.purge(olderThan: DateTime.now().subtract(retention));

  void clear() => _repo.clear();
}
