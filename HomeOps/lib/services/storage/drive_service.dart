import 'package:flutter/foundation.dart';

import '../../core/shell.dart';
import '../../models/activity.dart';
import '../../models/connection.dart';
import '../../models/docker.dart';
import '../../models/server.dart';
import '../../ssh/connection_manager.dart';
import '../activity_log.dart';
import '../docker/docker_service.dart';

/// The line of the server's /etc/fstab for a mount point.
@immutable
class FstabEntry {
  const FstabEntry({required this.source, required this.fsType, required this.options});

  /// `UUID=…`, `LABEL=…`, `PARTUUID=…` or a `/dev/…` path.
  final String source;
  final String fsType;
  final List<String> options;

  /// The expected UUID when the entry names one.
  String? get uuid => source.startsWith('UUID=') ? source.substring(5) : null;
}

enum DriveState {
  /// Mounted (the device of the fstab entry, when it names one).
  mounted,

  /// Mounted, but not the device the fstab entry names.
  wrongDevice,

  /// Listed in fstab and connected, not mounted: Mount can help.
  notMounted,

  /// Listed in fstab, but the server does not see the device (cable, power,
  /// or a drive that went to sleep and dropped off USB).
  notDetected,

  /// Not in /etc/fstab: HomeOps mounts only drives the server lists there.
  notInFstab,

  /// The check itself did not work.
  unknown,
}

/// What the server says about the drive at [mount] (read only, no sudo).
@immutable
class DriveCheck {
  const DriveCheck({
    required this.mount,
    required this.state,
    this.entry,
    this.device,
    this.mountedSource,
    this.mountedUuid,
    this.fsType,
    this.size,
    this.used,
    this.message = '',
  });

  final String mount;
  final DriveState state;
  final FstabEntry? entry;

  /// The device the fstab entry points to (`/dev/sdb1`) when connected.
  final String? device;

  /// What is mounted there now.
  final String? mountedSource;
  final String? mountedUuid;
  final String? fsType;
  final int? size;
  final int? used;
  final String message;

  bool get canMount => state == DriveState.notMounted;
  bool get isMounted => state == DriveState.mounted || state == DriveState.wrongDevice;
}

@immutable
class DriveResult {
  const DriveResult({required this.success, required this.message, this.check, this.output = ''});
  final bool success;
  final String message;
  final DriveCheck? check;

  /// What the server printed (for "Details").
  final String output;
}

/// A container with a bind mount on the drive.
@immutable
class DriveContainer {
  const DriveContainer({required this.name, required this.status});
  final String name;

  /// `running`, `exited`, ...
  final String status;
  bool get running => status == 'running';
}

/// Mounting an external drive from HomeOps (1.5.0), the way the owner did
/// by hand: the server's own /etc/fstab says which disk belongs at a mount
/// point, `mount <mount point>` mounts exactly that, and HomeOps then
/// checks that this disk is what is mounted.
///
/// Nothing is installed on the server and nothing is hard-coded: the mount
/// point comes from the server's disk meters, the device from its fstab.
/// HomeOps never repairs or formats a drive (no ntfsfix, fsck, mkfs), never
/// mounts a device that is not in fstab, never forces an unmount, and one
/// run at a time per server holds a lock (flock in /run/lock).
class DriveService {
  DriveService({required ConnectionManager connections, required DockerService docker, required ActivityLog activity})
      : _connections = connections,
        _docker = docker,
        _activity = activity;

  final ConnectionManager _connections;
  final DockerService _docker;
  final ActivityLog _activity;

  /// System places HomeOps never mounts or unmounts.
  static const _system = {'/', '/boot', '/boot/efi', '/usr', '/var', '/etc', '/home', '/root', '/opt', '/srv', '/tmp', '/proc', '/sys', '/dev', '/run', '/bin', '/sbin', '/lib'};

