// Wake-on-LAN against the local HomeOpsTestLab (see lab_test.dart). Nothing
// here sends to a real network: the relay test sends to the lab's own
// loopback address, and the full wake test replaces the device's UDP sender
// with a recorder.
@Tags(['lab'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/models/host_key.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/wol/wol.dart';
import 'package:homeops/services/wol/wol_service.dart';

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

final Object labSkip = _probeLab() ? false : 'HomeOpsTestLab is not reachable at $labHost:$labPort';

String hex(List<int> b) => b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('Wake-on-LAN with HomeOpsTestLab', skip: labSkip, () {
    late AppServices s;
    late ServerConfig lab;
    setUp(() async {
      s = AppServices.forTesting();
      s.connections.promptHandler = (_) async => HostKeyDecision.trust;
      lab = s.newServer(name: 'lab-relay', host: labHost, port: labPort, username: 'homeops', authMethod: AuthMethod.password);
      s.saveServer(lab, isNew: true);
      await s.credentials.setServerPassword(lab.id, 'homeops-lab-pass');
    });
    tearDown(() => s.dispose());

    test('detects the network card, network and sending tools of a server', () async {
      final d = await s.wol.detect(lab, interactive: true);
      final conn = s.connections.of(lab);
      final realMac = (await conn.run(r'cat /sys/class/net/$(ip route show default | awk "{print \$5; exit}")/address')).stdout.trim();
      expect(d.wolMac, Wol.normalizeMac(realMac));
      expect(Wol.isIPv4(d.wolBroadcast), isTrue, reason: '${d.wolBroadcast}');
      expect(d.wolInterface, isNotNull);
      expect(d.wolLanId, isNotNull, reason: 'router MAC identifies the network');
      expect(d.wolTools, contains('python3'));
      expect(d.wolCheckedAt, isNotNull);
      expect(s.servers.get(lab.id)!.wolMac, d.wolMac, reason: 'stored');
    });

    test('a relay sends a correct magic packet (python3, to the lab\'s own loopback)', () async {
      final conn = s.connections.of(lab);
      await conn.ensure(interactive: true); // approves the lab's host key
      const listen = r'''timeout 15 python3 -c 'import socket;s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.bind(("127.0.0.1",40009));print(s.recvfrom(256)[0].hex())' ''';
      final received = conn.run(listen, timeout: const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(seconds: 1));
      final cmd = Wol.relayCommand(tool: 'python3', mac: '3c:7c:3f:12:ab:cd', targets: ['127.0.0.1'], port: 40009);
      final r = await conn.run(cmd);
      expect(r.ok, isTrue, reason: r.errorText);
      expect(r.stdout, contains('sent 1'));
      expect((await received).stdout.trim(), hex(Wol.magicPacket('3c:7c:3f:12:ab:cd')));
    });

    test('waking a sleeping server through another server on the same network', () async {
      final relay = await s.wol.detect(lab, interactive: true);
      // The "sleeping" server: same network as the lab, answers on the lab's
      // SSH port (so it counts as awake right away).
      final target = s.newServer(name: 'sleeper', host: labHost, port: labPort, username: 'homeops', authMethod: AuthMethod.password)
          .copyWith(wolMac: '3c:7c:3f:12:ab:cd', wolBroadcast: relay.wolBroadcast, wolLanId: relay.wolLanId);
      s.saveServer(target, isNew: true);
      final deviceSends = <String>[];
      final wol = WolService(
        connections: s.connections,
        servers: s.servers,
        activity: s.activity,
        refreshNow: (_) {},
        udpSend: (Uint8List d, List<String> a, int p) async {
          deviceSends.addAll(a);
          return a.length;
        },
        pollInterval: const Duration(milliseconds: 200),
        waitTimeout: const Duration(seconds: 20),
      );
      final events = await wol.wake(target).toList();
      wol.dispose();
      expect(deviceSends, isNotEmpty);
      expect(events.map((e) => e.message).join('\n'), contains('Sent through lab-relay (python3)'));
      expect(events.last.step, WakeStep.online, reason: events.map((e) => e.message).join('\n'));
    });
  });
}
