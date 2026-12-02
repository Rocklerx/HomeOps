import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/companion_repository.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/data/users.dart';
import 'package:homeops/services/users/user_service.dart';

/// 1.6.0: users. "Admin user can login using a id and password, once moved
/// to guest user the access to admin gets revoked again. google acc data
/// must not leak to guest."
void main() {
  late AppDatabase db;
  late UserService users;

  setUp(() {
    db = AppDatabase.inMemory();
    users = UserService(shared: SharedSettings(db), local: SettingsRepository(db));
  });

  tearDown(() {
    users.dispose();
    db.close();
  });

  test('without users set up, HomeOps is the admin\'s, as before', () {
    final s = users.read();
    expect(s.enabled, isFalse);
    expect(s.choosing, isFalse);
    expect(s.current.admin, isTrue);
    expect(Perm.values.every(s.can), isTrue);
    expect(users.saveUser(users.newUser('Guest')), contains('password'), reason: 'other users only after the admin has a password');
  });

  test('the admin sets up a sign-in; the password is never stored', () async {
    expect(await users.setAdmin(name: 'Owner', username: 'owner', password: 'short'), contains('6'));
    expect(await users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass'), isNull);
    final s = users.read();
    expect(s.enabled, isTrue);
    expect(s.admin.name, 'Owner');
    expect(s.current.admin, isTrue, reason: 'who set it up stays the admin here');
    final stored = SharedSettings(db).get(UserService.loginKey)!;
    expect(stored, isNot(contains('secret-pass')));
    expect(s.login!.check(' Owner ', 'secret-pass'), isTrue, reason: 'user name in any case');
    expect(s.login!.check('owner', 'Secret-pass'), isFalse);
    expect(await users.setAdmin(name: 'Owner', username: 'owner', password: 'new-pass-1', oldPassword: 'wrong'), contains('not right'));
  });

  test('switching to the guest takes the admin\'s access away until the password', () async {
    await users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
    final guest = users.newUser('Guest');
    expect(users.saveUser(guest), isNull);
    expect(guest.perms, guestPreset);
    expect(users.switchTo(guest.id), isTrue);
    var s = users.read();
    expect(s.current.name, 'Guest');
    // What the owner described, and nothing of Google, medicines, messages.
    for (final p in const [Perm.clock, Perm.scenesOverview, Perm.appleTvOverview, Perm.serverStatus, Perm.appsSee, Perm.scenes, Perm.devices, Perm.groups, Perm.echo, Perm.appleTv, Perm.serversSee]) {
      expect(s.can(p), isTrue, reason: p.name);
    }
    for (final p in const [Perm.google, Perm.medicines, Perm.messages, Perm.appsOpen, Perm.serversOpen, Perm.serversManage, Perm.settings, Perm.homeSettings, Perm.terminal, Perm.files]) {
      expect(s.can(p), isFalse, reason: p.name);
    }
    // The guest cannot change users or make themselves admin.
    expect(users.saveUser(guest.copyWith(perms: Perm.values.toSet())), contains('admin'));
    expect(users.deleteUser(guest.id), isFalse);
    expect(users.switchTo(AppUser.adminId), isFalse, reason: 'the admin only with the password');
    expect(await users.signInAdmin('owner', 'wrong'), isFalse);
    expect(users.read().current.name, 'Guest');
    expect(await users.signInAdmin('owner', 'secret-pass'), isTrue);
    s = users.read();
    expect(s.current.admin, isTrue);
  });

  test('log out: "Who is using HomeOps?", with no permissions at all meanwhile', () async {
    await users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
    users.logOut();
    final s = users.read();
    expect(s.choosing, isTrue);
    expect(Perm.values.any(s.can), isFalse);
  });

  test('a removed user\'s device asks who is using it, never falls back to the admin', () async {
    await users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
    final guest = users.newUser('Guest');
    users.saveUser(guest);
    expect(users.deleteUser(guest.id), isTrue);
    // This device was handed to the guest before (as on another device,
    // which gets the removal with the sync).
    SettingsRepository(db).set(UserService.currentKey, guest.id);
    final s = users.read();
    expect(s.choosing, isTrue);
    expect(s.current.admin, isFalse);
  });

  test('users and pictures are kept as text (synced); the admin is always first', () async {
    await users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
    final w = users.newUser('Wife', perms: {Perm.scenes, Perm.music});
    users.saveUser(w);
    expect(users.setAvatar(w.id, null), isTrue);
    final again = UserService(shared: SharedSettings(db), local: SettingsRepository(db)).read();
    expect(again.users.map((u) => u.name), ['Owner', 'Wife']);
    expect(again.users.last.perms, {Perm.scenes, Perm.music});
    expect(const AppUser(id: 'x', name: 'Anna Maria Smith').initials, 'AS');
    expect(const AppUser(id: 'x', name: 'guest').initials, 'GU');
  });

  test('users can be turned off again with the password', () async {
    await users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
    users.saveUser(users.newUser('Guest'));
    expect(await users.disable('wrong'), isFalse);
    expect(await users.disable('secret-pass'), isTrue);
    final s = users.read();
    expect(s.enabled, isFalse);
    expect(s.users, hasLength(1));
    expect(s.current.admin, isTrue);
  });
}
