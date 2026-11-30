import 'dart:convert';
import 'dart:typed_data';

import '../../core/shell.dart';
import '../../models/server.dart';

/// One physical network interface reported by [Wol.probeScript].
class WolInterface {
  const WolInterface({
    required this.name,
    required this.mac,
    required this.up,
    required this.wireless,
    this.master,
    this.wakeup,
  });

  final String name;
  final String? mac;
  final bool up;
  final bool wireless;

  /// Bridge or bond the interface belongs to, e.g. `br0`.
  final String? master;

  /// Kernel wake-up setting of the device: `enabled`, `disabled` or null.
  final String? wakeup;
}

/// What a server reported about its network, for Wake-on-LAN.
class WolProbe {
  const WolProbe({
    this.defaultInterface,
    this.gateway,
    this.gatewayMac,
    this.ipv4,
    this.broadcast,
    this.interfaces = const [],
    this.tools = const [],
  });

  /// Interface of the default route (may be a bridge such as `br0`).
  final String? defaultInterface;
  final String? gateway;

  /// MAC address of the router. Servers behind the same router are on the
  /// same network, so this identifies the network ("LAN id").
  final String? gatewayMac;

  /// Address in CIDR form, e.g. `192.168.1.10/24`.
  final String? ipv4;
  final String? broadcast;
  final List<WolInterface> interfaces;

  /// Tools found on the server that can send a magic packet (plus ethtool).
  final List<String> tools;

  /// The wired network card that should receive the magic packet.
  WolInterface? get card {
    final wired = interfaces.where((i) => !i.wireless && i.mac != null).toList();
    final byName = wired.where((i) => i.name == defaultInterface).firstOrNull;
    if (byName != null) return byName;
    final enslaved = wired.where((i) => i.master != null && i.master == defaultInterface && i.up).firstOrNull;
    if (enslaved != null) return enslaved;
    final up = wired.where((i) => i.up).firstOrNull;
    if (up != null) return up;
    if (wired.isNotEmpty) return wired.first;
    // Only wireless (or no physical card): Wake-on-LAN rarely works then,
    // but report what there is.
    return interfaces.where((i) => i.name == defaultInterface).firstOrNull ?? interfaces.firstOrNull;
  }
}

/// Wake-on-LAN helpers (pure; unit tested).
abstract final class Wol {
  static final _hex12 = RegExp(r'^[0-9a-f]{12}$');
  static final _iface = RegExp(r'^[A-Za-z0-9_.-]{1,15}$');
  static final _ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');

  /// Tools that send a magic packet without root rights.
  static const userTools = ['python3', 'wakeonlan'];

  /// Tools that send a raw Ethernet frame; they need root (sudo).
  static const rootTools = ['etherwake', 'ether-wake', 'busybox'];

  /// Normalises a MAC address to `aa:bb:cc:dd:ee:ff`. Accepts `:`, `-`, `.`
  /// or no separators. Returns null for invalid, all-zero, broadcast and
  /// multicast addresses (a network card's own address is always unicast).
  static String? normalizeMac(String? input) {
    if (input == null) return null;
    final hex = input.trim().toLowerCase().replaceAll(RegExp(r'[:\-.\s]'), '');
    if (!_hex12.hasMatch(hex)) return null;
    if (hex == '000000000000' || hex == 'ffffffffffff') return null;
    if (int.parse(hex.substring(0, 2), radix: 16) & 1 == 1) return null;
    return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
  }

  /// The 102-byte magic packet: six 0xFF bytes, then the MAC 16 times.
  static Uint8List magicPacket(String mac) {
    final m = normalizeMac(mac);
    if (m == null) throw ArgumentError('Invalid MAC address');
    final bytes = [for (final p in m.split(':')) int.parse(p, radix: 16)];
    final out = Uint8List(102);
    for (var i = 0; i < 6; i++) {
      out[i] = 0xff;
    }
    for (var r = 0; r < 16; r++) {
      for (var i = 0; i < 6; i++) {
        out[6 + r * 6 + i] = bytes[i];
      }
    }
    return out;
  }

  static bool isIPv4(String? s) {
    final m = s == null ? null : _ipv4.firstMatch(s.trim());
    if (m == null) return false;
    for (var i = 1; i <= 4; i++) {
      if (int.parse(m[i]!) > 255) return false;
    }
    return true;
  }

