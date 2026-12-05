import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_log.dart';
import '../../data/companion_repository.dart';
import '../../data/repositories.dart';
import '../../data/users.dart';

/// Who uses HomeOps on this device, right now (1.6.0).
@immutable
class UsersState {
  const UsersState({required this.users, required this.login, required this.currentId});

  /// Everyone, the admin first.
  final List<AppUser> users;

  /// The admin's sign-in; null = not set up (then HomeOps is the admin's,
  /// open, as before 1.6.0).
  final AdminLogin? login;

  /// The id stored on this device ('' = nobody chosen).
  final String currentId;

  /// Users are set up: the admin has a password.
  bool get enabled => login != null;

  AppUser get admin => users.firstWhere((u) => u.admin, orElse: () => const AppUser(id: AppUser.adminId, name: 'Admin', admin: true));

  /// "Who is using HomeOps?" is shown: users are set up and nobody (or a
  /// user that was removed) is chosen on this device. Never the admin then.
  bool get choosing => enabled && !users.any((u) => u.id == currentId);

  /// The user now: without users set up, the admin; while choosing, nobody
  /// (no permissions at all).
  AppUser get current {
    if (!enabled) return admin;
    return users.where((u) => u.id == currentId).firstOrNull ?? const AppUser(id: '', name: 'Nobody');
  }

  bool can(Perm p) => current.can(p);
}

/// Users of HomeOps (1.6.0): the admin, who may do everything, and the
/// people the admin adds (for example his wife), each with what the admin
/// allows them. The list and the admin's sign-in are shared settings (synced
/// to his other devices, end-to-end encrypted); who is using a device right
/// now is kept on that device only.
///
/// Owner: "Admin user can login using a id and password, once moved to guest
/// user the access to admin gets revoked again. google acc data must not leak
/// to guest. give ability to set admin username, profile pic".
class UserService {
  UserService({required SharedSettings shared, required SettingsRepository local}) : _shared = shared, _local = local;

  final SharedSettings _shared;
  final SettingsRepository _local;
  final StreamController<int> _ticks = StreamController.broadcast();
  var _n = 0;

  /// Shared: the users (JSON list); the admin's sign-in (JSON).
  static const usersKey = 'users.list';
  static const loginKey = 'users.adminLogin';

  /// Local: the id of the user on this device.
  static const currentKey = 'users.current';

  /// Ticks when this device's user changes (shared changes tick the shared
  /// settings provider).
  Stream<int> get ticks => _ticks.stream;

  void _bump() {
    if (!_ticks.isClosed) _ticks.add(++_n);
  }

  UsersState read() {
    final users = <AppUser>[];
    try {
      final j = jsonDecode(_shared.get(usersKey) ?? '[]');
      if (j is List) {
        for (final u in j) {
          final user = AppUser.fromJson(u);
          if (user != null && !users.any((x) => x.id == user.id)) users.add(user);
        }
      }
    } catch (_) {}
    // Exactly one admin, always first.
    final admin = users.where((u) => u.id == AppUser.adminId).firstOrNull;
    users.removeWhere((u) => u.id == AppUser.adminId || u.admin);
    users.insert(0, AppUser(id: AppUser.adminId, name: admin?.name ?? 'Admin', admin: true, avatar: admin?.avatar));
    AdminLogin? login;
    try {
      login = AdminLogin.fromJson(jsonDecode(_shared.get(loginKey) ?? 'null'));
    } catch (_) {}
    return UsersState(users: List.unmodifiable(users), login: login, currentId: _local.all()[currentKey] ?? AppUser.adminId);
  }

  AppUser get current => read().current;
  bool can(Perm p) => read().can(p);

  void _saveUsers(List<AppUser> users) => _shared.set(usersKey, jsonEncode([for (final u in users) u.toJson()]));

  /// Sets up (or changes) the admin's name, user name and password. With
  /// users set up already, [oldPassword] must be right.
  Future<String?> setAdmin({required String name, required String username, required String password, String? oldPassword}) async {
    final s = read();
    if (name.trim().isEmpty) return 'Give the admin a name.';
    if (username.trim().length < 2) return 'Choose a user name (at least 2 letters).';
    if (password.length < 6) return 'Choose a password of at least 6 characters.';
    if (s.enabled && !(await _check(s.login!, s.login!.username, oldPassword ?? ''))) return 'The current password is not right.';
    final login = await _off(() => AdminLogin.create(username, password));
    _saveUsers([s.admin.copyWith(name: name.trim()), ...s.users.where((u) => !u.admin)]);
    _shared.set(loginKey, jsonEncode(login.toJson()));
    // The one who set it up is the admin on this device.
    _local.set(currentKey, AppUser.adminId);
    log.i('users', 'Admin sign-in ${s.enabled ? 'changed' : 'set up'}');
    _bump();
    return null;
  }

