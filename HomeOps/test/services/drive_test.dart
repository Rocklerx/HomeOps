import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/services/storage/drive_service.dart';

/// 1.5.0: the Mount button reads the server's own /etc/fstab and never
/// mounts what is not there. Made-up answers of the read-only check.
void main() {
  const uuid = '0123456789ABCDEF';

  test('only plain mount points below a top folder, never system places', () {
    for (final ok in ['/mnt/hdd', '/media/usb', '/srv/data/disk1', '/mnt/My Drive']) {
      expect(DriveService.validMount(ok), isTrue, reason: ok);
    }
    for (final bad in ['/', '/boot', '/home', '/var', 'mnt/hdd', '/mnt/../etc', '/mnt/hdd/', '/proc/x', '/mnt//hdd', '/mnt/a\nb', '']) {
      expect(DriveService.validMount(bad), isFalse, reason: bad);
    }
  });

  test('scripts quote the mount point and never repair, format or force', () {
    for (final s in [DriveService.probeScript('/mnt/My Drive'), DriveService.mountScript('/mnt/My Drive'), DriveService.unmountScript('/mnt/My Drive')]) {
      expect(s, contains("M='/mnt/My Drive'"));
      for (final banned in ['ntfsfix', 'fsck', 'mkfs', 'umount -f', 'umount -l', 'mount -f', '--force', 'dd ']) {
        expect(s.contains(banned), isFalse, reason: banned);
      }
    }
    // fstab writes a space as \040.
    expect(DriveService.probeScript('/mnt/My Drive'), contains(r"F='/mnt/My\040Drive'"));
    expect(DriveService.mountScript('/mnt/hdd'), contains('mount -v -- "\$M"'));
    expect(DriveService.mountScript('/mnt/hdd'), contains('flock -n 9'));
    // fuser takes no "--" (with it, it checks nothing: found in the lab).
    expect(DriveService.unmountScript('/mnt/hdd'), contains(r'fuser -m "$M"'));
    expect(DriveService.unmountScript('/mnt/hdd'), isNot(contains('fuser -m --')));
  });

  String probe({bool fstab = true, String device = '/dev/sdb1', bool mounted = false, String? source, String? mountedUuid}) => [
        if (fstab) '@@fstab UUID=$uuid ntfs-3g defaults,nofail,x-systemd.device-timeout=10',
        '@@device ${fstab ? device : 'none'}',
        '@@mounted ${mounted ? 'yes' : 'no'}',
        if (mounted) '@@source SOURCE="${source ?? '/dev/sdb1'}" UUID="${mountedUuid ?? uuid}" FSTYPE="fuseblk"',
        mounted ? '@@df ${source ?? '/dev/sdb1'} 1000204886016 400081954406 600122931610 40% /mnt/hdd' : '@@df /dev/sda2 250000000000 50000000000 200000000000 20% /',
      ].join('\n');

  test('the states of a drive', () {
    final notMounted = DriveService.parseProbe('/mnt/hdd', probe());
    expect(notMounted.state, DriveState.notMounted);
    expect(notMounted.canMount, isTrue);
    expect(notMounted.entry!.uuid, uuid);
    expect(notMounted.entry!.options, contains('nofail'));
    expect(notMounted.device, '/dev/sdb1');

    final mounted = DriveService.parseProbe('/mnt/hdd', probe(mounted: true));
    expect(mounted.state, DriveState.mounted);
    expect(mounted.size, 1000204886016);
    expect(mounted.used, 400081954406);

    final missing = DriveService.parseProbe('/mnt/hdd', probe(device: 'missing'));
    expect(missing.state, DriveState.notDetected);
    expect(missing.canMount, isFalse);
    expect(missing.message, contains('plugged in'));

    final elsewhere = DriveService.parseProbe('/mnt/hdd', probe(mounted: true, source: '/dev/sdc1', mountedUuid: 'FFFF0000'));
    expect(elsewhere.state, DriveState.wrongDevice);
    expect(elsewhere.message, contains('leaves it alone'));

    final notListed = DriveService.parseProbe('/mnt/hdd', probe(fstab: false));
    expect(notListed.state, DriveState.notInFstab);
    expect(notListed.canMount, isFalse);

    // A source HomeOps cannot look up (a file, a label with spaces): the
    // mount itself decides.
    final unknown = DriveService.parseProbe('/mnt/hdd', probe(device: 'unknown'));
    expect(unknown.state, DriveState.notMounted);
  });

  test('mount errors in plain words, never "repair it"', () {
    expect(DriveService.explainMountError('The disk contains an unclean file system (0, 0).\nThe file system wasn\'t safely closed on Windows.', usesSudo: true), contains('Safely remove'));
    expect(DriveService.explainMountError('mount: /mnt/hdd: can\'t find UUID=0123.', usesSudo: true), contains('plugged in'));
    expect(DriveService.explainMountError('mount: /mnt/hdd: unknown filesystem type \'ntfs\'.', usesSudo: true), contains('ntfs-3g'));
    expect(DriveService.explainMountError('sudo: a password is required', usesSudo: true), contains('sudo password'));
    expect(DriveService.explainMountError('mount: only root can do that', usesSudo: false), contains('Turn on sudo'));
    for (final t in ['unclean', 'wrong fs type, bad option, bad superblock']) {
      expect(DriveService.explainMountError(t, usesSudo: true).toLowerCase(), isNot(contains('ntfsfix')));
    }
  });

  test('containers that keep data on the drive', () {
    const out = '/nextcloud|running|/mnt/hdd/nextcloud;/srv/config;\n/jellyfin|exited|/mnt/hdd2/media;\n/immich|running|/mnt/hdd;\n/other|running|/opt/x;';
    final c = DriveService.parseContainers('/mnt/hdd', out);
    expect(c.map((x) => x.name), ['nextcloud', 'immich']);
    expect(c.every((x) => x.running), isTrue);
  });
}
