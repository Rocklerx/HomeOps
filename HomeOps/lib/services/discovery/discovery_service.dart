import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../../core/app_log.dart';
import '../../data/app_settings.dart';
import '../../data/repositories.dart';
import '../../data/secret_store.dart';
import '../../models/activity.dart';
import '../../models/discovery.dart';
import '../../models/server.dart';
import '../../ssh/connection_manager.dart' show sshAlgorithms;
import '../activity_log.dart';
import 'lan_scanner.dart';
import 'mdns_source.dart';
import 'tailscale.dart';

@immutable
class DiscoveryScanState {
  const DiscoveryScanState({
    this.running = false,
    this.phase = '',
    this.progress,
    this.lastScan,
    this.messages = const [],
  });

  final bool running;
  final String phase;
  final double? progress;
  final DateTime? lastScan;

  /// Per-source notes, e.g. "Tailscale CLI not installed".
  final List<String> messages;
}

/// Finds candidate hosts via Tailscale, LAN port probing and mDNS. Results
/// are stored locally and must be approved by the user before use.
class DiscoveryService {
  DiscoveryService({
    required DiscoveryRepository repo,
    required ServerRepository servers,
    required KnownHostRepository knownHosts,
    required SecretStore secrets,
    required AppSettings Function() settings,
    required ActivityLog activity,
  })  : _repo = repo,
        _servers = servers,
        _knownHosts = knownHosts,
        _secrets = secrets,
        _settings = settings,
        _activity = activity;

  final DiscoveryRepository _repo;
  final ServerRepository _servers;
  final KnownHostRepository _knownHosts;
  final SecretStore _secrets;
  final AppSettings Function() _settings;
  final ActivityLog _activity;
  LanScanner? _scanner;

  final ValueNotifier<DiscoveryScanState> state = ValueNotifier(const DiscoveryScanState());

  /// Stored discoveries annotated with the matching server, if any.
  List<DiscoveredHost> hosts() {
    final servers = _servers.all();
    return _repo.all().map((h) {
      final match = matchServer(h, servers);
      return match == null ? h : h.copyWith(matchedServerId: match.id);
    }).toList();
  }

  ServerConfig? matchServer(DiscoveredHost h, List<ServerConfig> servers) {
    if (h.tailscaleNodeId != null) {
      for (final s in servers) {
        if (s.tailscaleNodeId == h.tailscaleNodeId) return s;
      }
    }
    if (h.hostKeyFingerprint != null) {
      final ids = _knownHosts.serversWithFingerprint(h.hostKeyFingerprint!);
      for (final s in servers) {
        if (ids.contains(s.id)) return s;
      }
    }
    final names = {
      h.name.toLowerCase(),
      if (h.tailscaleName != null) h.tailscaleName!.toLowerCase(),
      ...h.addresses.map((a) => a.toLowerCase()),
    };
    for (final s in servers) {
      final addrs = {
        s.host.toLowerCase(),
        if (s.tailscaleName != null) s.tailscaleName!.toLowerCase(),
        ...s.alternateAddresses.map((a) => a.toLowerCase()),
      };
      if (addrs.intersection(names).isNotEmpty) return s;
    }
    return null;
  }

  void ignore(String key) => _repo.setStatus(key, DiscoveryStatus.ignored);
  void restore(String key) => _repo.setStatus(key, DiscoveryStatus.pending);
  void markAdded(String key) => _repo.setStatus(key, DiscoveryStatus.added);
  void forget(String key) => _repo.delete(key);

  void cancel() => _scanner?.cancel();

  Future<void> setTailscaleApiToken(String? token) async {
    if (token == null || token.trim().isEmpty) {
      await _secrets.delete(SecretKeys.tailscaleApiToken);
    } else {
      await _secrets.write(SecretKeys.tailscaleApiToken, token.trim());
    }
  }

  Future<void> setTailscaleOAuthSecret(String? secret) async {
    if (secret == null || secret.trim().isEmpty) {
      await _secrets.delete(SecretKeys.tailscaleOAuthSecret);
    } else {
      await _secrets.write(SecretKeys.tailscaleOAuthSecret, secret.trim());
    }
  }

  Future<bool> hasTailscaleCredentials() async {
    final s = _settings();
    return switch (s.tailscaleApiMode) {
      TailscaleApiMode.none => false,
      TailscaleApiMode.apiToken => _secrets.contains(SecretKeys.tailscaleApiToken),
      TailscaleApiMode.oauthClient => _secrets.contains(SecretKeys.tailscaleOAuthSecret),
    };
  }

