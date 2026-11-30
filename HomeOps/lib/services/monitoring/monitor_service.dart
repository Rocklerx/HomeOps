import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/app_log.dart';
import '../../data/app_settings.dart';
import '../../data/repositories.dart';
import '../../models/connection.dart';
import '../../models/metrics.dart';
import '../../models/server.dart';
import '../../ssh/connection_manager.dart';
import 'collector.dart';

/// Monitoring state of one server as shown in the UI.
@immutable
class MonitorState {
  const MonitorState({
    this.metrics,
    this.staticInfo,
    this.lastUpdated,
    this.fromCache = false,
    this.error,
    this.polling = false,
    this.networkMounts = const [],
    this.networkDisks = const [],
  });

  final ServerMetrics? metrics;
  final ServerStaticInfo? staticInfo;

  /// When [metrics] were collected (from the server or the cache).
  final DateTime? lastUpdated;

  /// True when [metrics] come from the local snapshot cache (server offline
  /// or not polled yet in this session).
  final bool fromCache;
  final String? error;
  final bool polling;
  final List<({String source, String mount, String type})> networkMounts;
  final List<DiskUsage> networkDisks;

  bool get hasData => metrics != null;

  /// Data is considered stale when it is older than three poll intervals.
  bool isStale(Duration interval) {
    final t = lastUpdated;
    if (t == null) return true;
    return fromCache || DateTime.now().difference(t) > interval * 3 + const Duration(seconds: 5);
  }

  MonitorState copyWith({
    ServerMetrics? metrics,
    ServerStaticInfo? staticInfo,
    DateTime? lastUpdated,
    bool? fromCache,
    String? error,
    bool clearError = false,
    bool? polling,
    List<({String source, String mount, String type})>? networkMounts,
    List<DiskUsage>? networkDisks,
  }) =>
      MonitorState(
        metrics: metrics ?? this.metrics,
        staticInfo: staticInfo ?? this.staticInfo,
        lastUpdated: lastUpdated ?? this.lastUpdated,
        fromCache: fromCache ?? this.fromCache,
        error: clearError ? null : (error ?? this.error),
        polling: polling ?? this.polling,
        networkMounts: networkMounts ?? this.networkMounts,
        networkDisks: networkDisks ?? this.networkDisks,
      );
}

class _ServerPoller {
  _ServerPoller(this.serverId);

  final String serverId;
  final ValueNotifier<MonitorState> state = ValueNotifier(const MonitorState());
  RawSample? previous;
  DateTime? lastPoll;
  DateTime? lastHistoryWrite;
  DateTime? lastSnapshotWrite;
  DateTime? lastNetworkDf;
  DateTime? staticInfoConnectedAt;
  bool inFlight = false;
  int liveRefs = 0;

  /// Recent live samples (in memory only) for live charts.
  final List<ServerMetrics> recent = [];
  static const int recentMax = 240;

  void addRecent(ServerMetrics m) {
    if (m.cpuPercent == null) return;
    recent.add(m);
    if (recent.length > recentMax) recent.removeRange(0, recent.length - recentMax);
  }
}

/// Polls every monitored server over its shared SSH connection.
///
/// Load on the servers is minimal: one `sh` process per poll reading
/// `/proc` and `/sys`, plus static facts once per connection.
class MonitorService {
  MonitorService({
    required ConnectionManager connections,
    required ServerRepository servers,
    required MetricsRepository metrics,
    required SnapshotRepository snapshots,
    required AppSettings Function() settings,
    this.onSample,
  })  : _connections = connections,
        _servers = servers,
        _metrics = metrics,
        _snapshots = snapshots,
        _settings = settings;

  /// Called after every successful measurement (disk meters, companion).
  final void Function(ServerConfig server, ServerMetrics metrics)? onSample;

  final ConnectionManager _connections;
  final ServerRepository _servers;
  final MetricsRepository _metrics;
  final SnapshotRepository _snapshots;
  final AppSettings Function() _settings;

