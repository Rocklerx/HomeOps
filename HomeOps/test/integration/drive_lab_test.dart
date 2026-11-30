// The Mount button (1.5.0) against the local HomeOpsTestLab (see
// lab_test.dart). The test adds two lines to the LAB's /etc/fstab: a small
// image file (a stand-in for the external drive) and a drive with a UUID
// that is not plugged in; both are removed again at the end. Nothing here
// touches a real server.
@Tags(['lab'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/models/host_key.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/storage/drive_service.dart';

final String labHost = Platform.environment['HOMEOPS_LAB_HOST'] ?? '127.0.0.1';
final int labPort = int.tryParse(Platform.environment['HOMEOPS_LAB_PORT'] ?? '') ?? 2222;

bool _probeLab() {
  try {
    RawSynchronousSocket.connectSync(labHost, labPort).closeSync();
    return true;
  } catch (_) {
    return false;
  }
}

/// The lab's fstab is changed from outside (wsl.exe as root).
final bool _canControl = Platform.isWindows && labHost == '127.0.0.1';
final Object labSkip = !_probeLab() ? 'HomeOpsTestLab is not reachable at $labHost:$labPort' : (_canControl ? false : 'needs wsl.exe to prepare the lab');

/// Runs [command] as root in the lab. `--exec`: the script reaches `sh -c`
/// as one piece (with `--` wsl.exe hands it to the default shell first,
/// which splits a script of several lines).
Future<String> labRoot(String command) async {
  final r = await Process.run('wsl', ['-d', 'HomeOpsTestLab', '-u', 'root', '--exec', 'sh', '-c', command]);
  return '${r.stdout}${r.stderr}'.trim();
}

/// Starts [command] as root in the lab and keeps it running: wsl.exe stays
/// open, because WSL ends a session's background processes (even with
/// setsid) when its wsl.exe exits. Returns once the command printed
/// [ready]; kill the process to end it (that ends the lab side too).
Future<Process> labHold(String command, String ready) async {
  final p = await Process.start('wsl', ['-d', 'HomeOpsTestLab', '-u', 'root', '--exec', 'sh', '-c', command]);
  final seen = Completer<void>();
  final out = StringBuffer();
  p.stdout.transform(utf8.decoder).listen((t) {
    out.write(t);
    if (out.toString().contains(ready) && !seen.isCompleted) seen.complete();
  });
  p.stderr.drain<void>().ignore();
  await seen.future.timeout(const Duration(seconds: 20), onTimeout: () => throw StateError('the lab did not print "$ready": $out'));
  return p;
}

/// Ends a [labHold] process and anything it left behind.
Future<void> labRelease(Process p) async {
  p.kill();
  await labRoot("pkill -f '[s]leep 27' 2>/dev/null || true");
}

const mount = '/mnt/homeops-test';
const absent = '/mnt/homeops-absent';

const _setup = '''
mkdir -p $mount $absent
[ -f /var/tmp/homeops-test.img ] || { dd if=/dev/zero of=/var/tmp/homeops-test.img bs=1M count=8 status=none; mkfs.ext4 -q -F /var/tmp/homeops-test.img; }
umount $mount 2>/dev/null || true
sed -i '/homeops-test\\|homeops-absent/d' /etc/fstab
echo '/var/tmp/homeops-test.img $mount ext4 loop,nofail 0 0' >> /etc/fstab
echo 'UUID=00000000-0000-4000-8000-00000000abcd $absent ext4 nofail 0 0' >> /etc/fstab
echo ready
''';

// "[s]leep": the pattern must not match this script's own command line.
const _cleanup = '''
pkill -f '[s]leep 27' 2>/dev/null || true
umount $mount 2>/dev/null || true
sed -i '/homeops-test\\|homeops-absent/d' /etc/fstab
rm -f /var/tmp/homeops-test.img
rmdir $mount $absent 2>/dev/null || true
echo clean
''';

void main() {
  group('Mount button with HomeOpsTestLab', skip: labSkip, () {
    late AppServices s;
    late ServerConfig lab;

    setUpAll(() async {
      expect(await labRoot(_setup), endsWith('ready'));
    });
    tearDownAll(() async {
      await labRoot(_cleanup);
      expect(await labRoot("grep -c 'homeops-test\\|homeops-absent' /etc/fstab || true"), '0', reason: 'the lab\'s fstab is as before');
    });

    setUp(() async {
      s = AppServices.forTesting();
      s.connections.promptHandler = (_) async => HostKeyDecision.trust;
      lab = s.newServer(name: 'lab-drives', host: labHost, port: labPort, username: 'nopass', authMethod: AuthMethod.password, sudoMode: SudoMode.passwordless);
      s.saveServer(lab, isNew: true);
      await s.credentials.setServerPassword(lab.id, 'nopass-lab-pass');
    });
    tearDown(() => s.dispose());

    test('check, mount (and check it is that drive), refuse while in use, unmount', () async {
      final before = await s.drives.check(lab, mount);
      expect(before.state, DriveState.notMounted, reason: before.message);
      expect(before.entry!.options, contains('nofail'));

      final m = await s.drives.mount(lab, mount);
      expect(m.success, isTrue, reason: '${m.message}\n${m.output}');
      expect(m.check!.state, DriveState.mounted);
      expect(m.check!.size, greaterThan(0));
      expect(await labRoot('mountpoint -q $mount && echo yes'), 'yes');
      expect((await s.drives.mount(lab, mount)).message, startsWith('Already mounted'), reason: 'idempotent');

      // A program uses it (its working folder is on the drive): no unmount
      // (and nothing forced).
      final user = await labHold("cd $mount && echo inside && exec sleep 27", 'inside');
      final tools = await labRoot('command -v fuser || command -v lsof || true');
      try {
        final busy = await s.drives.unmount(lab, mount);
        expect(busy.success, isFalse);
        expect(busy.message, tools.isEmpty ? contains('neither fuser nor lsof') : contains('programs still use the drive'));
        expect(await labRoot('mountpoint -q $mount && echo yes'), 'yes');
      } finally {
        await labRelease(user);
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (tools.isNotEmpty) {
        final u = await s.drives.unmount(lab, mount);
        expect(u.success, isTrue, reason: '${u.message}\n${u.output}');
        expect((await s.drives.check(lab, mount)).state, DriveState.notMounted);
      }
      // Both runs are in the activity log.
      expect(s.activityRepo.list(limit: 50).where((e) => e.action == 'Mount drive' && e.target == mount), isNotEmpty);
    });

    test('a drive that is not plugged in is not mounted, and says so', () async {
      final c = await s.drives.check(lab, absent);
      expect(c.state, DriveState.notDetected, reason: c.message);
      final r = await s.drives.mount(lab, absent);
      expect(r.success, isFalse);
      expect(r.message, contains('plugged in'));
      expect(await labRoot('mountpoint -q $absent && echo yes || echo no'), 'no');
    });

    test('a mount point that is not in fstab is never mounted', () async {
      final r = await s.drives.mount(lab, '/mnt/homeops-nothing');
      expect(r.success, isFalse);
      expect(r.check!.state, DriveState.notInFstab);
    });

    test('one run at a time: a held lock answers "another mount is running"', () async {
      await labRoot('umount $mount 2>/dev/null || true');
      // Another run holds the lock (as HomeOps on a second device would).
      final other = await labHold("flock /run/lock/homeops-mount.lock sh -c 'echo locked; exec sleep 27'", 'locked');
      final DriveResult r;
      try {
        r = await s.drives.mount(lab, mount);
      } finally {
        await labRelease(other);
      }
      expect(r.success, isFalse, reason: r.message);
      expect(r.message, contains('Another mount or unmount is running'));
      expect(await labRoot('mountpoint -q $mount && echo yes || echo no'), 'no', reason: 'nothing was mounted while the lock was held');
      // Free again: the next run mounts.
      final again = await s.drives.mount(lab, mount);
      expect(again.success, isTrue, reason: '${again.message}\n${again.output}');
      await labRoot('umount $mount 2>/dev/null || true');
    });

    test('"why": the mount unit and the kernel\'s disk messages', () async {
      final t = await s.drives.why(lab, mount);
      expect(t, contains('mnt-homeops\\x2dtest.mount'));
      expect(t, contains('USB and disk messages'));
    });
  });
}
