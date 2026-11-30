import 'dart:convert';

import 'package:flutter/foundation.dart';

enum AuthMethod {
  password('Password'),
  key('SSH key');

  const AuthMethod(this.label);
  final String label;

  static AuthMethod parse(String? v) =>
      AuthMethod.values.firstWhere((e) => e.name == v, orElse: () => AuthMethod.key);
}

/// How privileged operations (systemctl start, docker on hosts where the user
/// is not in the docker group, journal access) are executed.
enum SudoMode {
  none('Do not use sudo'),
  passwordless('sudo without password (NOPASSWD)'),
  password('sudo with stored password');

  const SudoMode(this.label);
  final String label;

  static SudoMode parse(String? v) =>
      SudoMode.values.firstWhere((e) => e.name == v, orElse: () => SudoMode.none);
}

/// A disk shown with its own meter (for example an external USB drive).
@immutable
class DiskMeter {
  const DiskMeter({required this.mount, this.label = ''});

  /// Mount point on the server, e.g. `/mnt/hdd`.
  final String mount;

  /// Name shown on the meter; empty = derived from the mount point.
  final String label;

  String get displayLabel => label.trim().isNotEmpty ? label.trim() : defaultLabel(mount);

  static String defaultLabel(String mount) {
    final last = mount.split('/').where((p) => p.isNotEmpty).lastOrNull;
    return last == null ? 'Disk' : 'Disk $last';
  }

  Map<String, Object?> toJson() => {'mount': mount, if (label.isNotEmpty) 'label': label};

  static DiskMeter? fromJson(Object? j) {
    if (j is! Map) return null;
    final mount = j['mount'];
    if (mount is! String || !mount.startsWith('/')) return null;
    final label = j['label'];
    return DiskMeter(mount: mount, label: label is String ? label : '');
  }

  @override
  bool operator ==(Object other) => other is DiskMeter && other.mount == mount && other.label == label;

  @override
  int get hashCode => Object.hash(mount, label);
}

