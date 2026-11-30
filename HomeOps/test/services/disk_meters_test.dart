import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/models/metrics.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/monitoring/collector.dart';
import 'package:homeops/services/monitoring/disk_meters.dart';

final _now = DateTime(2026, 11, 28, 12);

ServerConfig _server({List<DiskMeter>? meters}) => ServerConfig(
      id: 's2',
      name: 'storage',
      host: '192.168.1.11',
      username: 'admin',
      diskMeters: meters,
      createdAt: _now,
      updatedAt: _now,
    );

const _root = DiskUsage(device: '/dev/nvme0n1p2', mount: '/', fsType: 'ext4', total: 500, used: 100, available: 400);
const _usb = DiskUsage(device: '/dev/sdb1', mount: '/mnt/usb', fsType: 'ext4', total: 4000, used: 3000, available: 1000, removable: true);

ServerMetrics _metrics(List<DiskUsage> disks) => ServerMetrics(timestamp: _now, disks: disks);

void main() {
  test('a bind mount of a disk is kept as another mount point of that disk', () {
    final disks = RawSample.parseDf(
      [
        'Filesystem Type 1-blocks Used Available Capacity Mounted on',
        '/dev/nvme0n1p2 ext4 500000000000 100000000000 400000000000 20% /',
        '/dev/sdb1 ext4 4000000000000 3000000000000 1000000000000 75% /srv/archive',
        '/dev/sdb1 ext4 4000000000000 3000000000000 1000000000000 75% /mnt/usb',
      ],
      usb: {'sdb'},
    );
    expect(disks.length, 2);
    expect(disks[1].mount, '/srv/archive');
    expect(disks[1].aliases, ['/mnt/usb']);
    expect(disks[1].mountedAt('/mnt/usb'), isTrue);
    // The alias survives the cache (JSON) round trip.
    expect(DiskUsage.fromJson(disks[1].toJson()).aliases, ['/mnt/usb']);
  });

  test('automatic: a mounted USB drive gets a meter called External HDD, the system disk never', () {
    final views = diskMetersFor(_server(), _metrics([_root, _usb]));
    expect(views.length, 1);
    expect(views.single.label, 'External HDD');
    expect(views.single.shortLabel, 'EXT HDD');
    expect(views.single.connected, isTrue);
    expect(views.single.usage!.percent, 75);
    expect(diskMetersFor(_server(), _metrics([_root])), isEmpty);
  });

  test('a configured drive that is not mounted says not connected, never 0 %', () {
    final s = _server(meters: const [DiskMeter(mount: '/mnt/usb', label: 'Backup drive')]);
    final unplugged = diskMetersFor(s, _metrics([_root]));
    expect(unplugged.single.connected, isFalse);
    expect(unplugged.single.measured, isTrue, reason: 'disks were reported, the drive is just not among them');
    expect(unplugged.single.usage, isNull);
    expect(unplugged.single.label, 'Backup drive');

    // No data at all: unknown, not "not connected".
    final unknown = diskMetersFor(s, null);
    expect(unknown.single.measured, isFalse);

    // Found through a bind mount as well.
    final bind = DiskUsage(device: '/dev/sdb1', mount: '/srv/archive', fsType: 'ext4', total: 10, used: 5, available: 5, aliases: const ['/mnt/usb']);
    expect(diskMetersFor(s, _metrics([_root, bind])).single.connected, isTrue);
  });

  test('USB drives seen once are remembered, so an unplugged drive keeps its meter', () {
    expect(metersToRemember(_server(), _metrics([_root])), isNull);
    final learned = metersToRemember(_server(), _metrics([_root, _usb]));
    expect(learned, [const DiskMeter(mount: '/mnt/usb', label: 'External HDD')]);
    // Once configured (also: the user removed every meter), nothing is learned.
    expect(metersToRemember(_server(meters: const []), _metrics([_root, _usb])), isNull);
  });

  test('disk meters are stored with the server; null means automatic', () {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final repo = ServerRepository(db);
    repo.upsert(_server(meters: const [DiskMeter(mount: '/mnt/usb', label: 'External HDD')]));
    expect(repo.get('s2')!.diskMeters, [const DiskMeter(mount: '/mnt/usb', label: 'External HDD')]);
    repo.upsert(repo.get('s2')!.copyWith(automaticDiskMeters: true));
    expect(repo.get('s2')!.diskMeters, isNull);
    repo.upsert(repo.get('s2')!.copyWith(diskMeters: const []));
    expect(repo.get('s2')!.diskMeters, isEmpty);
    // Bad stored values are ignored instead of breaking the server.
    expect(DiskMeter.fromJson({'mount': 'relative/path'}), isNull);
    expect(DiskMeter.fromJson('nonsense'), isNull);
  });
}
