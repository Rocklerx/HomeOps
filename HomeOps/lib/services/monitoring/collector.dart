import 'dart:math' as math;

import '../../models/metrics.dart';

/// Remote scripts and parsers for agentless monitoring.
///
/// A single short-lived `sh` command per poll reads kernel counters from
/// `/proc` and `/sys` (no root, no agent, no files written on the server).
/// Rates are computed on the client from consecutive samples, using
/// `/proc/uptime` as a high-resolution server-side clock.
abstract final class Collector {
  /// Fast, read-only collector run on every poll. Only local filesystems are
  /// queried with `df -l` so that a hung network mount can never block it.
  static const String metricsScript = r'''
export LC_ALL=C
echo '@@homeops 1'
echo '@@uptime'; cat /proc/uptime 2>/dev/null
echo '@@loadavg'; cat /proc/loadavg 2>/dev/null
echo '@@stat'; grep '^cpu' /proc/stat 2>/dev/null
echo '@@meminfo'; grep -E '^(MemTotal|MemFree|MemAvailable|Buffers|Cached|SReclaimable|SwapTotal|SwapFree):' /proc/meminfo 2>/dev/null
echo '@@netdev'; tail -n +3 /proc/net/dev 2>/dev/null
echo '@@diskstats'; cat /proc/diskstats 2>/dev/null
echo '@@df'; df -P -B1 -T -l -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs -x ramfs 2>/dev/null
echo '@@netmounts'; grep -E ' (nfs|nfs4|cifs|smb3|smbfs|fuse\.sshfs|fuse\.rclone|glusterfs|ceph) ' /proc/mounts 2>/dev/null
echo '@@removable'; for d in /sys/block/*; do [ -r "$d/removable" ] && printf '%s %s\n' "${d##*/}" "$(cat "$d/removable" 2>/dev/null)"; done 2>/dev/null
echo '@@usb'; for l in /dev/disk/by-id/usb-*; do [ -e "$l" ] && readlink -f "$l"; done 2>/dev/null
echo '@@thermal'; for z in /sys/class/thermal/thermal_zone*; do [ -r "$z/temp" ] && printf '%s %s\n' "$(tr ' ' '_' < "$z/type" 2>/dev/null)" "$(cat "$z/temp" 2>/dev/null)"; done 2>/dev/null
echo '@@hwmon'; for h in /sys/class/hwmon/hwmon*; do n=$(tr ' ' '_' < "$h/name" 2>/dev/null); for t in "$h"/temp*_input; do [ -r "$t" ] || continue; l=$(tr ' ' '_' < "${t%_input}_label" 2>/dev/null); printf '%s %s %s\n' "${n:-hwmon}" "${l:-$(basename "$t" _input)}" "$(cat "$t" 2>/dev/null)"; done; done 2>/dev/null
echo '@@ipaddr'; ip -o addr show 2>/dev/null
echo '@@procs'; ls -d /proc/[0-9]* 2>/dev/null | wc -l
echo '@@end'
''';

  /// Usage of network filesystems. Run separately with a short timeout
  /// because `statfs` on an unreachable NFS/SMB server can block.
  static const String networkDfScript =
      r'export LC_ALL=C; timeout -k 2 6 df -P -B1 -T -t nfs -t nfs4 -t cifs -t smb3 -t fuse.sshfs -t fuse.rclone 2>/dev/null; true';

  /// Slow-changing host facts, collected once per connection.
  static const String staticInfoScript = r'''
export LC_ALL=C
echo '@@hostname'; hostname 2>/dev/null || cat /proc/sys/kernel/hostname 2>/dev/null
echo '@@os'; ( . /etc/os-release 2>/dev/null && echo "$PRETTY_NAME" )
echo '@@kernel'; uname -r 2>/dev/null
echo '@@arch'; uname -m 2>/dev/null
echo '@@lscpu'; lscpu 2>/dev/null | grep -E '^(Model name|Socket\(s\)|Core\(s\) per socket|Thread\(s\) per core|CPU\(s\)):'
echo '@@cpuinfo'; grep -m1 -E '^(model name|Hardware|Model)[[:space:]]*:' /proc/cpuinfo 2>/dev/null
echo '@@nproc'; nproc 2>/dev/null
echo '@@dmi'; for f in sys_vendor product_name board_vendor board_name bios_version; do printf '%s=%s\n' "$f" "$(cat /sys/class/dmi/id/$f 2>/dev/null)"; done
echo '@@dtmodel'; [ -r /proc/device-tree/model ] && tr -d '\000' < /proc/device-tree/model; echo
echo '@@virt'; systemd-detect-virt 2>/dev/null
echo '@@docker'; command -v docker >/dev/null 2>&1 && echo yes || echo no
echo '@@systemd'; [ -d /run/systemd/system ] && echo yes || echo no
echo '@@tailscale'; ip -o addr show dev tailscale0 2>/dev/null
echo '@@btime'; grep '^btime' /proc/stat 2>/dev/null
echo '@@end'
''';

