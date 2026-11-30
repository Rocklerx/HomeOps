import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/app_log.dart';

class LanHit {
  const LanHit({required this.address, required this.port, this.banner, this.hostname});
  final String address;
  final int port;
  final String? banner;
  final String? hostname;
}

/// Read-only LAN discovery: probes TCP ports (SSH by default) on the local
/// /24 networks and reads the SSH identification banner. No login is
/// attempted and nothing is sent besides opening and closing the socket.
class LanScanner {
  LanScanner({this.connectTimeout = const Duration(milliseconds: 600), this.concurrency = 64});

  final Duration connectTimeout;
  final int concurrency;
  bool _cancelled = false;

  void cancel() => _cancelled = true;

  static bool isPrivateIPv4(String ip) {
    final p = ip.split('.').map(int.tryParse).toList();
    if (p.length != 4 || p.any((e) => e == null)) return false;
    final a = p[0]!;
    final b = p[1]!;
    if (a == 10) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 192 && b == 168) return true;
    return false;
  }

  /// Local IPv4 /24 prefixes (e.g. `192.168.1`) of private interfaces.
  static Future<List<({String prefix, String self})>> localSubnets() async {
    final out = <({String prefix, String self})>[];
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      for (final i in ifaces) {
        for (final a in i.addresses) {
          if (!isPrivateIPv4(a.address)) continue;
          final prefix = a.address.substring(0, a.address.lastIndexOf('.'));
          if (!out.any((e) => e.prefix == prefix)) out.add((prefix: prefix, self: a.address));
        }
      }
    } catch (e) {
      log.w('lan', 'Could not list network interfaces', e);
    }
    return out;
  }

  Future<List<LanHit>> scan({
    List<int> ports = const [22],
    void Function(int done, int total)? onProgress,
    List<({String prefix, String self})>? subnets,
  }) async {
    _cancelled = false;
    final nets = subnets ?? await localSubnets();
    final targets = <({String ip, int port})>[];
    for (final n in nets) {
      for (var i = 1; i < 255; i++) {
        final ip = '${n.prefix}.$i';
        if (ip == n.self) continue;
        for (final port in ports) {
          targets.add((ip: ip, port: port));
        }
      }
    }
    final hits = <LanHit>[];
    var done = 0;
    var next = 0;
    Future<void> worker() async {
      while (!_cancelled) {
        final idx = next++;
        if (idx >= targets.length) return;
        final t = targets[idx];
        final hit = await probe(t.ip, t.port);
        if (hit != null) hits.add(hit);
        done++;
        if (done % 16 == 0 || done == targets.length) onProgress?.call(done, targets.length);
      }
    }

    await Future.wait(List.generate(concurrency.clamp(1, 256), (_) => worker()));
    hits.sort((a, b) => _ipKey(a.address).compareTo(_ipKey(b.address)));
    return hits;
  }

  static int _ipKey(String ip) => ip.split('.').map((e) => int.tryParse(e) ?? 0).fold(0, (a, b) => a * 256 + b);

  /// Connects to [ip]:[port], reads the banner and resolves the host name.
  Future<LanHit?> probe(String ip, int port) async {
    Socket? s;
    try {
      s = await Socket.connect(ip, port, timeout: connectTimeout);
      final banner = await _readBanner(s);
      String? name;
      try {
        final r = await InternetAddress(ip).reverse().timeout(const Duration(milliseconds: 1500));
        if (r.host != ip) name = r.host;
      } catch (_) {}
      return LanHit(address: ip, port: port, banner: banner, hostname: name);
    } catch (_) {
      return null;
    } finally {
      s?.destroy();
    }
  }

  static Future<String?> _readBanner(Socket s) async {
    final c = Completer<String?>();
    final buf = <int>[];
    late StreamSubscription<List<int>> sub;
    sub = s.listen(
      (data) {
        buf.addAll(data);
        final nl = buf.indexOf(10);
        if (nl >= 0 || buf.length > 255) {
          if (!c.isCompleted) {
            final line = latin1.decode(buf.sublist(0, nl >= 0 ? nl : buf.length)).trim();
            c.complete(line.startsWith('SSH-') ? line : null);
          }
          sub.cancel();
        }
      },
      onError: (Object _) => c.isCompleted ? null : c.complete(null),
      onDone: () => c.isCompleted ? null : c.complete(null),
      cancelOnError: true,
    );
    return c.future.timeout(const Duration(milliseconds: 1500), onTimeout: () {
      sub.cancel();
      return null;
    });
  }
}