/// A Linux host managed by HomeOps. Identity is the [id]; addresses may change
/// over time and are tried in [candidateAddresses] order.
@immutable
class ServerConfig {
  const ServerConfig({
    required this.id,
    required this.name,
    required this.host,
    this.port = 22,
    required this.username,
    this.authMethod = AuthMethod.key,
    this.keyId,
    this.sudoMode = SudoMode.none,
    this.alternateAddresses = const [],
    this.lastGoodAddress,
    this.tailscaleNodeId,
    this.tailscaleName,
    this.notes = '',
    this.tags = const [],
    this.sortOrder = 0,
    this.monitoringEnabled = true,
    this.wolMac,
    this.wolBroadcast,
    this.wolPort = 9,
    this.wolInterface,
    this.wolLanId,
    this.wolRelayIds = const [],
    this.wolTools = const [],
    this.wolArmed,
    this.wolWireless = false,
    this.wolManual = false,
    this.wolCheckedAt,
    this.diskMeters,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;

  /// Primary address: host name, MagicDNS name or IP literal.
  final String host;
  final int port;
  final String username;
  final AuthMethod authMethod;

  /// Reference to an SSH key stored in the key store (private material lives
  /// only in OS secure storage).
  final String? keyId;
  final SudoMode sudoMode;

  /// Additional addresses (e.g. LAN IP when [host] is a Tailscale name).
  final List<String> alternateAddresses;

  /// Address of the last successful connection; tried first next time.
  final String? lastGoodAddress;
  final String? tailscaleNodeId;
  final String? tailscaleName;
  final String notes;
  final List<String> tags;
  final int sortOrder;
  final bool monitoringEnabled;

  // Wake-on-LAN. Detected automatically while the server is online (see
  // WolService) unless [wolManual] is set.

  /// MAC address of the wired network card, `aa:bb:cc:dd:ee:ff`.
  final String? wolMac;

  /// Broadcast address of the server's network, e.g. `192.168.1.255`.
  final String? wolBroadcast;
  final int wolPort;

  /// The server's own network interface (used when it relays for others).
  final String? wolInterface;

  /// Identifies the network the server is on: the router's MAC address.
  final String? wolLanId;

  /// Servers chosen to send the magic packet; empty = every server on the
  /// same network.
  final List<String> wolRelayIds;

  /// Tools on this server that can send a magic packet for other servers.
  final List<String> wolTools;

  /// Wake-on-LAN setting of the card: ethtool flags (`g` = on, `d` = off) or
  /// the kernel wake-up setting (`enabled`/`disabled`); null = unknown.
  final String? wolArmed;

  /// The card found is wireless (Wake-on-LAN rarely works over Wi-Fi).
  final bool wolWireless;

  /// The user edited the MAC/broadcast; automatic detection keeps them.
  final bool wolManual;
  final DateTime? wolCheckedAt;

  /// Disks with their own meter (external drives). Null = automatic: USB
  /// drives get a meter when they are first seen.
  final List<DiskMeter>? diskMeters;

  final DateTime createdAt;
  final DateTime updatedAt;

  /// Ordered, de-duplicated list of addresses to try when connecting.
  List<String> get candidateAddresses {
    final out = <String>[];
    void add(String? a) {
      final v = a?.trim();
      if (v == null || v.isEmpty) return;
      if (!out.any((e) => e.toLowerCase() == v.toLowerCase())) out.add(v);
    }

    add(lastGoodAddress);
    add(host);
    add(tailscaleName);
    alternateAddresses.forEach(add);
    return out;
  }

  String get displayAddress => port == 22 ? host : '$host:$port';

  ServerConfig copyWith({
    String? name,
    String? host,
    int? port,
    String? username,
    AuthMethod? authMethod,
    String? keyId,
    bool clearKeyId = false,
    SudoMode? sudoMode,
    List<String>? alternateAddresses,
    String? lastGoodAddress,
    bool clearLastGoodAddress = false,
    String? tailscaleNodeId,
    String? tailscaleName,
    String? notes,
    List<String>? tags,
    int? sortOrder,
    bool? monitoringEnabled,
    String? wolMac,
    bool clearWolMac = false,
    String? wolBroadcast,
    bool clearWolBroadcast = false,
    int? wolPort,
    String? wolInterface,
    String? wolLanId,
    List<String>? wolRelayIds,
    List<String>? wolTools,
    String? wolArmed,
    bool? wolWireless,
    bool? wolManual,
    DateTime? wolCheckedAt,
    List<DiskMeter>? diskMeters,
    bool automaticDiskMeters = false,
    DateTime? updatedAt,
  }) {
    return ServerConfig(
      id: id,
      name: name ?? this.name,
      host: host ?? this.host,
      port: port ?? this.port,
      username: username ?? this.username,
      authMethod: authMethod ?? this.authMethod,
      keyId: clearKeyId ? null : (keyId ?? this.keyId),
      sudoMode: sudoMode ?? this.sudoMode,
      alternateAddresses: alternateAddresses ?? this.alternateAddresses,
      lastGoodAddress: clearLastGoodAddress ? null : (lastGoodAddress ?? this.lastGoodAddress),
      tailscaleNodeId: tailscaleNodeId ?? this.tailscaleNodeId,
      tailscaleName: tailscaleName ?? this.tailscaleName,
      notes: notes ?? this.notes,
      tags: tags ?? this.tags,
      sortOrder: sortOrder ?? this.sortOrder,
      monitoringEnabled: monitoringEnabled ?? this.monitoringEnabled,
      wolMac: clearWolMac ? null : (wolMac ?? this.wolMac),
      wolBroadcast: clearWolBroadcast ? null : (wolBroadcast ?? this.wolBroadcast),
      wolPort: wolPort ?? this.wolPort,
      wolInterface: wolInterface ?? this.wolInterface,
      wolLanId: wolLanId ?? this.wolLanId,
      wolRelayIds: wolRelayIds ?? this.wolRelayIds,
      wolTools: wolTools ?? this.wolTools,
      wolArmed: wolArmed ?? this.wolArmed,
      wolWireless: wolWireless ?? this.wolWireless,
      wolManual: wolManual ?? this.wolManual,
      wolCheckedAt: wolCheckedAt ?? this.wolCheckedAt,
      diskMeters: automaticDiskMeters ? null : (diskMeters ?? this.diskMeters),
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  Map<String, Object?> toRow() => {
        'id': id,
        'name': name,
        'host': host,
        'port': port,
        'username': username,
        'auth_method': authMethod.name,
        'key_id': keyId,
        'sudo_mode': sudoMode.name,
        'alt_addresses': jsonEncode(alternateAddresses),
        'last_good_address': lastGoodAddress,
        'tailscale_node_id': tailscaleNodeId,
        'tailscale_name': tailscaleName,
        'notes': notes,
        'tags': jsonEncode(tags),
        'sort_order': sortOrder,
        'monitoring_enabled': monitoringEnabled ? 1 : 0,
        'wol_mac': wolMac,
        'wol_broadcast': wolBroadcast,
        'wol_port': wolPort,
        'wol_iface': wolInterface,
        'wol_lan_id': wolLanId,
        'wol_relays': jsonEncode(wolRelayIds),
        'wol_tools': jsonEncode(wolTools),
        'wol_armed': wolArmed,
        'wol_wireless': wolWireless ? 1 : 0,
        'wol_manual': wolManual ? 1 : 0,
        'wol_checked_at': wolCheckedAt?.millisecondsSinceEpoch,
        'disk_meters': diskMeters == null ? null : jsonEncode([for (final d in diskMeters!) d.toJson()]),
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory ServerConfig.fromRow(Map<String, Object?> r) {
    List<String> list(Object? v) {
      if (v is! String || v.isEmpty) return const [];
      try {
        return (jsonDecode(v) as List).map((e) => e.toString()).toList();
      } catch (_) {
        return const [];
      }
    }

    return ServerConfig(
      id: r['id']! as String,
      name: r['name']! as String,
      host: r['host']! as String,
      port: (r['port'] as int?) ?? 22,
      username: r['username']! as String,
      authMethod: AuthMethod.parse(r['auth_method'] as String?),
      keyId: r['key_id'] as String?,
      sudoMode: SudoMode.parse(r['sudo_mode'] as String?),
      alternateAddresses: list(r['alt_addresses']),
      lastGoodAddress: r['last_good_address'] as String?,
      tailscaleNodeId: r['tailscale_node_id'] as String?,
      tailscaleName: r['tailscale_name'] as String?,
      notes: (r['notes'] as String?) ?? '',
      tags: list(r['tags']),
      sortOrder: (r['sort_order'] as int?) ?? 0,
      monitoringEnabled: (r['monitoring_enabled'] as int? ?? 1) == 1,
      wolMac: r['wol_mac'] as String?,
      wolBroadcast: r['wol_broadcast'] as String?,
      wolPort: (r['wol_port'] as int?) ?? 9,
      wolInterface: r['wol_iface'] as String?,
      wolLanId: r['wol_lan_id'] as String?,
      wolRelayIds: list(r['wol_relays']),
      wolTools: list(r['wol_tools']),
      wolArmed: r['wol_armed'] as String?,
      wolWireless: (r['wol_wireless'] as int? ?? 0) == 1,
      wolManual: (r['wol_manual'] as int? ?? 0) == 1,
      wolCheckedAt: r['wol_checked_at'] is int ? DateTime.fromMillisecondsSinceEpoch(r['wol_checked_at']! as int) : null,
      diskMeters: _meters(r['disk_meters']),
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
    );
  }

  static List<DiskMeter>? _meters(Object? v) {
    if (v is! String || v.isEmpty) return null;
    try {
      final list = jsonDecode(v);
      if (list is! List) return null;
      return [for (final e in list) ?DiskMeter.fromJson(e)];
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ServerConfig && other.id == id && other.updatedAt == updatedAt && other.lastGoodAddress == lastGoodAddress;

  @override
  int get hashCode => Object.hash(id, updatedAt, lastGoodAddress);
}

/// Metadata of an SSH key. The private key itself is only kept in secure
/// storage and never written to SQLite or logs.
@immutable
class SshKeyInfo {
  const SshKeyInfo({
    required this.id,
    required this.label,
    required this.keyType,
    required this.publicKey,
    required this.fingerprint,
    required this.hasPassphrase,
    required this.createdAt,
  });

  final String id;
  final String label;
  final String keyType;

  /// OpenSSH `authorized_keys` line.
  final String publicKey;

  /// `SHA256:...` fingerprint of the public key.
  final String fingerprint;
  final bool hasPassphrase;
  final DateTime createdAt;

  Map<String, Object?> toRow() => {
        'id': id,
        'label': label,
        'key_type': keyType,
        'public_key': publicKey,
        'fingerprint': fingerprint,
        'has_passphrase': hasPassphrase ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory SshKeyInfo.fromRow(Map<String, Object?> r) => SshKeyInfo(
        id: r['id']! as String,
        label: r['label']! as String,
        keyType: r['key_type']! as String,
        publicKey: r['public_key']! as String,
        fingerprint: r['fingerprint']! as String,
        hasPassphrase: (r['has_passphrase'] as int? ?? 0) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
      );
}