  Future<void> scan({bool tailscale = true, bool lan = true, bool mdns = true}) async {
    if (state.value.running) return;
    if (kIsWeb) {
      // HomeOps Web (1.7.0): a browser cannot look around the network.
      state.value = DiscoveryScanState(running: false, lastScan: state.value.lastScan, messages: const ['Finding servers needs the HomeOps app (Windows, Android, iPhone): a browser cannot look around your network.']);
      return;
    }
    final messages = <String>[];
    final found = <String, DiscoveredHost>{};
    void add(DiscoveredHost h) {
      final existing = found[h.key];
      found[h.key] = existing == null ? h : existing.merge(h);
    }

    void phase(String p, [double? progress]) =>
        state.value = DiscoveryScanState(running: true, phase: p, progress: progress, lastScan: state.value.lastScan, messages: messages);

    try {
      if (tailscale) {
        phase('Reading Tailscale devices…');
        if (TailscaleLocal.supported) {
          try {
            final peers = await TailscaleLocal.peers();
            peers.forEach(add);
            messages.add('Tailscale (this device): ${peers.length} Linux peer(s).');
          } catch (e) {
            messages.add('Tailscale CLI: ${_msg(e)}');
          }
        }
        final s = _settings();
        if (s.tailscaleApiMode != TailscaleApiMode.none) {
          final api = TailscaleApi();
          try {
            String? token;
            if (s.tailscaleApiMode == TailscaleApiMode.apiToken) {
              token = await _secrets.read(SecretKeys.tailscaleApiToken);
            } else {
              final secret = await _secrets.read(SecretKeys.tailscaleOAuthSecret);
              if (secret != null && s.tailscaleOAuthClientId.isNotEmpty) {
                token = await api.oauthToken(s.tailscaleOAuthClientId, secret);
              }
            }
            if (token == null) {
              messages.add('Tailscale API: credentials are not configured.');
            } else {
              final devices = await api.devices(token, tailnet: s.tailscaleTailnet);
              devices.forEach(add);
              messages.add('Tailscale API: ${devices.length} Linux device(s).');
            }
          } catch (e) {
            messages.add('Tailscale API: ${_msg(e)}');
          } finally {
            api.close();
          }
        } else if (!TailscaleLocal.supported) {
          messages.add('Tailscale: add an API token or OAuth client in Settings → Servers → Discovery to list tailnet devices on this platform.');
        }
      }

      if (mdns && MdnsSource.supported) {
        phase('Browsing mDNS…');
        final hits = await MdnsSource.browse();
        for (final h in hits) {
          if (h.addresses.isEmpty) continue;
          add(DiscoveredHost(
            key: 'addr:${h.addresses.first}',
            name: h.host.replaceAll('.local', ''),
            addresses: h.addresses,
            port: h.port,
            sources: {DiscoverySource.mdns},
            firstSeen: DateTime.now(),
          ));
        }
        messages.add('mDNS: ${hits.length} SSH service(s).');
      }

      if (lan) {
        final subnets = await LanScanner.localSubnets();
        if (subnets.isEmpty) {
          messages.add('LAN: no private IPv4 network found.');
        } else {
          phase('Scanning ${subnets.map((s) => '${s.prefix}.0/24').join(', ')}…', 0);
          final scanner = _scanner = LanScanner();
          final hits = await scanner.scan(
            ports: _settings().lanScanPorts.isEmpty ? const [22] : _settings().lanScanPorts,
            subnets: subnets,
            onProgress: (d, t) => phase('Scanning local network… $d/$t', t == 0 ? null : d / t),
          );
          for (final h in hits) {
            add(DiscoveredHost(
              key: 'addr:${h.address}',
              name: h.hostname ?? h.address,
              addresses: [h.address],
              port: h.port,
              sources: {DiscoverySource.lan},
              sshBanner: h.banner,
              firstSeen: DateTime.now(),
            ));
          }
          messages.add('LAN: ${hits.length} host(s) with SSH open.');
        }
      }

      // Read-only identity probe: fetch host key fingerprints (no login).
      final list = found.values.toList();
      for (var i = 0; i < list.length; i++) {
        final h = list[i];
        phase('Reading host keys… ${i + 1}/${list.length}', list.isEmpty ? null : (i + 1) / list.length);
        if (h.online == false) continue;
        final addr = h.addresses.firstWhere((a) => !a.contains(':'), orElse: () => h.preferredAddress);
        final key = await probeHostKey(addr, h.port);
        if (key != null) {
          found[h.key] = h.copyWith(hostKeyType: key.type, hostKeyFingerprint: key.fingerprint, sshBanner: key.banner);
        }
      }

      final servers = _servers.all();
      var newCount = 0;
      for (final h in found.values) {
        final previous = _repo.get(h.key);
        final merged = previous == null
            ? h
            : h.merge(previous).copyWith(status: previous.status);
        _repo.upsert(merged);
        final match = matchServer(merged, servers);
        if (match != null) {
          _refreshServerAddresses(match, merged);
        } else if (previous == null) {
          newCount++;
        }
      }
      if (newCount > 0) {
        _activity.record(
          category: ActivityCategory.discovery,
          action: 'New hosts discovered',
          outcome: ActivityOutcome.info,
          message: '$newCount new host(s) awaiting approval',
        );
      }
    } catch (e) {
      log.e('discovery', 'Scan failed', e);
      messages.add('Scan failed: ${_msg(e)}');
    } finally {
      _scanner = null;
      state.value = DiscoveryScanState(running: false, phase: 'Done', lastScan: DateTime.now(), messages: messages);
    }
  }