  /// Splits collector output into named sections.
  static Map<String, List<String>> sections(String output) {
    final result = <String, List<String>>{};
    List<String>? current;
    for (final raw in output.split('\n')) {
      final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
      if (line.startsWith('@@')) {
        final name = line.substring(2).split(' ').first;
        current = result.putIfAbsent(name, () => <String>[]);
        continue;
      }
      if (current != null && line.isNotEmpty) current.add(line);
    }
    return result;
  }
}

/// Raw counters of one collector run.
class RawSample {
  RawSample({
    required this.receivedAt,
    this.uptime,
    this.load,
    this.cpu = const {},
    this.mem = const {},
    this.net = const {},
    this.disk = const {},
    this.df = const [],
    this.netMounts = const [],
    this.removable = const {},
    this.usbDevices = const {},
    this.temps = const [],
    this.addresses = const {},
    this.processCount,
  });

  final DateTime receivedAt;
  final double? uptime;
  final List<double>? load;

  /// `cpu`, `cpu0`, ... -> jiffies (user nice system idle iowait irq softirq steal).
  final Map<String, List<int>> cpu;

  /// /proc/meminfo values in bytes.
  final Map<String, int> mem;

  /// Interface -> (rxBytes, txBytes).
  final Map<String, ({int rx, int tx})> net;

  /// Whole block devices -> (sectorsRead, sectorsWritten).
  final Map<String, ({int read, int written})> disk;
  final List<DiskUsage> df;
  final List<({String source, String mount, String type})> netMounts;
  final Map<String, bool> removable;
  final Set<String> usbDevices;
  final List<TemperatureReading> temps;
  final Map<String, List<String>> addresses;
  final int? processCount;

  static final RegExp _ws = RegExp(r'\s+');
  static final RegExp _wholeDisk = RegExp(r'^(sd[a-z]+|hd[a-z]+|vd[a-z]+|xvd[a-z]+|nvme\d+n\d+|mmcblk\d+|md\d+)$');