  static bool isInterfaceName(String? s) => s != null && _iface.hasMatch(s) && s != '.' && s != '..';

  /// `192.168.1.10/24` -> `192.168.1.255`. Null for invalid input and for
  /// /31 and /32 networks, which have no broadcast address.
  static String? broadcastFor(String? cidr) {
    if (cidr == null) return null;
    final parts = cidr.trim().split('/');
    if (parts.length != 2 || !isIPv4(parts[0])) return null;
    final bits = int.tryParse(parts[1]);
    if (bits == null || bits < 1 || bits > 30) return null;
    final o = parts[0].split('.').map(int.parse).toList();
    final ip = (o[0] << 24) | (o[1] << 16) | (o[2] << 8) | o[3];
    final mask = (0xffffffff << (32 - bits)) & 0xffffffff;
    final b = (ip & mask) | (~mask & 0xffffffff);
    return '${(b >> 24) & 255}.${(b >> 16) & 255}.${(b >> 8) & 255}.${b & 255}';
  }

  /// Read-only shell script run on a server to learn what Wake-on-LAN needs.
  /// Uses only standard tools (ip, awk, cat, readlink).
  static const probeScript = r'''
dev=$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
gw=$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="via"){print $(i+1); exit}}')
echo "dev=$dev"
echo "gw=$gw"
if [ -n "$dev" ]; then
  ip -o -4 addr show dev "$dev" 2>/dev/null | awk '{for(i=1;i<=NF;i++){if($i=="inet")print "inet="$(i+1); if($i=="brd")print "brd="$(i+1)}}' | head -n 2
fi
if [ -n "$gw" ]; then
  ip neigh show "$gw" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="lladdr"){print "gwmac="$(i+1); exit}}'
fi
for i in /sys/class/net/*; do
  [ -e "$i/device" ] || continue
  n=${i##*/}
  if [ -d "$i/wireless" ]; then w=1; else w=0; fi
  m=$(readlink "$i/master" 2>/dev/null); m=${m##*/}
  echo "phys=$n|$(cat "$i/address" 2>/dev/null)|$(cat "$i/operstate" 2>/dev/null)|$w|$m|$(cat "$i/device/power/wakeup" 2>/dev/null)"
done
for t in python3 wakeonlan etherwake ether-wake busybox ethtool; do
  command -v "$t" >/dev/null 2>&1 && echo "tool=$t"
done
true
''';

  static WolProbe parseProbe(String output) {
    String? dev, gw, gwMac, inet, brd;
    final ifaces = <WolInterface>[];
    final tools = <String>[];
    for (final raw in const LineSplitter().convert(output)) {
      final line = raw.trim();
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final key = line.substring(0, eq);
      final value = line.substring(eq + 1).trim();
      switch (key) {
        case 'dev':
          dev = value.isEmpty ? null : value.split('@').first;
        case 'gw':
          gw = isIPv4(value) ? value : null;
        case 'gwmac':
          gwMac = normalizeMac(value);
        case 'inet':
          inet ??= value;
        case 'brd':
          brd ??= isIPv4(value) ? value : null;
        case 'phys':
          final p = value.split('|');
          if (p.length < 4 || !isInterfaceName(p[0])) continue;
          ifaces.add(WolInterface(
            name: p[0],
            mac: normalizeMac(p[1]),
            up: p[2] == 'up',
            wireless: p[3] == '1',
            master: p.length > 4 && p[4].isNotEmpty && isInterfaceName(p[4]) ? p[4] : null,
            wakeup: p.length > 5 && p[5].isNotEmpty ? p[5] : null,
          ));
        case 'tool':
          if ([...userTools, ...rootTools, 'ethtool'].contains(value) && !tools.contains(value)) tools.add(value);
      }
    }
    return WolProbe(
      defaultInterface: dev,
      gateway: gw,
      gatewayMac: gwMac,
      ipv4: inet,
      broadcast: brd ?? broadcastFor(inet),
      interfaces: ifaces,
      tools: tools,
    );
  }

