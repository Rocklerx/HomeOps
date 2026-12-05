import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:http/http.dart' as http;

import '../../core/app_log.dart';
import '../../models/discovery.dart';

/// Read-only Tailscale inventory sources.
///
/// * [TailscaleLocal] runs `tailscale status --json` on desktop platforms
///   where the Tailscale CLI is installed. It needs no credentials and only
///   reads the local daemon's peer list.
/// * [TailscaleApi] uses the Tailscale HTTP API with either a user-provided
///   API access token or an OAuth client restricted to the
///   `devices:core:read` scope. This is the only option on Android and iOS,
///   where other apps cannot query the Tailscale client.
abstract final class TailscaleLocal {
  static List<String> _candidates() {
    if (Platform.isWindows) {
      final pf = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
      final pf86 = Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
      return ['$pf\\Tailscale\\tailscale.exe', '$pf86\\Tailscale\\tailscale.exe', 'tailscale.exe'];
    }
    if (Platform.isMacOS) {
      return ['/Applications/Tailscale.app/Contents/MacOS/Tailscale', '/usr/local/bin/tailscale', '/opt/homebrew/bin/tailscale', 'tailscale'];
    }
    return ['/usr/bin/tailscale', '/usr/local/bin/tailscale', 'tailscale'];
  }

  static bool get supported => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static Future<String?> _findExecutable() async {
    for (final c in _candidates()) {
      if (c.contains(Platform.pathSeparator) || c.contains('/')) {
        if (await File(c).exists()) return c;
      } else {
        return c; // rely on PATH
      }
    }
    return null;
  }

  /// Returns Linux peers of this device's tailnet, or throws with a
  /// user-facing message.
  static Future<List<DiscoveredHost>> peers() async {
    if (!supported) {
      throw UnsupportedError('The Tailscale CLI is not accessible on this platform.');
    }
    final exe = await _findExecutable();
    if (exe == null) throw StateError('Tailscale is not installed on this computer.');
    ProcessResult r;
    try {
      r = await Process.run(exe, const ['status', '--json'], stdoutEncoding: utf8)
          .timeout(const Duration(seconds: 15));
    } on ProcessException {
      throw StateError('Tailscale is not installed on this computer (tailscale CLI not found).');
    }
    if (r.exitCode != 0) {
      throw StateError('tailscale status failed: ${(r.stderr as Object).toString().trim()}');
    }
    return parseStatus(r.stdout as String);
  }

  /// Parses `tailscale status --json`.
  static List<DiscoveredHost> parseStatus(String json) {
    final data = jsonDecode(json);
    if (data is! Map) return const [];
    final peers = data['Peer'];
    if (peers is! Map) return const [];
    final out = <DiscoveredHost>[];
    final now = DateTime.now();
    for (final p in peers.values) {
      if (p is! Map) continue;
      final os = (p['OS'] as String? ?? '').toLowerCase();
      if (os.isNotEmpty && os != 'linux') continue;
      final id = (p['ID'] as String?) ?? (p['PublicKey'] as String?);
      if (id == null) continue;
      final host = (p['HostName'] as String?) ?? '';
      var dns = (p['DNSName'] as String?) ?? '';
      if (dns.endsWith('.')) dns = dns.substring(0, dns.length - 1);
      final ips = (p['TailscaleIPs'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
      out.add(DiscoveredHost(
        key: 'ts:$id',
        name: host.isNotEmpty ? host : (dns.isNotEmpty ? dns.split('.').first : id),
        addresses: ips.where((a) => !a.contains(':')).toList() + ips.where((a) => a.contains(':')).toList(),
        sources: {DiscoverySource.tailscaleLocal},
        os: os.isEmpty ? null : os,
        online: p['Online'] as bool?,
        lastSeen: DateTime.tryParse(p['LastSeen'] as String? ?? ''),
        tailscaleNodeId: id,
        tailscaleName: dns.isEmpty ? null : dns,
        firstSeen: now,
      ));
    }
    return out;
  }
}

class TailscaleApi {
  TailscaleApi({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;
  static final Uri _base = Uri.parse('https://api.tailscale.com/api/v2/');

  /// Exchanges OAuth client credentials for a short-lived access token.
  Future<String> oauthToken(String clientId, String clientSecret) async {
    final r = await _http
        .post(
          _base.resolve('oauth/token'),
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: {'client_id': clientId, 'client_secret': clientSecret, 'grant_type': 'client_credentials'},
        )
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) {
      throw StateError('Tailscale OAuth failed (HTTP ${r.statusCode}). Check the client id and secret.');
    }
    final token = (jsonDecode(r.body) as Map)['access_token'] as String?;
    if (token == null) throw StateError('Tailscale OAuth response did not contain a token.');
    return token;
  }

  /// Lists Linux devices of [tailnet] (`-` = the token's default tailnet).
  Future<List<DiscoveredHost>> devices(String token, {String tailnet = '-'}) async {
    final uri = _base.resolve('tailnet/${Uri.encodeComponent(tailnet)}/devices');
    final r = await _http.get(uri, headers: {'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 20));
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw StateError('The Tailscale API rejected the credentials (HTTP ${r.statusCode}). '
          'The token needs the devices:core:read scope.');
    }
    if (r.statusCode != 200) throw StateError('Tailscale API error (HTTP ${r.statusCode}).');
    return parseDevices(r.body);
  }

  static List<DiscoveredHost> parseDevices(String body) {
    final data = jsonDecode(body);
    final list = data is Map ? data['devices'] : null;
    if (list is! List) return const [];
    final now = DateTime.now();
    final out = <DiscoveredHost>[];
    for (final d in list) {
      if (d is! Map) continue;
      final os = (d['os'] as String? ?? '').toLowerCase();
      if (os.isNotEmpty && os != 'linux') continue;
      final nodeId = (d['nodeId'] as String?) ?? (d['id'] as String?);
      if (nodeId == null) continue;
      final name = (d['name'] as String?) ?? '';
      final host = (d['hostname'] as String?) ?? name.split('.').first;
      final addrs = (d['addresses'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
      out.add(DiscoveredHost(
        key: 'ts:$nodeId',
        name: host,
        addresses: addrs,
        sources: {DiscoverySource.tailscaleApi},
        os: os.isEmpty ? null : os,
        online: d['connectedToControl'] as bool?,
        lastSeen: DateTime.tryParse(d['lastSeen'] as String? ?? ''),
        tailscaleNodeId: nodeId,
        tailscaleName: name.isEmpty ? null : name,
        firstSeen: now,
      ));
    }
    return out;
  }

  void close() {
    try {
      _http.close();
    } catch (e) {
      log.d('tailscale', 'close: $e');
    }
  }
}