  /// Changes only the admin's name (no password needed while admin).
  void renameAdmin(String name) {
    final s = read();
    if (!s.current.admin || name.trim().isEmpty) return;
    _saveUsers([s.admin.copyWith(name: name.trim()), ...s.users.where((u) => !u.admin)]);
  }

  static Future<bool> _check(AdminLogin login, String username, String password) => _off(() => login.check(username, password));

  /// The slow PBKDF2 off the UI thread (a browser has no isolates for Dart:
  /// there it runs on the page, 1.7.0 HomeOps Web).
  static Future<T> _off<T>(T Function() f) => kIsWeb ? Future(f) : Isolate.run(f);

  /// The admin signs in on this device.
  Future<bool> signInAdmin(String username, String password) async {
    final s = read();
    final login = s.login;
    if (login == null) return true;
    final ok = await _check(login, username, password);
    if (ok) {
      _local.set(currentKey, AppUser.adminId);
      log.i('users', 'Admin signed in on this device');
      _bump();
    } else {
      log.w('users', 'A wrong admin sign-in on this device');
    }
    return ok;
  }

  /// Switches this device to [id] (not the admin: that needs
  /// [signInAdmin]). The admin's access is gone until the admin signs in
  /// again.
  bool switchTo(String id) {
    final s = read();
    final u = s.users.where((x) => x.id == id && !x.admin).firstOrNull;
    if (u == null) return false;
    _local.set(currentKey, u.id);
    log.i('users', 'This device switched to "${u.name}"');
    _bump();
    return true;
  }

  /// Back to "Who is using HomeOps?" (users set up).
  void logOut() {
    if (!read().enabled) return;
    _local.set(currentKey, '');
    _bump();
  }

  /// Adds or changes a user (admin only; the admin's own entry is changed
  /// with [setAdmin] / [renameAdmin] / [setAvatar]).
  String? saveUser(AppUser user) {
    final s = read();
    if (!s.current.admin) return 'Only the admin can do this.';
    if (!s.enabled) return 'Set up the admin\'s user name and password first.';
    if (user.admin || user.id == AppUser.adminId) return 'That is the admin.';
    if (user.name.trim().isEmpty) return 'Give the user a name.';
    final list = [...s.users];
    final i = list.indexWhere((u) => u.id == user.id);
    if (i >= 0) {
      list[i] = user;
    } else {
      list.add(user);
    }
    _saveUsers(list);
    return null;
  }

  /// A new user with [perms] (the guest preset by default).
  AppUser newUser(String name, {Set<Perm> perms = guestPreset}) => AppUser(id: const Uuid().v4(), name: name.trim(), perms: perms);

  /// Removes a user (admin only). A device that used them shows "Who is
  /// using HomeOps?" (never the admin).
  bool deleteUser(String id) {
    final s = read();
    if (!s.current.admin || id == AppUser.adminId) return false;
    _saveUsers([for (final u in s.users) if (u.id != id) u]);
    return true;
  }

  /// A user's picture ([png] null = initials). The admin changes anyone's;
  /// a user only their own.
  bool setAvatar(String id, Uint8List? png) {
    final s = read();
    if (!s.current.admin && s.current.id != id) return false;
    _saveUsers([
      for (final u in s.users)
        if (u.id == id) (png == null ? u.copyWith(clearAvatar: true) : u.copyWith(avatar: png)) else u,
    ]);
    return true;
  }

  /// Turns users off again: the admin's sign-in and the other users are
  /// removed (admin only, with the password).
  Future<bool> disable(String password) async {
    final s = read();
    if (!s.enabled || !s.current.admin) return false;
    if (!await _check(s.login!, s.login!.username, password)) return false;
    _shared.set(loginKey, '');
    _saveUsers([s.admin]);
    _local.set(currentKey, AppUser.adminId);
    _bump();
    return true;
  }

  void dispose() => _ticks.close();
}