  /// Adds newly seen addresses of a known server (identified by Tailscale
  /// node id or host key) as alternates. This is safe because every
  /// connection still verifies the approved host key.
  void _refreshServerAddresses(ServerConfig s, DiscoveredHost h) {
    final strongMatch = (h.tailscaleNodeId != null && s.tailscaleNodeId == h.tailscaleNodeId) ||
        (h.hostKeyFingerprint != null && _knownHosts.get(s.id)?.fingerprint == h.hostKeyFingerprint);
    if (!strongMatch) return;
    final current = {s.host.toLowerCase(), ...s.alternateAddresses.map((e) => e.toLowerCase())};
    final additions = [
      if (h.tailscaleName != null) h.tailscaleName!,
      ...h.addresses.where((a) => !a.contains(':')),
    ].where((a) => !current.contains(a.toLowerCase())).toList();
    if (additions.isEmpty && (s.tailscaleNodeId != null || h.tailscaleNodeId == null)) return;
    _servers.upsert(s.copyWith(
      alternateAddresses: [...s.alternateAddresses, ...additions],
      tailscaleNodeId: s.tailscaleNodeId ?? h.tailscaleNodeId,
      tailscaleName: s.tailscaleName ?? h.tailscaleName,
    ));
    if (additions.isNotEmpty) {
      _activity.record(
        category: ActivityCategory.discovery,
        action: 'Addresses updated',
        outcome: ActivityOutcome.info,
        server: s,
        message: 'Added ${additions.join(', ')} (identity verified by ${h.tailscaleNodeId != null ? 'Tailscale node id' : 'host key'})',
      );
    }
  }

  /// Reads a server's host key without authenticating.
  static Future<({String type, String fingerprint, String? banner})?> probeHostKey(
    String host,
    int port, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    String? type;
    String? fp;
    String? banner;
    SSHClient? client;
    try {
      final socket = await SSHSocket.connect(host, port, timeout: timeout);
      client = SSHClient(
        socket,
        username: 'homeops-probe',
        // Same preferences as real connections, so the negotiated host key
        // type (and fingerprint) matches the one approved for a server.
        algorithms: sshAlgorithms,
        onVerifyHostKey: (t, f) {
          type = t;
          fp = utf8.decode(f, allowMalformed: true);
          return false; // never proceed to authentication
        },
        handshakeTimeout: timeout,
      );
      await client.authenticated.timeout(timeout + const Duration(seconds: 2));
    } catch (_) {
      // Expected: the connection is aborted after the host key is received.
    } finally {
      banner = client?.remoteVersion;
      try {
        client?.close();
      } catch (_) {}
    }
    if (type == null || fp == null) return null;
    return (type: type!, fingerprint: fp!, banner: banner);
  }

  static String _msg(Object e) {
    final s = e.toString();
    return s.replaceFirst(RegExp(r'^(Bad state|Unsupported operation|Exception): '), '');
  }
}
