import 'package:flutter/foundation.dart';

double? _d(Object? v) => v is num ? v.toDouble() : null;
int? _i(Object? v) => v is num ? v.toInt() : null;

@immutable
class DiskUsage {
  const DiskUsage({
    required this.device,
    required this.mount,
    required this.fsType,
    required this.total,
    required this.used,
    required this.available,
    this.removable = false,
    this.aliases = const [],
  });

  final String device;
  final String mount;
  final String fsType;
  final int total;
  final int used;
  final int available;

  /// True for USB / removable block devices (from /sys/block/*/removable or
  /// the transport type), used to label external drives.
  final bool removable;

  /// Other mount points of the same filesystem (bind mounts), so a meter
  /// set up for any of them finds it.
  final List<String> aliases;

  double get percent => total <= 0 ? 0 : used * 100 / (used + available);

  /// Whether this filesystem is mounted at [path] (directly or by a bind
  /// mount).
  bool mountedAt(String path) => mount == path || aliases.contains(path);

  DiskUsage withAlias(String path) => DiskUsage(
        device: device,
        mount: mount,
        fsType: fsType,
        total: total,
        used: used,
        available: available,
        removable: removable,
        aliases: [...aliases, path],
      );

  Map<String, Object?> toJson() => {
        'device': device,
        'mount': mount,
        'fs': fsType,
        'total': total,
        'used': used,
        'avail': available,
        'removable': removable,
        if (aliases.isNotEmpty) 'aka': aliases,
      };

