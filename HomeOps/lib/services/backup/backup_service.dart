import 'dart:async';

import 'package:intl/intl.dart';

import '../../core/app_log.dart';
import '../../data/backup_repository.dart';
import '../../data/repositories.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../ssh/connection_manager.dart';
import '../companion/companion_engine.dart';
import 'backup_checks.dart';
import '../../core/formatters.dart';

/// Watches the backups the user picked: finds candidates on a server and
/// checks them every 30 minutes while the server is connected, read only
/// (see [BackupScripts]).
class BackupService {
  BackupService({required ConnectionManager connections, required ServerRepository servers, required this.repo, DateTime Function()? clock})
      : _connections = connections,
        _servers = servers,
        _clock = clock ?? DateTime.now;

  final ConnectionManager _connections;
  final ServerRepository _servers;
  final BackupRepository repo;
  final DateTime Function() _clock;

  final StreamController<String> _changes = StreamController.broadcast();

  /// Emits a server id after its backups were checked.
  Stream<String> get changes => _changes.stream;

  Timer? _timer;
  final Map<String, Future<List<BackupCheck>>> _inFlight = {};
  static DateFormat get _fmt => DateFormat(Fmt.use24h ? 'EEE d MMM HH:mm' : 'EEE d MMM h:mm a');

  void start() {
    _timer ??= Timer.periodic(const Duration(minutes: 30), (_) => unawaited(checkAll()));
    Timer(const Duration(seconds: 25), () => unawaited(checkAll()));
  }

  /// Checks every server that has watched jobs and is connected now.
  Future<void> checkAll() async {
    final ids = repo.jobs().map((j) => j.serverId).toSet();
    for (final id in ids) {
      final s = _servers.get(id);
      final c = _connections.existing(id);
      if (s == null || c == null || !c.isConnected) continue;
      try {
        await check(s);
      } catch (e) {
        log.d('backup', '${s.name}: $e');
      }
    }
  }

  /// Looks for backup services, timers and status files on [server].
  Future<List<BackupCandidate>> discover(ServerConfig server) async {
    final r = await _connections.of(server).run(BackupScripts.discover, interactive: true, timeout: const Duration(seconds: 60));
    final watched = repo.jobs(serverId: server.id);
    return [for (final c in BackupParsers.parseDiscovery(r.stdout)) if (!watched.any(c.sameAs)) c];
  }

  /// Checks the watched jobs of [server] and saves the results.
  Future<List<BackupCheck>> check(ServerConfig server, {bool interactive = false}) {
    return _inFlight[server.id] ??= _check(server, interactive: interactive).whenComplete(() => _inFlight.remove(server.id));
  }

  Future<List<BackupCheck>> _check(ServerConfig server, {required bool interactive}) async {
    final jobs = repo.jobs(serverId: server.id).where((j) => j.enabled).toList();
    final out = <BackupCheck>[];
    if (jobs.isEmpty) return out;
    final conn = _connections.of(server);
    for (final j in jobs) {
      try {
        final r = await conn.run(BackupScripts.check(j), interactive: interactive, timeout: const Duration(seconds: 30));
        final c = BackupJudge.judge(j, BackupParsers.parseCheck(r.stdout), clientNow: _clock(), fmt: (t) => _fmt.format(t.toLocal()));
        repo.saveCheck(c);
        out.add(c);
      } on ConnectionFailure {
        rethrow;
      } catch (e) {
        log.w('backup', '${server.name} ${j.name}: $e');
      }
    }
    if (!_changes.isClosed) _changes.add(server.id);
    return out;
  }

  /// For the companion's backup rule.
  List<BackupStatus> statuses() => repo.statuses();

  void dispose() {
    _timer?.cancel();
    unawaited(_changes.close());
  }
}
