import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';

/// What a user may see and do (1.6.0). The admin may do everything; for
/// every other user the admin ticks what is allowed.
///
/// Owner: "guest should only have access to scenes, devices, groups, echo,
/// apple tv in home, and in overview they can see clock, date, scenes, apple
/// tv controls, server status only, not anything more, apps they can see but
/// cannot open, server page they can see but cannot ingress into anything.
/// ... google acc data must not leak to guest".
enum Perm {
  // The start page.
  clock('Start page: clock and date', 'Start page'),
  weather('Start page and Weather page: weather', 'Start page'),
  google('Google: calendar, events and tasks', 'Start page'),
  medicines('Medicine log and Apple Health sleep', 'Start page'),
  messages('Messages, reminders and notifications', 'Start page'),
  scenesOverview('Start page: scenes', 'Start page'),
  appleTvOverview('Start page: Apple TV controls', 'Start page'),
  serverStatus('Start page: server status', 'Start page'),
  attention('Start page: needs attention (alerts)', 'Start page'),
  appsSee('Start page: web apps (see them)', 'Start page'),
  appsOpen('Web apps: open them', 'Start page'),
  shortcuts('Start page: Terminal, Files, Containers, Discover', 'Start page'),
  // The Home page.
  scenes('Home: scenes', 'Home'),
  devices('Home: devices (sockets, bulbs)', 'Home'),
  groups('Home: groups', 'Home'),
  echo('Home: Echo', 'Home'),
  appleTv('Home: Apple TV', 'Home'),
  homeSettings('Home: settings (devices, scenes, Home Assistant)', 'Home'),
  // Servers and the rest.
  serversSee('Servers page: see the servers', 'Servers'),
  serversOpen('Servers: open a server (details, terminal, files, containers, services)', 'Servers'),
  serversManage('Servers: add, change and remove servers', 'Servers'),
  files('Files', 'Other pages'),
  terminal('Terminal', 'Other pages'),
  docker('Docker', 'Other pages'),
  services('Services', 'Other pages'),
  monitoring('Monitoring', 'Other pages'),
  activity('Activity', 'Other pages'),
  music('Music', 'Other pages'),
  settings('Settings (all of them, also accounts and sync)', 'Other pages');

  const Perm(this.label, this.group);
  final String label;
  final String group;

  static Perm? tryParse(String v) => Perm.values.where((p) => p.name == v).firstOrNull;
}

/// The guest's permissions as the owner described them.
const guestPreset = {
  Perm.clock,
  Perm.scenesOverview,
  Perm.appleTvOverview,
  Perm.serverStatus,
  Perm.appsSee,
  Perm.scenes,
  Perm.devices,
  Perm.groups,
  Perm.echo,
  Perm.appleTv,
  Perm.serversSee,
};

/// A person who uses HomeOps on a device (1.6.0).
@immutable
class AppUser {
  const AppUser({required this.id, required this.name, this.admin = false, this.perms = const {}, this.avatar});

  /// The admin's id.
  static const adminId = 'admin';

  final String id;
  final String name;
  final bool admin;

  /// Allowed (the admin: everything).
  final Set<Perm> perms;

  /// Small square picture (PNG), null = initials.
  final Uint8List? avatar;

  bool can(Perm p) => admin || perms.contains(p);

  /// One or two letters for the round picture without a photo.
  String get initials {
    final parts = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    String take(String s, int n) => s.runes.take(n).map(String.fromCharCode).join();
    return (parts.length == 1 ? take(parts.first, 2) : take(parts.first, 1) + take(parts.last, 1)).toUpperCase();
  }

  AppUser copyWith({String? name, Set<Perm>? perms, Uint8List? avatar, bool clearAvatar = false}) =>
      AppUser(id: id, name: name ?? this.name, admin: admin, perms: perms ?? this.perms, avatar: clearAvatar ? null : (avatar ?? this.avatar));

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        if (admin) 'admin': true,
        if (!admin) 'perms': [for (final p in perms) p.name]..sort(),
        if (avatar != null) 'avatar': base64Encode(avatar!),
      };

  static AppUser? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['name'] is! String) return null;
    final perms = j['perms'];
    Uint8List? avatar;
    try {
      if (j['avatar'] is String) avatar = base64Decode(j['avatar']! as String);
    } catch (_) {}
    return AppUser(
      id: j['id']! as String,
      name: j['name']! as String,
      admin: j['admin'] == true,
      perms: perms is List ? {for (final p in perms) if (p is String) ?Perm.tryParse(p)} : const {},
      avatar: avatar,
    );
  }
}

/// The admin's sign-in (1.6.0): a user name and a password, kept only as a
/// salted PBKDF2-SHA256 hash (never the password itself).
@immutable
class AdminLogin {
  const AdminLogin({required this.username, required this.salt, required this.hash, this.iterations = defaultIterations});

  static const defaultIterations = 60000;

  final String username;
  final Uint8List salt;
  final Uint8List hash;
  final int iterations;

  /// A new sign-in for [username] / [password].
  static AdminLogin create(String username, String password, {int iterations = defaultIterations}) {
    final r = Random.secure();
    final salt = Uint8List.fromList(List<int>.generate(16, (_) => r.nextInt(256)));
    return AdminLogin(username: username.trim(), salt: salt, hash: derive(password, salt, iterations), iterations: iterations);
  }

  static Uint8List derive(String password, Uint8List salt, int iterations) {
    final d = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))..init(Pbkdf2Parameters(salt, iterations, 32));
    return d.process(Uint8List.fromList(utf8.encode(password)));
  }

  /// Whether [username] (any case, spaces around it ignored) and
  /// [password] are right. Compares in constant time.
  bool check(String username, String password) {
    if (username.trim().toLowerCase() != this.username.toLowerCase()) return false;
    final h = derive(password, salt, iterations);
    if (h.length != hash.length) return false;
    var diff = 0;
    for (var i = 0; i < h.length; i++) {
      diff |= h[i] ^ hash[i];
    }
    return diff == 0;
  }

  Map<String, Object?> toJson() => {'user': username, 'salt': base64Encode(salt), 'hash': base64Encode(hash), 'n': iterations};

  static AdminLogin? fromJson(Object? j) {
    if (j is! Map || j['user'] is! String || j['salt'] is! String || j['hash'] is! String) return null;
    try {
      return AdminLogin(
        username: j['user']! as String,
        salt: base64Decode(j['salt']! as String),
        hash: base64Decode(j['hash']! as String),
        iterations: j['n'] is int ? j['n']! as int : defaultIterations,
      );
    } catch (_) {
      return null;
    }
  }
}