  factory DiskUsage.fromJson(Map<String, Object?> j) => DiskUsage(
        device: j['device'] as String? ?? '',
        mount: j['mount'] as String? ?? '',
        fsType: j['fs'] as String? ?? '',
        total: _i(j['total']) ?? 0,
        used: _i(j['used']) ?? 0,
        available: _i(j['avail']) ?? 0,
        removable: j['removable'] == true,
        aliases: (j['aka'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      );
}

@immutable
class DiskIo {
  const DiskIo({required this.device, required this.readBps, required this.writeBps});

  final String device;
  final double readBps;
  final double writeBps;

  Map<String, Object?> toJson() => {'device': device, 'r': readBps, 'w': writeBps};

  factory DiskIo.fromJson(Map<String, Object?> j) => DiskIo(
        device: j['device'] as String? ?? '',
        readBps: _d(j['r']) ?? 0,
        writeBps: _d(j['w']) ?? 0,
      );
}

@immutable
class NetInterfaceStats {
  const NetInterfaceStats({
    required this.name,
    required this.rxTotal,
    required this.txTotal,
    this.rxBps,
    this.txBps,
    this.addresses = const [],
  });

  final String name;
  final int rxTotal;
  final int txTotal;
  final double? rxBps;
  final double? txBps;
  final List<String> addresses;

  bool get isTailscale => name.startsWith('tailscale');
  bool get isVirtual =>
      name == 'lo' ||
      name.startsWith('veth') ||
      name.startsWith('docker') ||
      name.startsWith('br-') ||
      name.startsWith('virbr');

  Map<String, Object?> toJson() => {
        'name': name,
        'rxTotal': rxTotal,
        'txTotal': txTotal,
        'rx': rxBps,
        'tx': txBps,
        'addr': addresses,
      };

  factory NetInterfaceStats.fromJson(Map<String, Object?> j) => NetInterfaceStats(
        name: j['name'] as String? ?? '',
        rxTotal: _i(j['rxTotal']) ?? 0,
        txTotal: _i(j['txTotal']) ?? 0,
        rxBps: _d(j['rx']),
        txBps: _d(j['tx']),
        addresses: (j['addr'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      );
}

@immutable
class TemperatureReading {
  const TemperatureReading({required this.source, required this.label, required this.celsius});

  /// Sensor chip or thermal zone type, e.g. `coretemp`, `k10temp`, `acpitz`.
  final String source;
  final String label;
  final double celsius;

  bool get isCpu {
    final s = '${source.toLowerCase()} ${label.toLowerCase()}';
    return s.contains('coretemp') ||
        s.contains('k10temp') ||
        s.contains('zenpower') ||
        s.contains('cpu') ||
        s.contains('package') ||
        s.contains('tctl') ||
        s.contains('x86_pkg_temp') ||
        s.contains('soc');
  }

  Map<String, Object?> toJson() => {'src': source, 'label': label, 'c': celsius};

  factory TemperatureReading.fromJson(Map<String, Object?> j) => TemperatureReading(
        source: j['src'] as String? ?? '',
        label: j['label'] as String? ?? '',
        celsius: _d(j['c']) ?? 0,
      );
}

/// One live measurement of a server. Rates (CPU %, throughput) are computed
/// from the difference to the previous sample and are null on the first one.
@immutable
class ServerMetrics {
  const ServerMetrics({
    required this.timestamp,
    this.cpuPercent,
    this.perCorePercent = const [],
    this.load1,
    this.load5,
    this.load15,
    this.memTotal,
    this.memAvailable,
    this.swapTotal,
    this.swapFree,
    this.disks = const [],
    this.diskIo = const [],
    this.interfaces = const [],
    this.uptimeSeconds,
    this.temperatures = const [],
    this.processCount,
  });

  final DateTime timestamp;
  final double? cpuPercent;
  final List<double> perCorePercent;
  final double? load1;
  final double? load5;
  final double? load15;
  final int? memTotal;
  final int? memAvailable;
  final int? swapTotal;
  final int? swapFree;
  final List<DiskUsage> disks;
  final List<DiskIo> diskIo;
  final List<NetInterfaceStats> interfaces;
  final double? uptimeSeconds;
  final List<TemperatureReading> temperatures;
  final int? processCount;

  int? get memUsed =>
      (memTotal != null && memAvailable != null) ? memTotal! - memAvailable! : null;

  double? get memPercent =>
      (memTotal != null && memTotal! > 0 && memUsed != null) ? memUsed! * 100 / memTotal! : null;

  int? get swapUsed =>
      (swapTotal != null && swapFree != null) ? swapTotal! - swapFree! : null;

  double? get swapPercent =>
      (swapTotal != null && swapTotal! > 0 && swapUsed != null) ? swapUsed! * 100 / swapTotal! : null;

  /// Sum over physical interfaces (excludes loopback and container bridges).
  double? get rxBps => _sumRate((i) => i.rxBps);
  double? get txBps => _sumRate((i) => i.txBps);

  double? _sumRate(double? Function(NetInterfaceStats) f) {
    double? total;
    for (final i in interfaces) {
      if (i.isVirtual) continue;
      final v = f(i);
      if (v != null) total = (total ?? 0) + v;
    }
    return total;
  }

  double? get diskReadBps =>
      diskIo.isEmpty ? null : diskIo.fold<double>(0, (a, b) => a + b.readBps);
  double? get diskWriteBps =>
      diskIo.isEmpty ? null : diskIo.fold<double>(0, (a, b) => a + b.writeBps);

  /// Highest CPU-related temperature, or null when no sensor is exposed.
  double? get cpuTemperature {
    final cpu = temperatures.where((t) => t.isCpu).map((t) => t.celsius);
    if (cpu.isNotEmpty) return cpu.reduce((a, b) => a > b ? a : b);
    return null;
  }

  /// Root filesystem or the fullest disk when no root mount was reported.
  DiskUsage? get primaryDisk {
    for (final d in disks) {
      if (d.mount == '/') return d;
    }
    return disks.isEmpty ? null : disks.first;
  }

  double? get maxDiskPercent =>
      disks.isEmpty ? null : disks.map((d) => d.percent).reduce((a, b) => a > b ? a : b);

  int get diskTotal => disks.fold(0, (a, b) => a + b.total);
  int get diskUsed => disks.fold(0, (a, b) => a + b.used);

  Map<String, Object?> toJson() => {
        'ts': timestamp.millisecondsSinceEpoch,
        'cpu': cpuPercent,
        'cores': perCorePercent,
        'l1': load1,
        'l5': load5,
        'l15': load15,
        'memTotal': memTotal,
        'memAvail': memAvailable,
        'swapTotal': swapTotal,
        'swapFree': swapFree,
        'disks': disks.map((d) => d.toJson()).toList(),
        'io': diskIo.map((d) => d.toJson()).toList(),
        'net': interfaces.map((n) => n.toJson()).toList(),
        'uptime': uptimeSeconds,
        'temps': temperatures.map((t) => t.toJson()).toList(),
        'procs': processCount,
      };

  factory ServerMetrics.fromJson(Map<String, Object?> j) {
    List<Map<String, Object?>> maps(Object? v) =>
        (v as List?)?.whereType<Map>().map((e) => e.cast<String, Object?>()).toList() ?? const [];
    return ServerMetrics(
      timestamp: DateTime.fromMillisecondsSinceEpoch(_i(j['ts']) ?? 0),
      cpuPercent: _d(j['cpu']),
      perCorePercent: (j['cores'] as List?)?.map((e) => _d(e) ?? 0).toList() ?? const [],
      load1: _d(j['l1']),
      load5: _d(j['l5']),
      load15: _d(j['l15']),
      memTotal: _i(j['memTotal']),
      memAvailable: _i(j['memAvail']),
      swapTotal: _i(j['swapTotal']),
      swapFree: _i(j['swapFree']),
      disks: maps(j['disks']).map(DiskUsage.fromJson).toList(),
      diskIo: maps(j['io']).map(DiskIo.fromJson).toList(),
      interfaces: maps(j['net']).map(NetInterfaceStats.fromJson).toList(),
      uptimeSeconds: _d(j['uptime']),
      temperatures: maps(j['temps']).map(TemperatureReading.fromJson).toList(),
      processCount: _i(j['procs']),
    );
  }
}

/// Slow-changing host facts collected once per connection.
@immutable
class ServerStaticInfo {
  const ServerStaticInfo({
    required this.collectedAt,
    this.hostname,
    this.osName,
    this.kernel,
    this.architecture,
    this.cpuModel,
    this.cpuCores,
    this.cpuThreads,
    this.cpuSockets,
    this.vendor,
    this.product,
    this.board,
    this.biosVersion,
    this.virtualization,
    this.dockerAvailable,
    this.systemdAvailable,
    this.tailscaleIps = const [],
    this.bootTime,
  });

  final DateTime collectedAt;
  final String? hostname;
  final String? osName;
  final String? kernel;
  final String? architecture;
  final String? cpuModel;
  final int? cpuCores;
  final int? cpuThreads;
  final int? cpuSockets;
  final String? vendor;
  final String? product;
  final String? board;
  final String? biosVersion;
  final String? virtualization;
  final bool? dockerAvailable;
  final bool? systemdAvailable;
  final List<String> tailscaleIps;
  final DateTime? bootTime;

  Map<String, Object?> toJson() => {
        'at': collectedAt.millisecondsSinceEpoch,
        'hostname': hostname,
        'os': osName,
        'kernel': kernel,
        'arch': architecture,
        'cpuModel': cpuModel,
        'cores': cpuCores,
        'threads': cpuThreads,
        'sockets': cpuSockets,
        'vendor': vendor,
        'product': product,
        'board': board,
        'bios': biosVersion,
        'virt': virtualization,
        'docker': dockerAvailable,
        'systemd': systemdAvailable,
        'tsIps': tailscaleIps,
        'boot': bootTime?.millisecondsSinceEpoch,
      };

  factory ServerStaticInfo.fromJson(Map<String, Object?> j) => ServerStaticInfo(
        collectedAt: DateTime.fromMillisecondsSinceEpoch(_i(j['at']) ?? 0),
        hostname: j['hostname'] as String?,
        osName: j['os'] as String?,
        kernel: j['kernel'] as String?,
        architecture: j['arch'] as String?,
        cpuModel: j['cpuModel'] as String?,
        cpuCores: _i(j['cores']),
        cpuThreads: _i(j['threads']),
        cpuSockets: _i(j['sockets']),
        vendor: j['vendor'] as String?,
        product: j['product'] as String?,
        board: j['board'] as String?,
        biosVersion: j['bios'] as String?,
        virtualization: j['virt'] as String?,
        dockerAvailable: j['docker'] as bool?,
        systemdAvailable: j['systemd'] as bool?,
        tailscaleIps: (j['tsIps'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        bootTime: _i(j['boot']) == null ? null : DateTime.fromMillisecondsSinceEpoch(_i(j['boot'])!),
      );
}

/// Persisted history point (one row in `metric_samples`).
@immutable
class MetricSample {
  const MetricSample({
    required this.serverId,
    required this.time,
    this.cpu,
    this.memUsed,
    this.memTotal,
    this.swapUsed,
    this.load1,
    this.rxBps,
    this.txBps,
    this.readBps,
    this.writeBps,
    this.cpuTemp,
    this.diskPercent,
  });

  final String serverId;
  final DateTime time;
  final double? cpu;
  final int? memUsed;
  final int? memTotal;
  final int? swapUsed;
  final double? load1;
  final double? rxBps;
  final double? txBps;
  final double? readBps;
  final double? writeBps;
  final double? cpuTemp;
  final double? diskPercent;

  double? get memPercent =>
      (memUsed != null && memTotal != null && memTotal! > 0) ? memUsed! * 100 / memTotal! : null;

  factory MetricSample.fromMetrics(String serverId, ServerMetrics m) => MetricSample(
        serverId: serverId,
        time: m.timestamp,
        cpu: m.cpuPercent,
        memUsed: m.memUsed,
        memTotal: m.memTotal,
        swapUsed: m.swapUsed,
        load1: m.load1,
        rxBps: m.rxBps,
        txBps: m.txBps,
        readBps: m.diskReadBps,
        writeBps: m.diskWriteBps,
        cpuTemp: m.cpuTemperature,
        diskPercent: m.maxDiskPercent,
      );
}