  final Map<String, _ServerPoller> _pollers = {};
  Timer? _ticker;
  DateTime? _lastPurge;
  bool _paused = false;

  final StreamController<String> _updates = StreamController<String>.broadcast();

  /// Emits a server id after its monitoring state changed.
  Stream<String> get updates => _updates.stream;

  bool get isRunning => _ticker != null;

  void start() {
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    log.i('monitor', 'Monitoring started');
  }

  void stop() {
    _ticker?.cancel();
    _ticker = null;
  }

  /// Suspends polling (mobile background) without losing state.
  void pause() => _paused = true;
  void resume() {
    _paused = false;
    for (final p in _pollers.values) {
      p.lastPoll = null;
    }
  }

  ValueListenable<MonitorState> stateOf(String serverId) => _poller(serverId).state;

  MonitorState current(String serverId) => _poller(serverId).state.value;

  /// Live samples collected during this session (oldest first).
  List<ServerMetrics> recent(String serverId) => List.unmodifiable(_poller(serverId).recent);

  /// Requests fast polling while a detail view for [serverId] is visible.
  /// Returns a callback that releases the request.
  VoidCallback acquireLive(String serverId) {
    final p = _poller(serverId);
    p.liveRefs++;
    p.lastPoll = null; // poll right away
    var released = false;
    return () {
      if (released) return;
      released = true;
      p.liveRefs = (p.liveRefs - 1).clamp(0, 1 << 30);
    };
  }

  Future<void> refreshNow(String serverId) async {
    final server = _servers.get(serverId);
    if (server == null) return;
    await _poll(server, _poller(serverId), interactive: true);
  }

  void forget(String serverId) {
    final p = _pollers.remove(serverId);
    p?.state.dispose();
  }

  _ServerPoller _poller(String serverId) {
    return _pollers.putIfAbsent(serverId, () {
      final p = _ServerPoller(serverId);
      _loadCache(p);
      return p;
    });
  }

  void _loadCache(_ServerPoller p) {
    try {
      final m = _snapshots.get(p.serverId, 'metrics');
      final st = _snapshots.get(p.serverId, 'static');
      ServerMetrics? metrics;
      ServerStaticInfo? info;
      if (m?.json is Map) metrics = ServerMetrics.fromJson((m!.json! as Map).cast<String, Object?>());
      if (st?.json is Map) info = ServerStaticInfo.fromJson((st!.json! as Map).cast<String, Object?>());
      if (metrics != null || info != null) {
        p.state.value = MonitorState(
          metrics: metrics,
          staticInfo: info,
          lastUpdated: metrics?.timestamp ?? m?.time,
          fromCache: true,
        );
      }
    } catch (e) {
      log.w('monitor', 'Could not load cached snapshot', e);
    }
  }

  void _tick() {
    if (_paused) return;
    final settings = _settings();
    final now = DateTime.now();
    for (final server in _servers.all()) {
      if (!server.monitoringEnabled) continue;
      final p = _poller(server.id);
      if (p.inFlight) continue;
      final interval = Duration(seconds: p.liveRefs > 0 ? settings.liveIntervalSec : settings.refreshIntervalSec);
      final last = p.lastPoll;
      if (last != null && now.difference(last) < interval) continue;
      unawaited(_poll(server, p));
    }
    if (_lastPurge == null || now.difference(_lastPurge!) > const Duration(hours: 1)) {
      _lastPurge = now;
      try {
        final n = _metrics.purgeOlderThan(now.subtract(Duration(days: settings.historyRetentionDays)));
        if (n > 0) log.i('monitor', 'Purged $n old samples');
      } catch (e) {
        log.w('monitor', 'History purge failed', e);
      }
    }
  }