  factory RawSample.parse(String output, {DateTime? receivedAt}) {
    final s = Collector.sections(output);

    double? uptime;
    final up = s['uptime'];
    if (up != null && up.isNotEmpty) uptime = double.tryParse(up.first.trim().split(_ws).first);

    List<double>? load;
    final la = s['loadavg'];
    if (la != null && la.isNotEmpty) {
      final p = la.first.trim().split(_ws);
      if (p.length >= 3) {
        final v = p.take(3).map(double.tryParse).toList();
        if (v.every((e) => e != null)) load = v.cast<double>();
      }
    }

    final cpu = <String, List<int>>{};
    for (final line in s['stat'] ?? const <String>[]) {
      final p = line.trim().split(_ws);
      if (p.length < 5 || !p.first.startsWith('cpu')) continue;
      final nums = p.skip(1).take(8).map((e) => int.tryParse(e) ?? 0).toList();
      while (nums.length < 8) {
        nums.add(0);
      }
      cpu[p.first] = nums;
    }

    final mem = <String, int>{};
    for (final line in s['meminfo'] ?? const <String>[]) {
      final i = line.indexOf(':');
      if (i < 0) continue;
      final key = line.substring(0, i).trim();
      final p = line.substring(i + 1).trim().split(_ws);
      final v = int.tryParse(p.first);
      if (v == null) continue;
      final unit = p.length > 1 ? p[1].toLowerCase() : '';
      mem[key] = unit == 'kb' ? v * 1024 : v;
    }

    final net = <String, ({int rx, int tx})>{};
    for (final line in s['netdev'] ?? const <String>[]) {
      final i = line.indexOf(':');
      if (i < 0) continue;
      final name = line.substring(0, i).trim();
      final p = line.substring(i + 1).trim().split(_ws);
      if (p.length < 9) continue;
      final rx = int.tryParse(p[0]);
      final tx = int.tryParse(p[8]);
      if (rx == null || tx == null) continue;
      net[name] = (rx: rx, tx: tx);
    }

    final disk = <String, ({int read, int written})>{};
    for (final line in s['diskstats'] ?? const <String>[]) {
      final p = line.trim().split(_ws);
      if (p.length < 10) continue;
      final name = p[2];
      if (!_wholeDisk.hasMatch(name)) continue;
      final r = int.tryParse(p[5]);
      final w = int.tryParse(p[9]);
      if (r == null || w == null) continue;
      disk[name] = (read: r, written: w);
    }

    final removable = <String, bool>{};
    for (final line in s['removable'] ?? const <String>[]) {
      final p = line.trim().split(_ws);
      if (p.length == 2) removable[p[0]] = p[1] == '1';
    }
    final usb = <String>{};
    for (final line in s['usb'] ?? const <String>[]) {
      final dev = line.trim().split('/').last;
      if (dev.isNotEmpty) usb.add(dev);
    }

    final df = parseDf(s['df'] ?? const [], removable: removable, usb: usb);

    final netMounts = <({String source, String mount, String type})>[];
    for (final line in s['netmounts'] ?? const <String>[]) {
      final p = line.trim().split(' ');
      if (p.length < 3) continue;
      netMounts.add((source: _unescapeMount(p[0]), mount: _unescapeMount(p[1]), type: p[2]));
    }

    final temps = <TemperatureReading>[];
    for (final line in s['hwmon'] ?? const <String>[]) {
      final p = line.trim().split(_ws);
      if (p.length < 3) continue;
      final milli = int.tryParse(p[2]);
      if (milli == null) continue;
      final c = milli / 1000.0;
      if (c <= -40 || c >= 150) continue;
      temps.add(TemperatureReading(source: p[0], label: p[1].replaceAll('_', ' '), celsius: c));
    }
    if (temps.isEmpty) {
      for (final line in s['thermal'] ?? const <String>[]) {
        final p = line.trim().split(_ws);
        if (p.length < 2) continue;
        final milli = int.tryParse(p[1]);
        if (milli == null) continue;
        final c = milli / 1000.0;
        if (c <= -40 || c >= 150) continue;
        temps.add(TemperatureReading(source: 'thermal', label: p[0].replaceAll('_', ' '), celsius: c));
      }
    }

    final addresses = parseIpAddr(s['ipaddr'] ?? const []);

    int? procs;
    final pc = s['procs'];
    if (pc != null && pc.isNotEmpty) procs = int.tryParse(pc.first.trim());

    return RawSample(
      receivedAt: receivedAt ?? DateTime.now(),
      uptime: uptime,
      load: load,
      cpu: cpu,
      mem: mem,
      net: net,
      disk: disk,
      df: df,
      netMounts: netMounts,
      removable: removable,
      usbDevices: usb,
      temps: temps,
      addresses: addresses,
      processCount: procs,
    );
  }

  /// Parses `df -P -B1 -T` output.
  static List<DiskUsage> parseDf(
    List<String> lines, {
    Map<String, bool> removable = const {},
    Set<String> usb = const {},
  }) {
    final out = <DiskUsage>[];
    final seen = <String>{};
    for (final line in lines) {
      if (line.startsWith('Filesystem')) continue;
      final p = line.trim().split(_ws);
      if (p.length < 7) continue;
      final total = int.tryParse(p[2]);
      final used = int.tryParse(p[3]);
      final avail = int.tryParse(p[4]);
      if (total == null || used == null || avail == null || total == 0) continue;
      final mount = p.sublist(6).join(' ');
      final device = p[0];
      // Skip duplicate bind mounts, Docker internals and WSL host shares.
      if (mount.startsWith('/var/lib/docker/') ||
          mount.startsWith('/snap/') ||
          mount.startsWith('/run/') ||
          mount.startsWith('/usr/lib/wsl') ||
          mount == '/init' ||
          p[1] == 'rootfs') {
        continue;
      }
      final key = '$device|$total|$used';
      if (!seen.add(key) && mount != '/') {
        // A bind mount of a filesystem already listed: remember the extra
        // mount point on the first entry instead of listing it twice.
        final i = out.indexWhere((d) => '${d.device}|${d.total}|${d.used}' == key);
        if (i >= 0) out[i] = out[i].withAlias(mount);
        continue;
      }
      final base = _blockBase(device);
      final isRemovable = base != null && (removable[base] == true || usb.contains(base) || usb.any((u) => device.endsWith(u)));
      out.add(DiskUsage(
        device: device,
        mount: mount,
        fsType: p[1],
        total: total,
        used: used,
        available: avail,
        removable: isRemovable,
      ));
    }
    out.sort((a, b) {
      if (a.mount == '/') return -1;
      if (b.mount == '/') return 1;
      return a.mount.compareTo(b.mount);
    });
    return out;
  }

