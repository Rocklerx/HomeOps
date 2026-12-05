import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../webapp/web_site.dart';

import '../../webapp/relay_socket.dart';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../../core/app_log.dart';
import '../../data/repositories.dart';
import '../../models/activity.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../ssh/connection_manager.dart';
import '../activity_log.dart';
import 'wol.dart';

enum WakeStep { sent, skipped, failed, waiting, online, timeout }

/// One line of progress while waking a server.
class WakeEvent {
  const WakeEvent(this.step, this.message);
  final WakeStep step;
  final String message;
  bool get isError => step == WakeStep.failed || step == WakeStep.timeout;
}

typedef UdpSend = Future<int> Function(Uint8List data, List<String> addresses, int port);
typedef PortProbe = Future<bool> Function(String host, int port, Duration timeout);

/// Wake-on-LAN: learns each server's network card and network while it is
/// online, and wakes a sleeping server by sending the magic packet from this
/// device and through other servers on the same network (over SSH, with
/// tools already on those servers).
class WolService {
  WolService({
    required ConnectionManager connections,
    required ServerRepository servers,
    required ActivityLog activity,
    required void Function(String serverId) refreshNow,
    UdpSend? udpSend,
    PortProbe? portProbe,
    this.waitTimeout = const Duration(minutes: 3),
    this.pollInterval = const Duration(seconds: 5),
  })  : _connections = connections,
        _servers = servers,
        _activity = activity,
        _refreshNow = refreshNow,
        _udpSend = udpSend ?? sendUdpBroadcast,
        _portProbe = portProbe ?? isPortOpen;

  final ConnectionManager _connections;
  final ServerRepository _servers;
  final ActivityLog _activity;
  final void Function(String serverId) _refreshNow;
  final UdpSend _udpSend;
  final PortProbe _portProbe;
  final Duration waitTimeout;
  final Duration pollInterval;

  final Set<String> _autoChecked = {};
  StreamSubscription<String>? _sub;

  /// Starts learning Wake-on-LAN details whenever a server connects.
  void start() {
    _sub ??= _connections.changes.listen(_onConnectionChange);
  }

  void _onConnectionChange(String serverId) {
    if (_connections.info(serverId).status != ConnectionStatus.connected) return;
    if (!_autoChecked.add(serverId)) return;
    final s = _servers.get(serverId);
    if (s == null) return;
    final fresh = s.wolMac != null &&
        s.wolCheckedAt != null &&
        DateTime.now().difference(s.wolCheckedAt!) < const Duration(days: 7);
    if (fresh) return;
    unawaited(detect(s).then((_) {}, onError: (Object e) => log.w('wol', 'detection failed on ${s.name}', e)));
  }

  /// Reads the network card, network and available tools of [server] (which
  /// must be reachable) and stores them. Values the user entered by hand
  /// ([ServerConfig.wolManual]) are kept.
  Future<ServerConfig> detect(ServerConfig server, {bool interactive = false}) async {
    final conn = _connections.of(server);
    final r = await conn.run(Wol.probeScript, interactive: interactive, timeout: const Duration(seconds: 20));
    final probe = Wol.parseProbe(r.stdout);
    final card = probe.card;
    var armed = card?.wakeup;
    final canRoot = server.username == 'root' || conn.usesSudo;
    if (card != null && !card.wireless && probe.tools.contains('ethtool') && canRoot) {
      try {
        final e = await conn.run('ethtool ${card.name}', privileged: true, timeout: const Duration(seconds: 15));
        armed = Wol.parseEthtoolWakeOn(e.stdout) ?? armed;
      } catch (e) {
        log.d('wol', 'ethtool failed on ${server.name}: $e');
      }
    }
    final current = _servers.get(server.id) ?? server;
    final manual = current.wolManual;
    final updated = current.copyWith(
      wolMac: manual ? null : card?.mac,
      wolBroadcast: manual ? null : probe.broadcast,
      wolInterface: card?.name,
      wolLanId: probe.gatewayMac,
      wolTools: probe.tools,
      wolArmed: armed,
      wolWireless: card?.wireless ?? false,
      wolCheckedAt: DateTime.now(),
    );
    _servers.upsert(updated);
    _connections.of(updated);
    log.i('wol', '${server.name}: card ${card?.name} ${updated.wolMac}, broadcast ${updated.wolBroadcast}, '
        'tools ${probe.tools.join(',')}, armed ${updated.wolArmed}');
    return updated;
  }

