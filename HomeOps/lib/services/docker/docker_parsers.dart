import 'dart:convert';

import '../../models/docker.dart';

/// Pure parsing helpers for Docker CLI output (unit tested).
abstract final class DockerParsers {
  /// Parses `docker ps -a --no-trunc --format '{{json .}}'`.
  static List<DockerContainer> parsePs(String output) {
    final out = <DockerContainer>[];
    for (final line in const LineSplitter().convert(output)) {
      final t = line.trim();
      if (!t.startsWith('{')) continue;
      try {
        final j = (jsonDecode(t) as Map).cast<String, Object?>();
        final id = (j['ID'] as String? ?? '').trim();
        if (id.isEmpty) continue;
        final status = j['Status'] as String? ?? '';
        final labels = j['Labels'] as String? ?? '';
        final kept = parseLabels(labels)..removeWhere((k, _) => !keepLabel(k));
        out.add(DockerContainer(
          id: id,
          name: (j['Names'] as String? ?? '').split(',').first.replaceFirst('/', ''),
          image: j['Image'] as String? ?? '',
          state: ContainerState.parse(j['State'] as String?),
          status: status,
          health: healthFromStatus(status),
          ports: j['Ports'] as String? ?? '',
          createdAt: parseDockerTime(j['CreatedAt'] as String?),
          command: (j['Command'] as String? ?? '').replaceAll('"', ''),
          composeProject: label(labels, 'com.docker.compose.project'),
          networks: (j['Networks'] as String? ?? '').trim(),
          labels: kept,
        ));
      } catch (_) {
        // Ignore malformed lines; a partial listing is better than none.
      }
    }
    out.sort((a, b) {
      if (a.isRunning != b.isRunning) return a.isRunning ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  static String? healthFromStatus(String status) {
    final s = status.toLowerCase();
    if (s.contains('(healthy)')) return 'healthy';
    if (s.contains('(unhealthy)')) return 'unhealthy';
    if (s.contains('health: starting')) return 'starting';
    return null;
  }

  static String? label(String labels, String key) => parseLabels(labels)[key];

  static final _labelKey = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.\-/]*$');

  /// Parses the `Labels` field of `docker ps` (`k=v,k2=v2`). Values may
  /// contain commas (Compose writes `depends_on=a:...,b:...`): a part that
  /// does not start with a label key continues the previous value.
  static Map<String, String> parseLabels(String labels) {
    final out = <String, String>{};
    String? last;
    for (final part in labels.split(',')) {
      final i = part.indexOf('=');
      if (i > 0 && _labelKey.hasMatch(part.substring(0, i))) {
        last = part.substring(0, i);
        out[last] = part.substring(i + 1);
      } else if (last != null) {
        out[last] = '${out[last]},$part';
      }
    }
    return out;
  }

  static final _traefikRule = RegExp(r'^traefik\.http\.routers\.[^.]+\.rule$');
  static final _caddy = RegExp(r'^caddy(_\d+)?$');

  /// Labels HomeOps keeps: web addresses (Homepage, Traefik, Caddy) and
  /// Compose service, folder and dependencies. Everything else is dropped
  /// (labels can carry things like password hashes).
  static bool keepLabel(String key) =>
      key.startsWith('homepage.') ||
      _traefikRule.hasMatch(key) ||
      _caddy.hasMatch(key) ||
      key == 'com.docker.compose.service' ||
      key == 'com.docker.compose.project.working_dir' ||
      key == 'com.docker.compose.project.config_files' ||
      key == 'com.docker.compose.depends_on';

  /// `2024-03-01 10:22:33 +0100 CET` -> DateTime.
  static DateTime? parseDockerTime(String? v) {
    if (v == null || v.isEmpty) return null;
    final m = RegExp(r'^(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2}:\d{2})(?:\.\d+)? ([+-]\d{2})(\d{2})').firstMatch(v);
    if (m == null) return DateTime.tryParse(v);
    return DateTime.tryParse('${m[1]}T${m[2]}${m[3]}:${m[4]}');
  }

  /// Parses `docker inspect --format
  /// '{{.Id}}|{{.RestartCount}}|{{health}}|{{.State.StartedAt}}|{{.State.Status}}|{{.HostConfig.NetworkMode}}'`
  /// (the last field is optional).
  static Map<String, ({int? restarts, String? health, DateTime? startedAt, ContainerState state, String? networkMode})>
      parseInspectLines(String output) {
    final out = <String, ({int? restarts, String? health, DateTime? startedAt, ContainerState state, String? networkMode})>{};
    for (final line in const LineSplitter().convert(output)) {
      final p = line.trim().split('|');
      if (p.length < 5 || p[0].length < 12) continue;
      final started = DateTime.tryParse(p[3]);
      out[p[0]] = (
        restarts: int.tryParse(p[1]),
        health: p[2].isEmpty ? null : p[2],
        startedAt: (started == null || started.year < 1971) ? null : started,
        state: ContainerState.parse(p[4]),
        networkMode: p.length > 5 && p[5].trim().isNotEmpty ? p[5].trim() : null,
      );
    }
    return out;
  }

  /// Parses `docker stats --no-stream --no-trunc --format '{{json .}}'`.
  static Map<String, ({double? cpu, int? mem, int? limit, double? memPct})> parseStats(String output) {
    final out = <String, ({double? cpu, int? mem, int? limit, double? memPct})>{};
    for (final line in const LineSplitter().convert(output)) {
      final t = line.trim();
      if (!t.startsWith('{')) continue;
      try {
        final j = (jsonDecode(t) as Map).cast<String, Object?>();
        final id = (j['ID'] as String? ?? j['Container'] as String? ?? '').trim();
        if (id.isEmpty) continue;
        final usage = (j['MemUsage'] as String? ?? '').split('/');
        out[id] = (
          cpu: percent(j['CPUPerc'] as String?),
          mem: usage.isNotEmpty ? parseSize(usage[0]) : null,
          limit: usage.length > 1 ? parseSize(usage[1]) : null,
          memPct: percent(j['MemPerc'] as String?),
        );
      } catch (_) {}
    }
    return out;
  }

  static double? percent(String? v) {
    if (v == null) return null;
    return double.tryParse(v.replaceAll('%', '').trim());
  }

  /// Docker human sizes: `94.5MiB`, `1.2GB`, `512B`, `3kB`.
  static int? parseSize(String? v) {
    if (v == null) return null;
    final m = RegExp(r'^\s*([0-9.]+)\s*([KMGTP]?i?B)\s*$', caseSensitive: false).firstMatch(v);
    if (m == null) return null;
    final n = double.tryParse(m[1]!);
    if (n == null) return null;
    final unit = m[2]!.toLowerCase();
    const bin = {'b': 1, 'kib': 1024, 'mib': 1048576, 'gib': 1073741824, 'tib': 1099511627776};
    const dec = {'kb': 1000, 'mb': 1000000, 'gb': 1000000000, 'tb': 1000000000000};
    final mult = bin[unit] ?? dec[unit];
    if (mult == null) return null;
    return (n * mult).round();
  }

  /// Masks environment variable values in `docker inspect` JSON so secrets
  /// such as database passwords are not displayed unless the user asks.
  static String maskInspect(String json) {
    try {
      final data = jsonDecode(json);
      Object? walk(Object? node) {
        if (node is Map) {
          return node.map((k, v) {
            if (k == 'Env' && v is List) {
              return MapEntry(k, v.map((e) {
                final s = e.toString();
                final i = s.indexOf('=');
                return i < 0 ? s : '${s.substring(0, i)}=••••••';
              }).toList());
            }
            return MapEntry(k, walk(v));
          });
        }
        if (node is List) return node.map(walk).toList();
        return node;
      }

      return const JsonEncoder.withIndent('  ').convert(walk(data));
    } catch (_) {
      return json;
    }
  }

  static String pretty(String json) {
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(json));
    } catch (_) {
      return json;
    }
  }

  static DockerAvailability classifyError(String text, int? exitCode) {
    final t = text.toLowerCase();
    if (exitCode == 127 || t.contains('command not found') || t.contains('not found: docker')) {
      return DockerAvailability.notInstalled;
    }
    if (t.contains('permission denied') && t.contains('docker')) return DockerAvailability.permissionDenied;
    if (t.contains('a password is required') || t.contains('incorrect password') || t.contains('sudo:')) {
      return DockerAvailability.permissionDenied;
    }
    if (t.contains('cannot connect to the docker daemon') || t.contains('is the docker daemon running')) {
      return DockerAvailability.daemonDown;
    }
    return DockerAvailability.unknown;
  }
}
