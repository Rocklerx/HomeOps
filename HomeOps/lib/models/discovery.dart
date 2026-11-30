import 'package:flutter/foundation.dart';

enum DiscoverySource {
  tailscaleLocal('Tailscale (this device)'),
  tailscaleApi('Tailscale API'),
  lan('LAN scan'),
  mdns('mDNS / Bonjour');

  const DiscoverySource(this.label);
  final String label;
}

enum DiscoveryStatus { pending, ignored, added }

/// A host found by discovery. Discovered hosts are never trusted
/// automatically: the user must approve them, and the first connection still
/// requires explicit host key approval.
@immutable
class DiscoveredHost {
  const DiscoveredHost({
    required this.key,
    required this.name,
    required this.addresses,
    this.port = 22,
    required this.sources,
    this.sshBanner,
    this.os,
    this.online,
    this.lastSeen,
    this.tailscaleNodeId,
    this.tailscaleName,
    this.hostKeyType,
    this.hostKeyFingerprint,
    this.matchedServerId,
    this.status = DiscoveryStatus.pending,
    required this.firstSeen,
  });

  /// Stable identity: Tailscale node id when known, otherwise `addr:<ip>`.
  final String key;
  final String name;
  final List<String> addresses;
  final int port;
  final Set<DiscoverySource> sources;
  final String? sshBanner;
  final String? os;
  final bool? online;
  final DateTime? lastSeen;
  final String? tailscaleNodeId;
  final String? tailscaleName;
  final String? hostKeyType;
  final String? hostKeyFingerprint;

  /// Set when this host corresponds to an existing server.
  final String? matchedServerId;
  final DiscoveryStatus status;
  final DateTime firstSeen;

  bool get hasSsh => sshBanner != null;

  String get preferredAddress => tailscaleName ?? (addresses.isNotEmpty ? addresses.first : name);

  DiscoveredHost merge(DiscoveredHost other) => DiscoveredHost(
        key: key,
        name: name.isNotEmpty && !_looksLikeIp(name) ? name : other.name,
        addresses: {...addresses, ...other.addresses}.toList(),
        port: port,
        sources: {...sources, ...other.sources},
        sshBanner: sshBanner ?? other.sshBanner,
        os: os ?? other.os,
        online: online ?? other.online,
        lastSeen: lastSeen ?? other.lastSeen,
        tailscaleNodeId: tailscaleNodeId ?? other.tailscaleNodeId,
        tailscaleName: tailscaleName ?? other.tailscaleName,
        hostKeyType: hostKeyType ?? other.hostKeyType,
        hostKeyFingerprint: hostKeyFingerprint ?? other.hostKeyFingerprint,
        matchedServerId: matchedServerId ?? other.matchedServerId,
        status: status,
        firstSeen: firstSeen.isBefore(other.firstSeen) ? firstSeen : other.firstSeen,
      );

  DiscoveredHost copyWith({
    String? sshBanner,
    String? hostKeyType,
    String? hostKeyFingerprint,
    String? matchedServerId,
    DiscoveryStatus? status,
  }) =>
      DiscoveredHost(
        key: key,
        name: name,
        addresses: addresses,
        port: port,
        sources: sources,
        sshBanner: sshBanner ?? this.sshBanner,
        os: os,
        online: online,
        lastSeen: lastSeen,
        tailscaleNodeId: tailscaleNodeId,
        tailscaleName: tailscaleName,
        hostKeyType: hostKeyType ?? this.hostKeyType,
        hostKeyFingerprint: hostKeyFingerprint ?? this.hostKeyFingerprint,
        matchedServerId: matchedServerId ?? this.matchedServerId,
        status: status ?? this.status,
        firstSeen: firstSeen,
      );

  static bool _looksLikeIp(String s) => RegExp(r'^[0-9.:]+$').hasMatch(s);
}