  /// The "Wake-on:" setting from `ethtool <iface>` output (`g` = magic
  /// packet enabled, `d` = disabled). Null if not reported.
  static String? parseEthtoolWakeOn(String output) {
    for (final raw in const LineSplitter().convert(output)) {
      final line = raw.trim();
      if (line.startsWith('Wake-on:')) return line.substring('Wake-on:'.length).trim();
    }
    return null;
  }

  /// Whether Wake-on-LAN by magic packet is switched on, from [ServerConfig.wolArmed]:
  /// true, false, or null when unknown.
  static bool? isArmed(String? armed) {
    if (armed == null || armed.isEmpty) return null;
    if (armed == 'enabled') return true;
    if (armed == 'disabled') return false;
    // ethtool flags, e.g. "g", "pumbg" (supported list) or "d".
    if (armed == 'd') return false;
    return armed.contains('g');
  }

  static const _python =
      'import socket,sys\n'
      'm=bytes.fromhex(sys.argv[1]);p=b"\\xff"*6+m*16;port=int(sys.argv[2])\n'
      's=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)\n'
      's.setsockopt(socket.SOL_SOCKET,socket.SO_BROADCAST,1)\n'
      'n=0\n'
      'for a in sys.argv[3:]:\n'
      '    s.sendto(p,(a,port));n+=1\n'
      'print("sent",n)\n';

  /// Whether [tool] needs root rights to send.
  static bool needsRoot(String tool) => rootTools.contains(tool);

  /// Shell command that sends the magic packet for [mac] from a relay
  /// server. Every value is validated, so nothing but a MAC address, IPv4
  /// addresses, a port number and an interface name reaches the shell.
  static String relayCommand({
    required String tool,
    required String mac,
    required List<String> targets,
    int port = 9,
    String? relayInterface,
  }) {
    final m = normalizeMac(mac);
    if (m == null) throw ArgumentError('Invalid MAC address');
    if (port < 1 || port > 65535) throw ArgumentError('Invalid port');
    final addrs = targets.where(isIPv4).map((a) => a.trim()).toSet().toList();
    switch (tool) {
      case 'python3':
        if (addrs.isEmpty) throw ArgumentError('No broadcast address to send to');
        return 'python3 -c ${shQuote(_python)} ${m.replaceAll(':', '')} $port ${addrs.join(' ')}';
      case 'wakeonlan':
        if (addrs.isEmpty) throw ArgumentError('No broadcast address to send to');
        return addrs.map((a) => 'wakeonlan -i $a -p $port $m').join(' && ');
      case 'etherwake':
      case 'ether-wake':
      case 'busybox':
        if (!isInterfaceName(relayInterface)) throw ArgumentError('The relay server\'s network interface is unknown');
        final bin = tool == 'busybox' ? 'busybox ether-wake' : tool;
        return '$bin -i $relayInterface $m';
      default:
        throw ArgumentError('Unsupported tool $tool');
    }
  }

  /// Picks the best available sending tool on a relay. Root-only tools are
  /// used only when the relay can run privileged commands.
  static String? pickTool(List<String> tools, {required bool canRoot}) {
    for (final t in userTools) {
      if (tools.contains(t)) return t;
    }
    if (canRoot) {
      for (final t in rootTools) {
        if (tools.contains(t)) return t;
      }
    }
    return null;
  }

  /// Whether two servers are behind the same router.
  static bool sameLan(ServerConfig a, ServerConfig b) {
    if (a.wolLanId != null && b.wolLanId != null) return a.wolLanId == b.wolLanId;
    return a.wolBroadcast != null && a.wolBroadcast == b.wolBroadcast;
  }

  /// Servers that can send the magic packet for [target]: the ones chosen in
  /// its settings, otherwise every server on the same network.
  static List<ServerConfig> relaysFor(ServerConfig target, List<ServerConfig> all) {
    final others = all.where((s) => s.id != target.id).toList();
    if (target.wolRelayIds.isNotEmpty) {
      return [
        for (final id in target.wolRelayIds) ...others.where((s) => s.id == id),
      ];
    }
    return others.where((s) => sameLan(target, s)).toList();
  }

  /// Addresses to send to: the network's broadcast address and the general
  /// broadcast address.
  static List<String> targetsFor(ServerConfig target) => {
        if (isIPv4(target.wolBroadcast)) target.wolBroadcast!,
        '255.255.255.255',
      }.toList();
}
