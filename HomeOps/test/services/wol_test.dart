import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/wol/wol.dart';
import 'package:homeops/services/wol/wol_service.dart';

String hex(List<int> b) => b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

ServerConfig srv(String id, {String? lan, String? brd, List<String> relays = const [], String? mac}) => ServerConfig(
      id: id,
      name: id,
      host: '$id.lan',
      username: 'admin',
      wolLanId: lan,
      wolBroadcast: brd,
      wolRelayIds: relays,
      wolMac: mac,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void main() {
  group('MAC addresses and the magic packet', () {
    test('normalises common spellings', () {
      expect(Wol.normalizeMac('3C-7C-3F-12-AB-CD'), '3c:7c:3f:12:ab:cd');
      expect(Wol.normalizeMac('3c7c.3f12.abcd'), '3c:7c:3f:12:ab:cd');
      expect(Wol.normalizeMac(' 3c:7c:3f:12:ab:cd '), '3c:7c:3f:12:ab:cd');
      expect(Wol.normalizeMac('3c7c3f12abcd'), '3c:7c:3f:12:ab:cd');
    });
    test('rejects invalid, empty, broadcast and multicast addresses', () {
      for (final bad in [null, '', 'zz:zz:zz:zz:zz:zz', '3c:7c:3f:12:ab', '00:00:00:00:00:00', 'ff:ff:ff:ff:ff:ff', '01:00:5e:00:00:01']) {
        expect(Wol.normalizeMac(bad), isNull, reason: '$bad');
      }
    });
    test('magic packet is 6 x FF followed by the MAC 16 times', () {
      final p = Wol.magicPacket('3c:7c:3f:12:ab:cd');
      expect(p.length, 102);
      expect(hex(p.sublist(0, 6)), 'ffffffffffff');
      for (var r = 0; r < 16; r++) {
        expect(hex(p.sublist(6 + r * 6, 12 + r * 6)), '3c7c3f12abcd');
      }
      expect(() => Wol.magicPacket('nope'), throwsArgumentError);
    });
  });

  group('network facts', () {
    test('broadcast address from CIDR', () {
      expect(Wol.broadcastFor('192.168.1.10/24'), '192.168.1.255');
      expect(Wol.broadcastFor('10.0.0.5/8'), '10.255.255.255');
      expect(Wol.broadcastFor('172.16.5.4/20'), '172.16.15.255');
      expect(Wol.broadcastFor('192.168.1.10/32'), isNull);
      expect(Wol.broadcastFor('banana'), isNull);
    });

    test('probe output: a card in a bridge, Wi-Fi ignored, router identifies the network', () {
      final p = Wol.parseProbe('''
dev=br0
gw=192.168.1.1
inet=192.168.1.20/24
brd=192.168.1.255
gwmac=AA:BB:CC:00:11:22
phys=enp3s0|3c:7c:3f:12:ab:cd|up|0|br0|enabled
phys=wlp2s0|a2:aa:aa:aa:aa:aa|down|1||disabled
tool=python3
tool=ethtool
tool=rm
''');
      expect(p.defaultInterface, 'br0');
      expect(p.card!.name, 'enp3s0');
      expect(p.card!.mac, '3c:7c:3f:12:ab:cd');
      expect(p.card!.wireless, isFalse);
      expect(p.broadcast, '192.168.1.255');
      expect(p.gatewayMac, 'aa:bb:cc:00:11:22');
      expect(p.tools, ['python3', 'ethtool']);
    });

    test('probe output without brd: broadcast is computed', () {
      final p = Wol.parseProbe('dev=eth0\ninet=10.0.0.5/24\nphys=eth0|3c:7c:3f:12:ab:ce|up|0||\n');
      expect(p.broadcast, '10.0.0.255');
      expect(p.card!.name, 'eth0');
      expect(p.card!.wakeup, isNull);
    });

    test('ethtool Wake-on line and armed state', () {
      expect(Wol.parseEthtoolWakeOn('\tSupports Wake-on: pumbg\n\tWake-on: g\n'), 'g');
      expect(Wol.parseEthtoolWakeOn('no such line'), isNull);
      expect(Wol.isArmed('g'), isTrue);
      expect(Wol.isArmed('d'), isFalse);
      expect(Wol.isArmed('enabled'), isTrue);
      expect(Wol.isArmed('disabled'), isFalse);
      expect(Wol.isArmed(null), isNull);
    });
  });

  group('relay commands', () {
    test('python3 command carries only validated values', () {
      final c = Wol.relayCommand(tool: 'python3', mac: '3C:7C:3F:12:AB:CD', targets: ['192.168.1.255', '255.255.255.255']);
      expect(c, startsWith("python3 -c '"));
      expect(c, endsWith(' 3c7c3f12abcd 9 192.168.1.255 255.255.255.255'));
    });
    test('injection attempts are dropped or refused', () {
      expect(
        Wol.relayCommand(tool: 'python3', mac: '3c:7c:3f:12:ab:cd', targets: ['1.2.3.4; reboot', '192.168.1.255']),
        endsWith(' 3c7c3f12abcd 9 192.168.1.255'),
      );
      expect(() => Wol.relayCommand(tool: 'python3', mac: '3c:7c:3f:12:ab:cd', targets: ['\$(reboot)']), throwsArgumentError);
      expect(() => Wol.relayCommand(tool: 'python3', mac: "'; reboot; '", targets: ['192.168.1.255']), throwsArgumentError);
      expect(
        () => Wol.relayCommand(tool: 'etherwake', mac: '3c:7c:3f:12:ab:cd', targets: const [], relayInterface: 'eth0;reboot'),
        throwsArgumentError,
      );
      expect(() => Wol.relayCommand(tool: 'sh', mac: '3c:7c:3f:12:ab:cd', targets: ['192.168.1.255']), throwsArgumentError);
    });
    test('root tools need an interface; wakeonlan sends to each address', () {
      expect(Wol.relayCommand(tool: 'etherwake', mac: '3c:7c:3f:12:ab:cd', targets: const [], relayInterface: 'enp3s0'),
          'etherwake -i enp3s0 3c:7c:3f:12:ab:cd');
      expect(Wol.relayCommand(tool: 'busybox', mac: '3c:7c:3f:12:ab:cd', targets: const [], relayInterface: 'eth0'),
          'busybox ether-wake -i eth0 3c:7c:3f:12:ab:cd');
      expect(Wol.relayCommand(tool: 'wakeonlan', mac: '3c:7c:3f:12:ab:cd', targets: ['192.168.1.255'], port: 7),
          'wakeonlan -i 192.168.1.255 -p 7 3c:7c:3f:12:ab:cd');
    });
    test('tool choice prefers tools that need no root', () {
      expect(Wol.pickTool(['ethtool', 'etherwake'], canRoot: false), isNull);
      expect(Wol.pickTool(['ethtool', 'etherwake'], canRoot: true), 'etherwake');
      expect(Wol.pickTool(['wakeonlan', 'python3'], canRoot: true), 'python3');
    });
  });

  group('which servers relay', () {
    final home = srv('homeserver', lan: 'aa:bb:cc:00:11:22', brd: '192.168.1.255');
    final home2 = srv('homeserver2', lan: 'aa:bb:cc:00:11:22', brd: '192.168.1.255');
    final c1 = srv('c1', lan: 'de:ad:be:ef:00:01', brd: '192.168.1.255');
    test('servers behind the same router relay for each other (same subnet elsewhere is ignored)', () {
      expect(Wol.relaysFor(home, [home, home2, c1]).map((s) => s.id), ['homeserver2']);
      expect(Wol.relaysFor(home2, [home, home2, c1]).map((s) => s.id), ['homeserver']);
      expect(Wol.relaysFor(c1, [home, home2, c1]), isEmpty);
    });
    test('chosen relays win over automatic choice', () {
      final t = srv('x', lan: 'aa:bb:cc:00:11:22', relays: ['c1']);
      expect(Wol.relaysFor(t, [home, home2, c1, t]).map((s) => s.id), ['c1']);
    });
    test('without router information the broadcast address decides', () {
      final a = srv('a', brd: '10.0.0.255');
      final b = srv('b', brd: '10.0.0.255');
      expect(Wol.relaysFor(a, [a, b]).map((s) => s.id), ['b']);
    });
  });

  group('WolService.wake', () {
    test('sends from the device, then waits until SSH answers', () async {
      final s = AppServices.forTesting();
      addTearDown(s.dispose);
      final target = srv('t1', mac: '3c:7c:3f:12:ab:cd', brd: '192.168.50.255');
      s.servers.upsert(target);
      final sent = <(String, int, String)>[];
      var probes = 0;
      final wol = WolService(
        connections: s.connections,
        servers: s.servers,
        activity: s.activity,
        refreshNow: (_) {},
        udpSend: (data, addresses, port) async {
          for (final a in addresses) {
            sent.add((a, port, hex(data)));
          }
          return addresses.length;
        },
        portProbe: (host, port, timeout) async => ++probes >= 2,
        pollInterval: const Duration(milliseconds: 10),
        waitTimeout: const Duration(seconds: 5),
      );
      final events = await wol.wake(target).toList();
      expect(sent.map((e) => e.$1), ['192.168.50.255', '255.255.255.255']);
      expect(sent.every((e) => e.$2 == 9 && e.$3 == hex(Wol.magicPacket('3c:7c:3f:12:ab:cd'))), isTrue);
      expect(events.map((e) => e.step),
          [WakeStep.sent, WakeStep.skipped, WakeStep.waiting, WakeStep.online]);
      expect(s.activity.list().map((e) => e.action), containsAll(['Wake-on-LAN sent', 'Server woke up']));
      wol.dispose();
    });

    test('without a MAC address nothing is sent and the user is told why', () async {
      final s = AppServices.forTesting();
      addTearDown(s.dispose);
      var sends = 0;
      final wol = WolService(
        connections: s.connections,
        servers: s.servers,
        activity: s.activity,
        refreshNow: (_) {},
        udpSend: (d, a, p) async => ++sends,
        portProbe: (h, p, t) async => false,
      );
      final events = await wol.wake(srv('t2')).toList();
      expect(sends, 0);
      expect(events.single.step, WakeStep.failed);
      expect(events.single.message, contains('MAC'));
    });

    test('times out with advice when the server never answers', () async {
      final s = AppServices.forTesting();
      addTearDown(s.dispose);
      final wol = WolService(
        connections: s.connections,
        servers: s.servers,
        activity: s.activity,
        refreshNow: (_) {},
        udpSend: (d, a, p) async => a.length,
        portProbe: (h, p, t) async => false,
        pollInterval: const Duration(milliseconds: 10),
        waitTimeout: const Duration(milliseconds: 80),
      );
      final events = await wol.wake(srv('t3', mac: '3c:7c:3f:12:ab:cf')).toList();
      expect(events.last.step, WakeStep.timeout);
      expect(events.last.message, contains('BIOS'));
    });
  });

  test('sendUdpBroadcast delivers the packet (loopback only)', () async {
    final rx = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(rx.close);
    final got = Completer<Uint8List>();
    rx.listen((e) {
      if (e == RawSocketEvent.read) {
        final d = rx.receive();
        if (d != null && !got.isCompleted) got.complete(d.data);
      }
    });
    final packet = Wol.magicPacket('3c:7c:3f:12:ab:cd');
    final n = await sendUdpBroadcast(packet, ['127.0.0.1', 'not-an-ip'], rx.port);
    expect(n, 1);
    expect(hex(await got.future.timeout(const Duration(seconds: 5))), hex(packet));
  });
}