  /// Wakes [target] and reports progress until it answers or [waitTimeout]
  /// passes.
  Stream<WakeEvent> wake(ServerConfig target) async* {
    final mac = Wol.normalizeMac(target.wolMac);
    if (mac == null) {
      yield WakeEvent(
        WakeStep.failed,
        'The network card address (MAC) of ${target.name} is not known yet. HomeOps reads it by itself while '
        'the server is on; you can also enter it in Wake-on-LAN settings.',
      );
      return;
    }
    final targets = Wol.targetsFor(target);
    final sentVia = <String>[];

    try {
      final n = await _udpSend(Wol.magicPacket(mac), targets, target.wolPort);
      if (n > 0) {
        sentVia.add('this device');
        yield WakeEvent(WakeStep.sent, 'Sent from this device (reaches ${target.name} when you are on its network).');
      } else {
        yield const WakeEvent(WakeStep.failed, 'Could not send from this device.');
      }
    } catch (e) {
      yield WakeEvent(WakeStep.failed, 'Could not send from this device: $e');
    }

    final relays = Wol.relaysFor(target, _servers.all());
    if (relays.isEmpty) {
      yield WakeEvent(
        WakeStep.skipped,
        'No other server on ${target.name}\'s network is known, so none could pass the signal on. '
        '(HomeOps learns this automatically once both servers have been online.)',
      );
    }
    for (final relay in relays) {
      final e = await _sendVia(relay, target, mac);
      if (e.step == WakeStep.sent) sentVia.add(relay.name);
      yield e;
    }

    _activity.record(
      category: ActivityCategory.server,
      action: 'Wake-on-LAN sent',
      outcome: sentVia.isEmpty ? ActivityOutcome.failure : ActivityOutcome.info,
      server: target,
      target: mac,
      message: sentVia.isEmpty ? 'Could not send the magic packet' : 'Sent via ${sentVia.join(', ')}',
    );
    if (sentVia.isEmpty) return;

    yield WakeEvent(WakeStep.waiting, 'Waiting for ${target.name} to start (up to ${waitTimeout.inMinutes} min)…');
    final started = DateTime.now();
    while (DateTime.now().difference(started) < waitTimeout) {
      if (await _isUp(target)) {
        final secs = DateTime.now().difference(started).inSeconds;
        _refreshNow(target.id);
        _activity.record(
          category: ActivityCategory.server,
          action: 'Server woke up',
          outcome: ActivityOutcome.success,
          server: target,
          message: 'SSH answered $secs s after the magic packet',
        );
        yield WakeEvent(WakeStep.online, '${target.name} is on (SSH answered after $secs s).');
        return;
      }
      await Future<void>.delayed(pollInterval);
    }
    yield WakeEvent(
      WakeStep.timeout,
      '${target.name} did not answer within ${waitTimeout.inMinutes} minutes. Check that Wake-on-LAN is on in its '
      'BIOS and that it is connected by cable.',
    );
  }

  Future<bool> _isUp(ServerConfig s) async {
    for (final a in s.candidateAddresses) {
      if (await _portProbe(a, s.port, const Duration(seconds: 3))) return true;
    }
    return false;
  }

  Future<WakeEvent> _sendVia(ServerConfig relay, ServerConfig target, String mac) async {
    try {
      var r = relay;
      if (r.wolTools.isEmpty || r.wolCheckedAt == null || r.wolInterface == null) {
        r = await detect(relay, interactive: true);
      }
      final conn = _connections.of(r);
      final canRoot = r.username == 'root' || conn.usesSudo;
      final tool = Wol.pickTool(r.wolTools, canRoot: canRoot);
      if (tool == null) {
        return WakeEvent(
          WakeStep.failed,
          '${r.name} has no tool to send the signal. Install one there, for example: sudo apt install wakeonlan',
        );
      }
      final cmd = Wol.relayCommand(
        tool: tool,
        mac: mac,
        targets: Wol.targetsFor(target),
        port: target.wolPort,
        relayInterface: r.wolInterface,
      );
      final res = await conn.run(
        cmd,
        privileged: Wol.needsRoot(tool) && r.username != 'root',
        interactive: true,
        timeout: const Duration(seconds: 20),
      );
      if (res.ok) return WakeEvent(WakeStep.sent, 'Sent through ${r.name} ($tool).');
      return WakeEvent(WakeStep.failed, 'Sending through ${r.name} failed: ${res.errorText}');
    } on ConnectionFailure catch (f) {
      return WakeEvent(WakeStep.failed, '${relay.name} could not be reached: ${f.message}');
    } catch (e) {
      return WakeEvent(WakeStep.failed, 'Sending through ${relay.name} failed: $e');
    }
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
  }
}

/// Sends [data] as UDP broadcast datagrams. Returns how many were sent
/// (none in HomeOps Web: a browser sends no UDP, a relay server does).
Future<int> sendUdpBroadcast(Uint8List data, List<String> addresses, int port) async {
  if (kIsWeb) return 0;
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  try {
    socket.broadcastEnabled = true;
    var n = 0;
    for (final a in addresses) {
      final addr = InternetAddress.tryParse(a);
      if (addr == null || addr.type != InternetAddressType.IPv4) continue;
      try {
        if (socket.send(data, addr, port) > 0) n++;
      } catch (e) {
        log.d('wol', 'UDP send to $a failed: $e');
      }
    }
    return n;
  } finally {
    socket.close();
  }
}

/// Whether a TCP connection to [host]:[port] succeeds within [timeout]
/// (HomeOps Web: through the website's relay, as SSH does).
Future<bool> isPortOpen(String host, int port, Duration timeout) async {
  final site = WebSite.current;
  if (site != null) {
    try {
      final s = await RelaySocket.connect(site, host, port, timeout);
      final first = await s.stream.first.timeout(timeout, onTimeout: () => Uint8List(0));
      s.destroy();
      return first.isNotEmpty;
    } catch (_) {
      return false;
    }
  }
  try {
    final s = await Socket.connect(host, port, timeout: timeout);
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}
