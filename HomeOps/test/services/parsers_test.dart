import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/models/docker.dart';
import 'package:homeops/services/discovery/tailscale.dart';
import 'package:homeops/services/docker/docker_parsers.dart';
import 'package:homeops/services/monitoring/collector.dart';
import 'package:homeops/services/systemd/systemd_parsers.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

void main() {
  group('Monitoring collector (real lab output)', () {
    final s1 = RawSample.parse(fixture('lab_metrics_1.txt'), receivedAt: DateTime(2026, 11, 27, 12));
    final s2 = RawSample.parse(fixture('lab_metrics_2.txt'), receivedAt: DateTime(2026, 11, 27, 12, 0, 2));

    test('parses counters', () {
      // Expected values are read from the captured fixture itself so the
      // test stays valid when the fixtures are re-captured.
      final raw1 = fixture('lab_metrics_1.txt');
      final up = RegExp(r'@@uptime\n([0-9.]+)').firstMatch(raw1)!.group(1)!;
      expect(s1.uptime, closeTo(double.parse(up), 0.001));
      final load = RegExp(r'@@loadavg\n([0-9.]+) ([0-9.]+) ([0-9.]+)').firstMatch(raw1)!;
      expect(s1.load, [for (var i = 1; i <= 3; i++) double.parse(load.group(i)!)]);
      expect(s1.cpu.keys, contains('cpu'));
      expect(s1.cpu.length, 15); // aggregate + 14 threads
      expect(s1.mem['MemTotal'], 16083640 * 1024);
      expect(s1.net.keys, containsAll(['lo', 'eth0', 'docker0']));
      expect(s1.disk.keys, containsAll(['sda', 'sdd']));
      expect(s1.disk.keys.any((k) => k.startsWith('loop') || k.startsWith('ram')), isFalse);
      expect(s1.processCount, greaterThan(0));
    });

    test('df skips WSL internals and keeps root', () {
      final mounts = s1.df.map((d) => d.mount).toList();
      expect(mounts, contains('/'));
      expect(mounts.any((m) => m.startsWith('/usr/lib/wsl')), isFalse);
      expect(mounts, isNot(contains('/init')));
      expect(s1.df.first.mount, '/');
    });

    test('memory matches free -b reference', () {
      final ref = fixture('lab_reference.txt');
      final total = int.parse(RegExp(r'Mem:\s+(\d+)').firstMatch(ref)!.group(1)!);
      final m = MetricsCalculator.compute(null, s1);
      expect(m.memTotal, total);
      final dfTotal = int.parse(RegExp(r'/dev/sdd\s+(\d+)').firstMatch(ref)!.group(1)!);
      expect(m.primaryDisk!.total, dfTotal);
    });

    test('first sample has no rates; second computes CPU and network rates', () {
      final first = MetricsCalculator.compute(null, s1);
      expect(first.cpuPercent, isNull);
      expect(first.rxBps, isNull);
      final second = MetricsCalculator.compute(s1, s2);
      expect(second.cpuPercent, isNotNull);
      expect(second.cpuPercent, inInclusiveRange(0, 100));
      expect(second.perCorePercent.length, 14);
      expect(second.rxBps, isNotNull);
      expect(second.interfaces.first.name, 'eth0');
    });

    test('a reboot (uptime decreased) resets rates', () {
      final rebooted = RawSample.parse(fixture('lab_metrics_2.txt').replaceFirst(RegExp(r'@@uptime\n[0-9.]+'), '@@uptime\n5.00'));
      final m = MetricsCalculator.compute(s2, rebooted);
      expect(m.cpuPercent, isNull);
    });

    test('missing sensors produce no fabricated temperatures', () {
      final m = MetricsCalculator.compute(s1, s2);
      expect(m.temperatures, isEmpty);
      expect(m.cpuTemperature, isNull);
    });

    test('parses hwmon and thermal temperatures', () {
      const out = '@@homeops 1\n@@uptime\n100.00 1.00\n@@thermal\nx86_pkg_temp 47000\n@@hwmon\ncoretemp Package_id_0 52000\ncoretemp Core_0 49000\nnvme Composite 38850\n@@end\n';
      final s = RawSample.parse(out);
      expect(s.temps.length, 3);
      final m = MetricsCalculator.compute(null, s);
      expect(m.cpuTemperature, 52);
    });

    test('kernel without MemAvailable falls back like free', () {
      const out = '@@homeops 1\n@@meminfo\nMemTotal: 1000 kB\nMemFree: 100 kB\nBuffers: 50 kB\nCached: 200 kB\nSReclaimable: 50 kB\n@@end\n';
      final m = MetricsCalculator.compute(null, RawSample.parse(out));
      expect(m.memAvailable, 400 * 1024);
      expect(m.memUsed, 600 * 1024);
    });

    test('static info', () {
      final info = parseStaticInfo(fixture('lab_static.txt'));
      expect(info.hostname, 'homeops-lab');
      expect(info.osName, 'Ubuntu 24.04.5 LTS');
      expect(info.cpuModel, contains('Intel'));
      expect(info.cpuThreads, 14);
      expect(info.cpuCores, 7);
      expect(info.virtualization, 'wsl');
      expect(info.dockerAvailable, isTrue);
      expect(info.systemdAvailable, isTrue);
      expect(info.vendor, isNull, reason: 'empty DMI values must not be shown');
      expect(info.bootTime, isNotNull);
    });

    test('ip addr parsing skips link-local IPv6', () {
      final a = RawSample.parseIpAddr([
        '2: eth0    inet 192.168.1.20/24 brd 192.168.1.255 scope global eth0',
        '2: eth0    inet6 fe80::1/64 scope link',
        '5: tailscale0    inet 100.101.102.103/32 scope global tailscale0',
      ]);
      expect(a['eth0'], ['192.168.1.20/24']);
      expect(a['tailscale0'], ['100.101.102.103/32']);
    });

    test('removable USB drives are marked external', () {
      final disks = RawSample.parseDf(
        [
          'Filesystem Type 1-blocks Used Available Capacity Mounted on',
          '/dev/nvme0n1p2 ext4 500000000000 100000000000 400000000000 20% /',
          '/dev/sdb1 exfat 2000000000000 1000000000000 1000000000000 50% /mnt/external hdd',
        ],
        usb: {'sdb'},
      );
      expect(disks.length, 2);
      expect(disks[1].mount, '/mnt/external hdd');
      expect(disks[1].removable, isTrue);
      expect(disks[0].removable, isFalse);
    });
  });

  group('Docker parsers (real lab output)', () {
    test('docker ps', () {
      final list = DockerParsers.parsePs(fixture('lab_docker_ps.txt'));
      expect(list.length, 3);
      final web = list.firstWhere((c) => c.name == 'lab-web');
      expect(web.state, ContainerState.running);
      expect(web.health, 'healthy');
      expect(web.composeProject, 'homeops-lab');
      expect(web.ports, contains('8080'));
      expect(web.id.length, 64);
      expect(web.createdAt, isNotNull);
      final stopped = list.firstWhere((c) => c.name == 'lab-stopped');
      expect(stopped.state, ContainerState.created);
      expect(list.first.isRunning, isTrue, reason: 'running containers sort first');
    });

    test('docker inspect lines', () {
      final d = DockerParsers.parseInspectLines(fixture('lab_docker_inspect.txt'));
      expect(d.length, 3);
      final created = d.values.firstWhere((e) => e.state == ContainerState.created);
      expect(created.startedAt, isNull, reason: '0001-01-01 means never started');
      expect(d.values.where((e) => e.health == 'healthy').length, 1);
    });

    test('docker stats', () {
      final s = DockerParsers.parseStats(fixture('lab_docker_stats.txt'));
      expect(s.length, 2);
      final worker = s['f40b397fa3d570f543c2ea2e98466cfd653e033ab1998a3404fab0cbf90ca475']!;
      expect(worker.mem, 448 * 1024);
      expect(worker.limit, closeTo(15.34 * 1073741824, 1e7));
    });

    test('sizes', () {
      expect(DockerParsers.parseSize('512B'), 512);
      expect(DockerParsers.parseSize('1.5kB'), 1500);
      expect(DockerParsers.parseSize('94.5MiB'), (94.5 * 1048576).round());
      expect(DockerParsers.parseSize('nonsense'), isNull);
    });

    test('inspect masking hides environment values', () {
      final raw = fixture('lab_docker_inspect_full.json');
      expect(raw, contains('lab-secret-value'));
      final masked = DockerParsers.maskInspect(raw);
      expect(masked, isNot(contains('lab-secret-value')));
      expect(masked, contains('SECRET_TOKEN=••••••'));
    });

    test('error classification', () {
      expect(DockerParsers.classifyError('sh: 1: docker: not found', 127), DockerAvailability.notInstalled);
      expect(
        DockerParsers.classifyError('permission denied while trying to connect to the Docker daemon socket at unix:///var/run/docker.sock', 1),
        DockerAvailability.permissionDenied,
      );
      expect(DockerParsers.classifyError('Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?', 1),
          DockerAvailability.daemonDown);
    });
  });

  group('systemd parsers (real lab output)', () {
    test('units merged with unit files', () {
      final units = SystemdParsers.parseUnits(fixture('lab_systemctl.txt'));
      expect(units, isNotEmpty);
      final ssh = units.firstWhere((u) => u.name == 'ssh.service');
      expect(ssh.isActive, isTrue);
      final demo = units.firstWhere((u) => u.name == 'homeops-demo.service');
      expect(demo.unitFileState, 'disabled');
      expect(demo.isActive, isFalse);
      expect(units.any((u) => u.name.endsWith('@.service')), isFalse, reason: 'templates are not instances');
      // Failed units sort first.
      final firstNonFailed = units.indexWhere((u) => !u.isFailed);
      expect(units.take(firstNonFailed).every((u) => u.isFailed), isTrue);
    });

    test('show output', () {
      final m = SystemdParsers.parseShow('ActiveState=active\nSubState=running\nUnitFileState=enabled\n');
      expect(m['ActiveState'], 'active');
      expect(m['UnitFileState'], 'enabled');
    });

    test('permission errors', () {
      expect(SystemdParsers.isPermissionError('Failed to start x.service: Interactive authentication required.'), isTrue);
      expect(SystemdParsers.isPermissionError('Failed to start x.service: Unit x.service not found.'), isFalse);
      expect(SystemdParsers.isJournalRestricted('No journal files were opened due to insufficient permissions.'), isTrue);
    });
  });

  group('Tailscale parsers', () {
    test('tailscale status --json keeps Linux peers with stable ids', () {
      const json = '''
{"Self":{"HostName":"laptop"},"Peer":{
 "nodekey:abc":{"ID":"n1AbCd","PublicKey":"nodekey:abc","HostName":"homeserver","DNSName":"homeserver.tail1234.ts.net.","OS":"linux","TailscaleIPs":["100.64.0.10","fd7a:115c:a1e0::a"],"Online":true,"LastSeen":"2026-11-27T10:00:00Z"},
 "nodekey:def":{"ID":"n2EfGh","HostName":"phone","DNSName":"phone.tail1234.ts.net.","OS":"android","TailscaleIPs":["100.64.0.11"],"Online":true},
 "nodekey:ghi":{"ID":"n3IjKl","HostName":"c1","DNSName":"c1.tail1234.ts.net.","OS":"linux","TailscaleIPs":["100.64.0.12"],"Online":false}
}}''';
      final peers = TailscaleLocal.parseStatus(json);
      expect(peers.length, 2);
      final hs = peers.firstWhere((p) => p.name == 'homeserver');
      expect(hs.tailscaleNodeId, 'n1AbCd');
      expect(hs.tailscaleName, 'homeserver.tail1234.ts.net');
      expect(hs.addresses.first, '100.64.0.10');
      expect(peers.firstWhere((p) => p.name == 'c1').online, isFalse);
    });

    test('Tailscale API device list', () {
      const json = '''
{"devices":[
 {"id":"1234","nodeId":"nAbc","hostname":"homeserver2","name":"homeserver2.tail1234.ts.net","os":"linux","addresses":["100.64.0.20"],"connectedToControl":true,"lastSeen":"2026-11-27T10:00:00Z"},
 {"id":"5678","nodeId":"nDef","hostname":"iphone","name":"iphone.tail1234.ts.net","os":"iOS","addresses":["100.64.0.21"]}
]}''';
      final d = TailscaleApi.parseDevices(json);
      expect(d.length, 1);
      expect(d.first.tailscaleNodeId, 'nAbc');
      expect(d.first.online, isTrue);
    });
  });
}
