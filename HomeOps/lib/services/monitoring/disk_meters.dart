import 'package:flutter/foundation.dart';

import '../../models/metrics.dart';
import '../../models/server.dart';

/// A disk meter as shown on the dashboard and the server card: the meter's
/// name and mount point and, if the disk is mounted, its usage.
@immutable
class DiskMeterView {
  const DiskMeterView({required this.meter, this.usage, this.measured = true});

  final DiskMeter meter;

  /// Usage of the filesystem mounted there; null when it is not mounted
  /// (or nothing was measured yet, see [measured]).
  final DiskUsage? usage;

  /// False when the server has not reported any disks yet: then the state
  /// is unknown, not "not connected".
  final bool measured;

  String get label => meter.displayLabel;
  String get mount => meter.mount;
  bool get connected => usage != null;

  /// Short caption for a narrow LED column ("EXT HDD").
  String get shortLabel {
    final l = label.toUpperCase();
    if (l == 'EXTERNAL HDD') return 'EXT HDD';
    return l.length <= 8 ? l : l.substring(0, 8);
  }
}

/// Default name for an automatically found external drive.
const externalDriveLabel = 'External HDD';

/// Meters of [server] with the usage from [metrics].
///
/// Configured meters ([ServerConfig.diskMeters]) are always listed, also
/// when their disk is not mounted (then [DiskMeterView.connected] is
/// false). Without a configuration, mounted USB drives are listed.
List<DiskMeterView> diskMetersFor(ServerConfig server, ServerMetrics? metrics) {
  final measured = metrics != null && metrics.disks.isNotEmpty;
  DiskUsage? find(String mount) {
    if (metrics == null) return null;
    for (final d in metrics.disks) {
      if (d.mountedAt(mount)) return d;
    }
    return null;
  }

  final configured = server.diskMeters;
  if (configured != null) {
    return [for (final c in configured) DiskMeterView(meter: c, usage: find(c.mount), measured: measured)];
  }
  return [for (final c in automaticMeters(metrics)) DiskMeterView(meter: c, usage: find(c.mount), measured: measured)];
}

/// Meters for the USB drives in [metrics] (never the system disk).
List<DiskMeter> automaticMeters(ServerMetrics? metrics) {
  final usb = [for (final d in metrics?.disks ?? const <DiskUsage>[]) if (d.removable && d.mount != '/') d];
  if (usb.isEmpty) return const [];
  if (usb.length == 1) return [DiskMeter(mount: usb.single.mount, label: externalDriveLabel)];
  return [for (final d in usb) DiskMeter(mount: d.mount, label: '$externalDriveLabel ${DiskMeter.defaultLabel(d.mount).replaceFirst('Disk ', '')}')];
}

/// The meters to remember for [server] after [metrics] arrived, or null if
/// nothing changes. Automatic servers keep the USB drives they have seen, so
/// a drive that is later unplugged still shows "Not connected" instead of
/// disappearing.
List<DiskMeter>? metersToRemember(ServerConfig server, ServerMetrics metrics) {
  if (server.diskMeters != null) return null;
  final found = automaticMeters(metrics);
  return found.isEmpty ? null : found;
}