  /// `/dev/sdb1` -> `sdb`, `/dev/nvme0n1p2` -> `nvme0n1`, `/dev/mmcblk0p1` -> `mmcblk0`.
  static String? _blockBase(String device) {
    if (!device.startsWith('/dev/')) return null;
    final name = device.substring(5);
    final nvme = RegExp(r'^(nvme\d+n\d+|mmcblk\d+)(p\d+)?$').firstMatch(name);
    if (nvme != null) return nvme.group(1);
    final sd = RegExp(r'^([a-z]+?)(\d+)?$').firstMatch(name);
    return sd?.group(1) ?? name;
  }

  static String _unescapeMount(String s) =>
      s.replaceAllMapped(RegExp(r'\\([0-7]{3})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 8)));

  /// Parses `ip -o addr show` into interface -> CIDR addresses.
  static Map<String, List<String>> parseIpAddr(List<String> lines) {
    final out = <String, List<String>>{};
    for (final line in lines) {
      final p = line.trim().split(_ws);
      if (p.length < 4) continue;
      var name = p[1];
      if (name.endsWith(':')) name = name.substring(0, name.length - 1);
      final at = name.indexOf('@');
      if (at > 0) name = name.substring(0, at);
      final famIdx = p.indexWhere((e) => e == 'inet' || e == 'inet6');
      if (famIdx < 0 || famIdx + 1 >= p.length) continue;
      final addr = p[famIdx + 1];
      if (addr.startsWith('fe80:')) continue;
      out.putIfAbsent(name, () => []).add(addr);
    }
    return out;
  }
}

/// Computes [ServerMetrics] from two consecutive [RawSample]s.
abstract final class MetricsCalculator {
  static ServerMetrics compute(RawSample? prev, RawSample cur) {
    // Rates are only meaningful when the server did not reboot in between.
    final usable = prev != null &&
        prev.uptime != null &&
        cur.uptime != null &&
        cur.uptime! > prev.uptime! &&
        (cur.uptime! - prev.uptime!) < 3600;
    final dt = usable ? cur.uptime! - prev.uptime! : 0.0;

    double? cpuPct(List<int>? a, List<int>? b) {
      if (a == null || b == null) return null;
      final totalA = a.fold<int>(0, (s, e) => s + e);
      final totalB = b.fold<int>(0, (s, e) => s + e);
      final idleA = a[3] + a[4];
      final idleB = b[3] + b[4];
      final dTotal = totalB - totalA;
      final dIdle = idleB - idleA;
      if (dTotal <= 0) return null;
      return ((dTotal - dIdle) * 100 / dTotal).clamp(0, 100).toDouble();
    }

    double? cpu;
    final perCore = <double>[];
    if (usable) {
      cpu = cpuPct(prev.cpu['cpu'], cur.cpu['cpu']);
      final cores = cur.cpu.keys.where((k) => k != 'cpu').toList()
        ..sort((a, b) => (int.tryParse(a.substring(3)) ?? 0).compareTo(int.tryParse(b.substring(3)) ?? 0));
      for (final k in cores) {
        perCore.add(cpuPct(prev.cpu[k], cur.cpu[k]) ?? 0);
      }
    }

    final interfaces = <NetInterfaceStats>[];
    for (final e in cur.net.entries) {
      double? rx;
      double? tx;
      final p = usable ? prev.net[e.key] : null;
      if (p != null && dt > 0) {
        final dRx = e.value.rx - p.rx;
        final dTx = e.value.tx - p.tx;
        rx = dRx >= 0 ? dRx / dt : null;
        tx = dTx >= 0 ? dTx / dt : null;
      }
      interfaces.add(NetInterfaceStats(
        name: e.key,
        rxTotal: e.value.rx,
        txTotal: e.value.tx,
        rxBps: rx,
        txBps: tx,
        addresses: cur.addresses[e.key] ?? const [],
      ));
    }
    interfaces.sort((a, b) {
      int rank(NetInterfaceStats i) => i.name == 'lo' ? 3 : (i.isVirtual ? 2 : (i.isTailscale ? 1 : 0));
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.name.compareTo(b.name);
    });

    final io = <DiskIo>[];
    if (usable && dt > 0) {
      for (final e in cur.disk.entries) {
        final p = prev.disk[e.key];
        if (p == null) continue;
        final r = (e.value.read - p.read) * 512 / dt;
        final w = (e.value.written - p.written) * 512 / dt;
        io.add(DiskIo(device: e.key, readBps: math.max(0, r), writeBps: math.max(0, w)));
      }
      io.sort((a, b) => a.device.compareTo(b.device));
    }

    final mem = cur.mem;
    int? memAvail = mem['MemAvailable'];
    if (memAvail == null && mem['MemFree'] != null) {
      // Kernels before 3.14 lack MemAvailable; approximate like `free`.
      memAvail = (mem['MemFree'] ?? 0) + (mem['Buffers'] ?? 0) + (mem['Cached'] ?? 0) + (mem['SReclaimable'] ?? 0);
    }

    return ServerMetrics(
      timestamp: cur.receivedAt,
      cpuPercent: cpu,
      perCorePercent: perCore,
      load1: cur.load?[0],
      load5: cur.load?[1],
      load15: cur.load?[2],
      memTotal: mem['MemTotal'],
      memAvailable: memAvail,
      swapTotal: mem['SwapTotal'],
      swapFree: mem['SwapFree'],
      disks: cur.df,
      diskIo: io,
      interfaces: interfaces,
      uptimeSeconds: cur.uptime,
      temperatures: cur.temps,
      processCount: cur.processCount,
    );
  }
}

/// Parses [Collector.staticInfoScript] output.
ServerStaticInfo parseStaticInfo(String output, {DateTime? now}) {
  final s = Collector.sections(output);
  String? first(String k) {
    final v = s[k];
    if (v == null || v.isEmpty) return null;
    final t = v.first.trim();
    return t.isEmpty ? null : t;
  }

  final lscpu = <String, String>{};
  for (final line in s['lscpu'] ?? const <String>[]) {
    final i = line.indexOf(':');
    if (i > 0) lscpu[line.substring(0, i).trim()] = line.substring(i + 1).trim();
  }
  String? cpuModel = lscpu['Model name'];
  if (cpuModel == null) {
    final ci = first('cpuinfo');
    if (ci != null && ci.contains(':')) cpuModel = ci.substring(ci.indexOf(':') + 1).trim();
  }
  final threads = int.tryParse(lscpu['CPU(s)'] ?? '') ?? int.tryParse(first('nproc') ?? '');
  final sockets = int.tryParse(lscpu['Socket(s)'] ?? '');
  final coresPerSocket = int.tryParse(lscpu['Core(s) per socket'] ?? '');
  final cores = (sockets != null && coresPerSocket != null) ? sockets * coresPerSocket : null;

  final dmi = <String, String>{};
  for (final line in s['dmi'] ?? const <String>[]) {
    final i = line.indexOf('=');
    if (i <= 0) continue;
    final v = line.substring(i + 1).trim();
    if (v.isEmpty || v.toLowerCase().contains('to be filled') || v.toLowerCase() == 'default string') continue;
    dmi[line.substring(0, i)] = v;
  }
  final dtModel = first('dtmodel');

  final tsIps = <String>[];
  for (final line in s['tailscale'] ?? const <String>[]) {
    final p = line.trim().split(RegExp(r'\s+'));
    final i = p.indexWhere((e) => e == 'inet' || e == 'inet6');
    if (i >= 0 && i + 1 < p.length) {
      final a = p[i + 1].split('/').first;
      if (!a.startsWith('fe80:')) tsIps.add(a);
    }
  }

  DateTime? boot;
  final bt = first('btime');
  if (bt != null) {
    final secs = int.tryParse(bt.split(RegExp(r'\s+')).last);
    if (secs != null) boot = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
  }
  final virt = first('virt');

  return ServerStaticInfo(
    collectedAt: now ?? DateTime.now(),
    hostname: first('hostname'),
    osName: first('os'),
    kernel: first('kernel'),
    architecture: first('arch'),
    cpuModel: cpuModel,
    cpuCores: cores,
    cpuThreads: threads,
    cpuSockets: sockets,
    vendor: dmi['sys_vendor'],
    product: dmi['product_name'] ?? dtModel,
    board: dmi['board_name'],
    biosVersion: dmi['bios_version'],
    virtualization: (virt == null || virt == 'none') ? null : virt,
    dockerAvailable: first('docker') == null ? null : first('docker') == 'yes',
    systemdAvailable: first('systemd') == null ? null : first('systemd') == 'yes',
    tailscaleIps: tsIps,
    bootTime: boot,
  );
}
