import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/services.dart';
import 'package:multicast_dns/multicast_dns.dart';

import '../../core/app_log.dart';

class MdnsHit {
  const MdnsHit({required this.name, required this.host, required this.port, required this.addresses});
  final String name;
  final String host;
  final int port;
  final List<String> addresses;
}

/// Best-effort mDNS / DNS-SD browsing for `_ssh._tcp` and `_sftp-ssh._tcp`
/// services (advertised by Avahi on many Linux installs). Read-only.
///
/// Not used on iOS, where raw multicast sockets require a special Apple
/// entitlement.
abstract final class MdnsSource {
  static bool get supported => !kIsWeb && !Platform.isIOS;

  /// Android filters incoming multicast unless a Wi-Fi multicast lock is
  /// held (MainActivity.kt). Held only while browsing.
  static const MethodChannel _multicast = MethodChannel('homeops/multicast');

  static Future<void> _multicastLock(bool acquire) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _multicast.invokeMethod<bool>(acquire ? 'acquire' : 'release');
    } catch (e) {
      log.w('mdns', 'Multicast lock ${acquire ? 'acquire' : 'release'} failed', e);
    }
  }

  static Future<List<MdnsHit>> browse({Duration timeout = const Duration(seconds: 4)}) async {
    if (!supported) return const [];
    final client = MDnsClient();
    final hits = <String, MdnsHit>{};
    await _multicastLock(true);
    try {
      await client.start();
      for (final service in const ['_ssh._tcp.local', '_sftp-ssh._tcp.local']) {
        await for (final ptr in client
            .lookup<PtrResourceRecord>(ResourceRecordQuery.serverPointer(service), timeout: timeout)) {
          await for (final srv in client
              .lookup<SrvResourceRecord>(ResourceRecordQuery.service(ptr.domainName), timeout: timeout)) {
            final addrs = <String>[];
            await for (final a in client
                .lookup<IPAddressResourceRecord>(ResourceRecordQuery.addressIPv4(srv.target), timeout: timeout)) {
              addrs.add(a.address.address);
            }
            final instance = ptr.domainName.split('._').first;
            hits[srv.target] = MdnsHit(
              name: instance,
              host: srv.target.endsWith('.') ? srv.target.substring(0, srv.target.length - 1) : srv.target,
              port: srv.port,
              addresses: addrs,
            );
          }
        }
      }
    } catch (e) {
      log.w('mdns', 'mDNS browsing failed', e);
    } finally {
      try {
        client.stop();
      } catch (_) {}
      await _multicastLock(false);
    }
    return hits.values.toList();
  }
}
