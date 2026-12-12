import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/sync/google_auth.dart';
import 'package:homeops/services/sync/sync_crypto.dart';
import 'package:homeops/services/sync/sync_service.dart';
import 'package:homeops/services/sync/sync_store.dart';
import 'package:homeops/services/users/user_service.dart';

/// Google Drive's stand-in, which can be "offline". Nothing reaches Google.
class _Drive extends MemorySyncStore {
  bool offline = false;

  @override
  Future<List<SyncFile>> list() async {
    if (offline) throw const SyncStoreException('No connection (test).');
    return super.list();
  }
}

Uint8List _json(Object o) => Uint8List.fromList(utf8.encode(jsonEncode(o)));

/// 1.8.0 (owner): "forgot password options for signin - currently there is
/// no way to recover if admin forgets his password, we have to fix it".
/// The sync passphrase shows that it is the owner.
void main() {
  late AppServices s;
  late _Drive drive;

  setUp(() async {
    drive = _Drive();
    s = AppServices.forTesting(
      secrets: MemorySecretStore(),
      googleConfig: GoogleOAuthConfig(clientId: 'test-client', clientSecret: 'test-secret'),
      syncStore: (_) => drive,
    );
    // Signed in to Google (a stand-in token).
    await s.secrets.write(GoogleAuth.refreshKey, 'test-refresh-token');
  });
  tearDown(() => s.dispose());

  /// Sync set up on another device: its description file on "Drive", and
  /// this device unlocked with it.
  Future<Uint8List> setUpSync(String passphrase) async {
    final (meta, key) = await SyncMeta.create(passphrase);
    await drive.upload(SyncMeta.fileName, _json(meta.toJson()));
    await s.secrets.write(SyncService.dataKeyName, base64.encode(key));
    return key;
  }

  test('the passphrase is checked with Google Drive; a copy kept on the device checks it offline', () async {
    const pass = 'correct horse battery staple';
    await setUpSync(pass);
    expect(await s.sync.checkPassphrase(''), PassphraseCheck.wrong);
    expect(await s.sync.checkPassphrase('wrong horse battery staple'), PassphraseCheck.wrong);
    expect(await s.sync.checkPassphrase(pass), PassphraseCheck.right);
    expect(await s.secrets.read(SyncService.metaCopyName), isNotNull, reason: 'the copy is kept');
    expect(await s.secrets.read(SyncService.metaCopyName), isNot(contains(pass)));
    drive.offline = true;
    expect(await s.sync.checkPassphrase(pass), PassphraseCheck.right, reason: 'offline: the copy decides');
    expect(await s.sync.checkPassphrase('wrong horse battery staple'), PassphraseCheck.wrong);
  });

  test('a passphrase changed on another device counts; offline with no copy it cannot tell; no synced data: nothing to check', () async {
    final key = await setUpSync('the first passphrase');
    expect(await s.sync.checkPassphrase('the first passphrase'), PassphraseCheck.right);
    // Changed on another device: the same data key, a new description file.
    final next = await SyncMeta.rewrap(key, 'the second passphrase');
    await drive.upload(SyncMeta.fileName, _json(next.toJson()), existingId: drive.files.keys.single);
    expect(await s.sync.checkPassphrase('the first passphrase'), PassphraseCheck.wrong);
    drive.offline = true;
    expect(await s.sync.checkPassphrase('the second passphrase'), PassphraseCheck.right, reason: 'the copy follows Drive');
    // A device set up before 1.8.0, offline: no copy yet.
    await s.secrets.delete(SyncService.metaCopyName);
    expect(await s.sync.checkPassphrase('the second passphrase'), PassphraseCheck.offline);
    // The synced data was deleted on another device.
    drive.offline = false;
    drive.files.clear();
    expect(await s.sync.checkPassphrase('the second passphrase'), PassphraseCheck.noSync);
    expect(await s.secrets.read(SyncService.metaCopyName), isNull);
  });

  test('a new admin password needs the sync passphrase; then the new one works and the old one does not', () async {
    const pass = 'correct horse battery staple';
    expect(await s.sync.canCheckPassphrase(), isFalse, reason: 'nothing to check against yet');
    await setUpSync(pass);
    await s.users.setAdmin(name: 'Owner', username: 'owner', password: 'old-password');
    s.users.logOut();
    expect(s.users.read().choosing, isTrue);
    Future<String?> reset(String passphrase, {String user = 'owner2', String password = 'new-password'}) =>
        s.users.resetAdmin(passphrase: passphrase, username: user, password: password, check: s.sync.checkPassphrase);
    expect(await reset(pass, password: 'short'), contains('6'));
    expect(await reset(pass, user: 'o'), contains('2 letters'));
    expect(await reset('not the passphrase at all'), 'That is not the sync passphrase.');
    expect(s.users.read().choosing, isTrue, reason: 'still nobody');
    expect(await s.users.signInAdmin('owner', 'old-password'), isTrue, reason: 'unchanged');
    s.users.logOut();
    expect(await s.sync.canCheckPassphrase(), isTrue);
    expect(await reset(pass), isNull);
    final st = s.users.read();
    expect(st.current.admin, isTrue, reason: 'the admin on this device now');
    expect(st.admin.name, 'Owner', reason: 'the name stays');
    expect(st.login!.username, 'owner2');
    s.users.logOut();
    expect(await s.users.signInAdmin('owner2', 'old-password'), isFalse);
    expect(await s.users.signInAdmin('owner2', 'new-password'), isTrue);
    expect(s.shared.get(UserService.loginKey), isNot(contains('new-password')), reason: 'only the hash is kept (and synced)');
  });

  test('without sync there is nothing to check: the explanation, and the password stays', () async {
    final plain = AppServices.forTesting();
    addTearDown(plain.dispose);
    await plain.users.setAdmin(name: 'Owner', username: 'owner', password: 'old-password');
    expect(await plain.sync.canCheckPassphrase(), isFalse);
    expect(await plain.sync.checkPassphrase('anything at all'), PassphraseCheck.noSync);
    final err = await plain.users.resetAdmin(passphrase: 'anything at all', username: 'owner', password: 'new-password', check: plain.sync.checkPassphrase);
    expect(err, UserService.forgotWithoutSync);
    expect(await plain.users.signInAdmin('owner', 'old-password'), isTrue);
  });
}