  Future<void> _poll(ServerConfig server, _ServerPoller p, {bool interactive = false}) async {
    if (p.inFlight) return;
    p.inFlight = true;
    p.lastPoll = DateTime.now();
    final settings = _settings();
    final timeout = Duration(seconds: settings.commandTimeoutSec);
    _set(p, p.state.value.copyWith(polling: true));
    try {
      final conn = _connections.of(server);
      final handle = await conn.ensure(interactive: interactive);

      // Static facts once per connection (and at most every 30 minutes).
      var info = p.state.value.staticInfo;
      final needStatic = info == null ||
          p.staticInfoConnectedAt != handle.connectedAt ||
          DateTime.now().difference(info.collectedAt) > const Duration(minutes: 30);
      if (needStatic) {
        final r = await conn.run(Collector.staticInfoScript, timeout: timeout);
        if (r.stdout.contains('@@hostname')) {
          info = parseStaticInfo(r.stdout);
          p.staticInfoConnectedAt = handle.connectedAt;
          _snapshots.put(server.id, 'static', info.toJson());
        }
      }

      final r = await conn.run(Collector.metricsScript, timeout: timeout);
      if (!r.stdout.contains('@@homeops')) {
        throw ConnectionFailure(
          FailureKind.unknown,
          r.timedOut ? 'Collecting metrics timed out.' : 'The server returned unexpected monitoring output.',
          detail: r.stderr.trim().isEmpty ? null : r.stderr.trim(),
        );
      }
      final raw = RawSample.parse(r.stdout);
      final metrics = MetricsCalculator.compute(p.previous, raw);
      p.previous = raw;
      p.addRecent(metrics);

      var networkDisks = p.state.value.networkDisks;
      if (raw.netMounts.isEmpty) {
        networkDisks = const [];
      } else if (p.lastNetworkDf == null || DateTime.now().difference(p.lastNetworkDf!) > const Duration(seconds: 60)) {
        p.lastNetworkDf = DateTime.now();
        try {
          final nr = await conn.run(Collector.networkDfScript, timeout: const Duration(seconds: 12));
          networkDisks = RawSample.parseDf(nr.stdout.split('\n'));
        } catch (e) {
          log.w('monitor', 'Network mount usage unavailable on ${server.name}', e);
        }
      }

      _set(
        p,
        MonitorState(
          metrics: metrics,
          staticInfo: info,
          lastUpdated: metrics.timestamp,
          fromCache: false,
          polling: false,
          networkMounts: raw.netMounts,
          networkDisks: networkDisks,
        ),
      );

      final now = DateTime.now();
      if (p.lastSnapshotWrite == null || now.difference(p.lastSnapshotWrite!) > const Duration(seconds: 30)) {
        p.lastSnapshotWrite = now;
        _snapshots.put(server.id, 'metrics', metrics.toJson());
      }
      if (metrics.cpuPercent != null &&
          (p.lastHistoryWrite == null ||
              now.difference(p.lastHistoryWrite!) >= Duration(seconds: settings.historyIntervalSec))) {
        p.lastHistoryWrite = now;
        _metrics.insert(MetricSample.fromMetrics(server.id, metrics));
      }
      try {
        onSample?.call(server, metrics);
      } catch (e) {
        log.w('monitor', 'Sample handler failed for ${server.name}', e);
      }
    } on ConnectionFailure catch (f) {
      p.previous = null;
      final s = p.state.value;
      _set(p, s.copyWith(error: f.message, polling: false, fromCache: s.metrics != null ? true : null));
    } catch (e) {
      p.previous = null;
      log.w('monitor', 'Poll of ${server.name} failed', e);
      _set(p, p.state.value.copyWith(error: 'Monitoring failed: $e', polling: false));
    } finally {
      p.inFlight = false;
    }
  }

  void _set(_ServerPoller p, MonitorState s) {
    p.state.value = s;
    if (!_updates.isClosed) _updates.add(p.serverId);
  }

  void dispose() {
    stop();
    _updates.close();
    for (final p in _pollers.values) {
      p.state.dispose();
    }
    _pollers.clear();
  }
}
