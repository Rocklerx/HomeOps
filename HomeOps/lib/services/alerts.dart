import 'package:flutter/foundation.dart';

import '../core/formatters.dart';
import '../data/app_settings.dart';
import '../models/connection.dart';
import '../models/docker.dart';
import '../models/server.dart';
import '../models/systemd.dart';
import 'monitoring/monitor_service.dart';

enum AlertSeverity { critical, warning, info }

@immutable
class Alert {
  const Alert({required this.severity, required this.title, required this.detail, this.serverId});
  final AlertSeverity severity;
  final String title;
  final String detail;
  final String? serverId;
}

/// Derives alerts from current state (never from fabricated values: an
/// unavailable sensor produces no alert).
List<Alert> computeAlerts({
  required List<ServerConfig> servers,
  required ConnectionInfo Function(String id) connection,
  required MonitorState Function(String id) monitor,
  required DockerInventory? Function(String id) docker,
  required SystemdInventory? Function(String id) systemd,
  required AppSettings settings,
}) {
  final out = <Alert>[];
  for (final s in servers) {
    final c = connection(s.id);
    switch (c.status) {
      case ConnectionStatus.hostKeyChanged:
        out.add(Alert(
          severity: AlertSeverity.critical,
          title: '${s.name}: host key changed',
          detail: 'Connections are blocked until you verify the new key.',
          serverId: s.id,
        ));
      case ConnectionStatus.hostKeyUnknown:
        out.add(Alert(
          severity: AlertSeverity.warning,
          title: '${s.name}: host key approval needed',
          detail: 'Verify the fingerprint to start monitoring.',
          serverId: s.id,
        ));
      case ConnectionStatus.authFailed:
        out.add(Alert(
          severity: AlertSeverity.critical,
          title: '${s.name}: authentication failed',
          detail: c.failure?.message ?? 'Check the credentials.',
          serverId: s.id,
        ));
      case ConnectionStatus.unreachable:
        if (s.monitoringEnabled) {
          out.add(Alert(
            severity: AlertSeverity.warning,
            title: '${s.name} is offline',
            detail: c.lastSuccess == null ? (c.failure?.message ?? 'Not reachable.') : 'Last seen ${Fmt.relative(c.lastSuccess)}.',
            serverId: s.id,
          ));
        }
      default:
        break;
    }
    final m = monitor(s.id);
    final metrics = m.metrics;
    if (metrics != null && !m.fromCache) {
      final cpu = metrics.cpuPercent;
      if (cpu != null && cpu >= settings.cpuAlertPercent) {
        out.add(Alert(severity: AlertSeverity.warning, title: '${s.name}: high CPU', detail: 'CPU at ${Fmt.percent(cpu)}.', serverId: s.id));
      }
      final mem = metrics.memPercent;
      if (mem != null && mem >= settings.memAlertPercent) {
        out.add(Alert(severity: AlertSeverity.warning, title: '${s.name}: high memory use', detail: 'RAM at ${Fmt.percent(mem)}.', serverId: s.id));
      }
      for (final d in metrics.disks) {
        if (d.percent >= settings.diskAlertPercent) {
          out.add(Alert(
            severity: d.percent >= 97 ? AlertSeverity.critical : AlertSeverity.warning,
            title: '${s.name}: ${d.mount} almost full',
            detail: '${Fmt.percent(d.percent)} used, ${Fmt.bytes(d.available)} free.',
            serverId: s.id,
          ));
        }
      }
      final t = metrics.cpuTemperature;
      if (t != null && t >= settings.tempAlertCelsius) {
        out.add(Alert(severity: AlertSeverity.warning, title: '${s.name}: CPU temperature high', detail: Fmt.celsius(t), serverId: s.id));
      }
    }
    final d = docker(s.id);
    if (d != null) {
      for (final ct in d.containers) {
        if (ct.isUnhealthy) {
          out.add(Alert(severity: AlertSeverity.warning, title: '${s.name}: ${ct.name} unhealthy', detail: ct.status, serverId: s.id));
        } else if (ct.state == ContainerState.restarting) {
          out.add(Alert(severity: AlertSeverity.warning, title: '${s.name}: ${ct.name} restarting', detail: ct.status, serverId: s.id));
        }
      }
    }
    final sd = systemd(s.id);
    if (sd != null && sd.failed > 0) {
      final names = sd.units.where((u) => u.isFailed).map((u) => u.shortName).take(4).join(', ');
      out.add(Alert(
        severity: AlertSeverity.warning,
        title: '${s.name}: ${sd.failed} failed service(s)',
        detail: names,
        serverId: s.id,
      ));
    }
  }
  out.sort((a, b) => a.severity.index.compareTo(b.severity.index));
  return out;
}