  /// Whether [mount] is a mount point HomeOps may work on: an absolute,
  /// plain path below a top-level folder, not a system place.
  static bool validMount(String mount) {
    if (mount.length > 200 || !mount.startsWith('/') || mount.contains('\n') || mount.contains('\u0000')) return false;
    final parts = mount.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty || parts.any((p) => p == '.' || p == '..')) return false;
    final clean = '/${parts.join('/')}';
    if (clean != mount) return false;
    return !_system.contains(mount) && !const {'proc', 'sys', 'dev', 'run'}.contains(parts.first);
  }

  /// fstab writes spaces in paths as `\040`.
  static String _fstabPath(String mount) => mount.replaceAll(' ', r'\040');

  static String _fstabAwk(String action) => "awk -v m=\"\$F\" '\$1 !~ /^#/ && NF >= 3 && \$2 == m { $action }' /etc/fstab 2>/dev/null";

  /// The read-only check (no sudo).
  @visibleForTesting
  static String probeScript(String mount) => [
        'export LC_ALL=C',
        'M=${shQuote(mount)}',
        'F=${shQuote(_fstabPath(mount))}',
        'S=\$(${_fstabAwk(r'print $1; exit')})',
        '[ -n "\$S" ] && ${_fstabAwk(r'print "@@fstab", $1, $3, $4; exit')}',
        'case "\$S" in UUID=*) D="/dev/disk/by-uuid/\${S#UUID=}";; PARTUUID=*) D="/dev/disk/by-partuuid/\${S#PARTUUID=}";; LABEL=*) D="/dev/disk/by-label/\${S#LABEL=}";; /dev/*) D="\$S";; *) D="";; esac',
        r'case "$D" in *\\*) D="";; esac',
        r'if [ -z "$S" ]; then echo "@@device none"; elif [ -z "$D" ]; then echo "@@device unknown"; elif [ -e "$D" ]; then echo "@@device $(readlink -f -- "$D")"; else echo "@@device missing"; fi',
        r'if mountpoint -q -- "$M" 2>/dev/null; then echo "@@mounted yes"; else echo "@@mounted no"; fi',
        r'findmnt -n -P -o SOURCE,UUID,FSTYPE --mountpoint "$M" 2>/dev/null | head -n 1 | sed "s/^/@@source /"',
        r'df -P -B1 -- "$M" 2>/dev/null | tail -n 1 | sed "s/^/@@df /"',
        'true',
      ].join('\n');

  /// Reads the answer of [probeScript].
  @visibleForTesting
  static DriveCheck parseProbe(String mount, String out) {
    FstabEntry? entry;
    String? device;
    var deviceState = 'none';
    var mounted = false;
    String? src, uuid, fs;
    int? size, used;
    for (final raw in out.split('\n')) {
      final line = raw.trim();
      if (line.startsWith('@@fstab ')) {
        final p = line.substring(8).split(RegExp(r'\s+'));
        if (p.length >= 2) entry = FstabEntry(source: p[0], fsType: p[1], options: p.length > 2 ? p[2].split(',') : const []);
      } else if (line.startsWith('@@device ')) {
        final v = line.substring(9).trim();
        if (v.startsWith('/')) {
          device = v;
          deviceState = 'present';
        } else {
          deviceState = v;
        }
      } else if (line == '@@mounted yes') {
        mounted = true;
      } else if (line.startsWith('@@source ')) {
        final kv = {for (final m in RegExp(r'(\w+)="([^"]*)"').allMatches(line)) m[1]!: m[2]!};
        src = kv['SOURCE'];
        uuid = (kv['UUID'] ?? '').isEmpty ? null : kv['UUID'];
        fs = kv['FSTYPE'];
      } else if (line.startsWith('@@df ') && mounted) {
        final p = line.substring(5).split(RegExp(r'\s+'));
        if (p.length >= 6 && p.last == mount) {
          size = int.tryParse(p[1]);
          used = int.tryParse(p[2]);
        }
      }
    }
    final DriveState state;
    final String message;
    if (mounted) {
      final expectUuid = entry?.uuid;
      final right = entry == null ||
          (expectUuid != null && uuid != null && uuid.toLowerCase() == expectUuid.toLowerCase()) ||
          (device != null && src == device) ||
          (expectUuid == null && device == null);
      state = right ? DriveState.mounted : DriveState.wrongDevice;
      message = right ? 'Mounted at $mount${src == null ? '' : ' ($src)'}' : 'Something else is mounted at $mount (${src ?? 'unknown device'}), not the drive in /etc/fstab. HomeOps leaves it alone.';
    } else if (entry == null) {
      state = DriveState.notInFstab;
      message = '$mount is not in the server\'s /etc/fstab. HomeOps only mounts drives listed there.';
    } else if (deviceState == 'missing') {
      state = DriveState.notDetected;
      message = 'The server does not see the drive (${entry.source}). Check that it is plugged in and has power, then check again.';
    } else {
      state = DriveState.notMounted;
      message = 'Connected${device == null ? '' : ' ($device)'} but not mounted at $mount.';
    }
    return DriveCheck(mount: mount, state: state, entry: entry, device: device, mountedSource: src, mountedUuid: uuid, fsType: fs, size: size, used: used, message: message);
  }

  /// The lock that keeps two mount / unmount runs apart (also from two
  /// devices at once).
  static const _lock = r'L=/run/lock; [ -d "$L" ] || L=/tmp; if command -v flock >/dev/null 2>&1; then exec 9>"$L/homeops-mount.lock" || exit 90; flock -n 9 || { echo "@@busy"; exit 91; }; fi';

  @visibleForTesting
  static String mountScript(String mount) => [
        'export LC_ALL=C',
        'M=${shQuote(mount)}',
        'F=${shQuote(_fstabPath(mount))}',
        _lock,
        r'if mountpoint -q -- "$M"; then echo "@@already"; exit 0; fi',
        "awk -v m=\"\$F\" '\$1 !~ /^#/ && NF >= 3 && \$2 == m { f=1 } END { exit !f }' /etc/fstab || { echo \"@@nofstab\"; exit 92; }",
        r'mount -v -- "$M" 2>&1; rc=$?; echo "@@rc $rc"; exit $rc',
      ].join('\n');

  // fuser (psmisc) takes no "--": it stops reading names there and checks
  // nothing (found in the lab, 1 Dec). $M always starts with "/"
  // (validMount), so it cannot be taken for an option.
  @visibleForTesting
  static String unmountScript(String mount) => [
        'export LC_ALL=C',
        'M=${shQuote(mount)}',
        _lock,
        r'if ! mountpoint -q -- "$M"; then echo "@@notmounted"; exit 0; fi',
        r'if command -v fuser >/dev/null 2>&1; then P=$(fuser -m "$M" 2>/dev/null); elif command -v lsof >/dev/null 2>&1; then P=$(lsof -t +f -- "$M" 2>/dev/null); else echo "@@nocheck"; exit 94; fi',
        r'P=$(echo $P)',
        r'if [ -n "$P" ]; then echo "@@inuse $P"; for p in $P; do ps -o comm= -p "$p" 2>/dev/null; done | sort -u | head -n 8 | sed "s/^/@@proc /"; exit 95; fi',
        r'umount -- "$M" 2>&1; rc=$?; echo "@@rc $rc"; exit $rc',
      ].join('\n');

  @visibleForTesting
  static String whyScript(String mount) => [
        'export LC_ALL=C SYSTEMD_COLORS=0',
        'M=${shQuote(mount)}',
        r'U=$(systemd-escape -p --suffix=mount -- "$M" 2>/dev/null)',
        r'echo "== $U (since this boot) =="',
        r'[ -n "$U" ] && journalctl -b --no-pager -o short-iso -n 60 -u "$U" 2>&1 | tail -n 60',
        r'echo "== USB and disk messages of the kernel (since this boot) =="',
        r"journalctl -k -b --no-pager -o short-iso 2>/dev/null | grep -iE 'usb|sd[a-z]|ntfs|i/o error|disconnect|reset|uas' | tail -n 60",
        r'echo "== boot =="',
        r'uptime -s 2>/dev/null',
        'true',
      ].join('\n');

  void _require(String mount) {
    if (!validMount(mount)) throw ArgumentError('HomeOps does not mount $mount');
  }

  /// What the server says about the drive at [mount] (no sudo).
  Future<DriveCheck> check(ServerConfig server, String mount) async {
    _require(mount);
    try {
      // Always on the owner's request: may ask to approve a new host key.
      final r = await _connections.of(server).run(probeScript(mount), interactive: true, timeout: const Duration(seconds: 20));
      return parseProbe(mount, r.stdout);
    } on ConnectionFailure catch (f) {
      return DriveCheck(mount: mount, state: DriveState.unknown, message: f.message);
    }
  }

  /// Mounts the drive at [mount] as the server's /etc/fstab describes it
  /// and checks that the expected disk is what got mounted.
  Future<DriveResult> mount(ServerConfig server, String mount) async {
    _require(mount);
    final before = await check(server, mount);
    DriveResult result;
    if (before.state == DriveState.mounted) {
      result = DriveResult(success: true, message: 'Already mounted. ${before.message}', check: before);
    } else if (!before.canMount) {
      result = DriveResult(success: false, message: before.message, check: before);
    } else {
      final conn = _connections.of(server);
      try {
        final r = await conn.run(mountScript(mount), privileged: true, interactive: true, timeout: const Duration(seconds: 90));
        final out = r.stdout.trim().isEmpty ? r.stderr.trim() : r.stdout.trim();
        if (out.contains('@@busy')) {
          result = DriveResult(success: false, message: 'Another mount or unmount is running on ${server.name}. Try again in a moment.', check: before, output: out);
        } else if (out.contains('@@nofstab')) {
          result = DriveResult(success: false, message: '$mount is no longer in /etc/fstab.', check: before, output: out);
        } else {
          final after = await check(server, mount);
          if (after.state == DriveState.mounted) {
            result = DriveResult(success: true, message: 'Mounted and checked: ${after.message}', check: after, output: out);
          } else if (after.state == DriveState.wrongDevice) {
            result = DriveResult(success: false, message: after.message, check: after, output: out);
          } else {
            result = DriveResult(success: false, message: explainMountError(out, usesSudo: conn.usesSudo), check: after, output: out);
          }
        }
      } on ConnectionFailure catch (f) {
        result = DriveResult(success: false, message: f.message, check: before);
      }
    }
    _activity.record(
      category: ActivityCategory.server,
      action: 'Mount drive',
      outcome: result.success ? ActivityOutcome.success : ActivityOutcome.failure,
      server: server,
      target: mount,
      message: result.message,
    );
    return result;
  }

  /// Unmounts [mount] after checking that no program and no container uses
  /// it (never forced).
  Future<DriveResult> unmount(ServerConfig server, String mount) async {
    _require(mount);
    DriveResult result;
    final users = await containersUsing(server, mount);
    final running = [for (final c in users) if (c.running) c.name];
    if (running.isNotEmpty) {
      result = DriveResult(success: false, message: 'Not unmounted: these containers use the drive: ${running.join(', ')}. Stop them first (Docker page).');
    } else {
      final conn = _connections.of(server);
      try {
        final r = await conn.run(unmountScript(mount), privileged: true, interactive: true, timeout: const Duration(seconds: 60));
        final out = r.stdout.trim().isEmpty ? r.stderr.trim() : r.stdout.trim();
        if (out.contains('@@busy')) {
          result = DriveResult(success: false, message: 'Another mount or unmount is running on ${server.name}. Try again in a moment.', output: out);
        } else if (out.contains('@@nocheck')) {
          result = DriveResult(success: false, message: 'Not unmounted: ${server.name} has neither fuser nor lsof, so HomeOps cannot check that nothing uses the drive.', output: out);
        } else if (out.contains('@@inuse')) {
          final procs = [for (final l in out.split('\n')) if (l.startsWith('@@proc ')) l.substring(7).trim()];
          result = DriveResult(success: false, message: 'Not unmounted: programs still use the drive${procs.isEmpty ? '' : ' (${procs.join(', ')})'}. Close them first.', output: out);
        } else {
          final after = await check(server, mount);
          result = after.isMounted
              ? DriveResult(success: false, message: 'Still mounted: ${_lastLines(out)}', check: after, output: out)
              : DriveResult(success: true, message: 'Unmounted. It is safe to unplug the drive now.', check: after, output: out);
        }
      } on ConnectionFailure catch (f) {
        result = DriveResult(success: false, message: f.message);
      }
    }
    _activity.record(
      category: ActivityCategory.server,
      action: 'Unmount drive',
      outcome: result.success ? ActivityOutcome.success : ActivityOutcome.failure,
      server: server,
      target: mount,
      message: result.message,
    );
    return result;
  }

  /// The system's own messages about the drive since the last boot: its
  /// mount unit, and the kernel's USB / disk lines (why it went away).
  Future<String> why(ServerConfig server, String mount) async {
    _require(mount);
    try {
      final r = await _connections.of(server).run(whyScript(mount), privileged: true, interactive: true, timeout: const Duration(seconds: 30));
      final t = r.stdout.trim();
      return t.isEmpty ? r.errorText : t;
    } on ConnectionFailure catch (f) {
      return f.message;
    }
  }

  /// Containers with a bind mount on the drive (read from Docker).
  Future<List<DriveContainer>> containersUsing(ServerConfig server, String mount) async {
    _require(mount);
    final conn = _connections.of(server);
    try {
      final r = await conn.run(
        "command -v docker >/dev/null 2>&1 || exit 0; docker ps -aq --no-trunc 2>/dev/null | xargs -r docker inspect --format '{{.Name}}|{{.State.Status}}|{{range .Mounts}}{{.Source}};{{end}}' 2>/dev/null; true",
        privileged: conn.dockerNeedsSudo && conn.usesSudo,
        interactive: true,
        timeout: const Duration(seconds: 30),
      );
      return parseContainers(mount, r.stdout);
    } on ConnectionFailure {
      return const [];
    }
  }

  @visibleForTesting
  static List<DriveContainer> parseContainers(String mount, String out) => [
        for (final l in out.split('\n'))
          if (l.split('|').length >= 3)
            if (l.split('|')[2].split(';').any((s) => s == mount || s.startsWith('$mount/')))
              DriveContainer(name: l.split('|')[0].replaceFirst('/', ''), status: l.split('|')[1]),
      ];

  /// Restarts the running containers named [names] (after a mount, so they
  /// see the drive again). Returns one line per container.
  Future<List<String>> restartContainers(ServerConfig server, List<String> names) async {
    final inv = await _docker.refresh(server, interactive: true);
    final out = <String>[];
    for (final n in names) {
      final c = inv.containers.where((x) => x.name == n).firstOrNull;
      if (c == null) {
        out.add('$n: not found');
        continue;
      }
      final r = await _docker.action(server, c, ContainerAction.restart);
      out.add(r.message);
    }
    return out;
  }

  static String _lastLines(String out) {
    final lines = [for (final l in out.split('\n')) if (l.trim().isNotEmpty && !l.startsWith('@@')) l.trim()];
    return lines.isEmpty ? 'no answer' : lines.skip(lines.length > 3 ? lines.length - 3 : 0).join(' ');
  }

  /// A plain reason for a failed mount. HomeOps never repairs a drive; it
  /// says what to do instead.
  @visibleForTesting
  static String explainMountError(String out, {required bool usesSudo}) {
    final t = out.toLowerCase();
    if (t.contains('unclean') || t.contains('hibernat') || t.contains('fast restart') || t.contains('dirty')) {
      return 'The drive was not closed properly (unplugged while in use, or Windows "fast startup"). HomeOps does not repair drives. '
          'Connect it to a Windows PC, open it once and use "Safely remove", then plug it back into the server and press Mount again.';
    }
    if (t.contains("can't find uuid") || t.contains('can\'t find label') || t.contains('special device') && t.contains('does not exist')) {
      return 'The server does not see the drive. Check that it is plugged in and has power, then check again.';
    }
    if (t.contains('unknown filesystem type') || t.contains('no such file or directory') && t.contains('mount.')) {
      return 'The server lacks the program for this kind of drive (for NTFS: ntfs-3g). Install it on the server, then press Mount again.';
    }
    if (t.contains('only root') || t.contains('permission denied') || t.contains('sudo:') || t.contains('a password is required')) {
      return usesSudo ? 'sudo refused the command. Check the sudo password in the server settings.' : 'Mounting needs root. Turn on sudo in this server\'s settings.';
    }
    if (t.contains('wrong fs type') || t.contains('bad superblock')) {
      return 'The drive could not be read as its type in /etc/fstab. HomeOps does not repair drives; check it on another computer.';
    }
    if (t.contains('busy')) return 'The mount point is busy. Try again in a moment.';
    return 'Not mounted. The server said: ${_lastLines(out)}';
  }
}
