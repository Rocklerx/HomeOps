import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/app.dart';
import 'package:homeops/data/layout_prefs.dart';
import 'package:homeops/data/medication_repository.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/sync/google_auth.dart';
import 'package:homeops/services/sync/sync_crypto.dart';
import 'package:homeops/services/sync/sync_service.dart';
import 'package:homeops/services/sync/sync_store.dart';
import 'package:homeops/services/users/user_service.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/neon/glass.dart';
import 'package:homeops/ui/screens/medication_screen.dart';
import 'package:homeops/ui/screens/morning_view.dart';
import 'package:homeops/ui/screens/night_clock.dart';
import 'package:homeops/ui/screens/users_screen.dart';
import 'package:material_ui/material_ui.dart';

const _phone = Size(412, 900);

Future<void> _settle(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Lets real time pass (key derivation runs in isolates) until [done].
Future<void> _waitFor(WidgetTester tester, bool Function() done, {int seconds = 40}) async {
  for (var i = 0; i < seconds * 4 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<AppServices> _pump(WidgetTester tester, {required Future<void> Function(AppServices s) seed, AppServices? services}) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1.0;
  final s = services ?? AppServices.forTesting();
  await tester.runAsync(() => seed(s));
  await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
  await _settle(tester);
  return s;
}

Future<void> _unmount(WidgetTester tester, AppServices s) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
  s.dispose();
  tester.view.reset();
}

Set<String> _tabs(WidgetTester tester) => {
      for (final l in const ['Overview', 'Home', 'Servers', 'Files', 'More', 'Settings', 'Terminal'])
        if (find.descendant(of: find.byType(GlassTabBar), matching: find.text(l)).evaluate().isNotEmpty) l,
    };

/// 1.6.0: users (owner: "guest should only have access to scenes, devices,
/// groups, echo, apple tv in home, and in overview they can see clock,
/// date, scenes, apple tv controls, server status only ... google acc data
/// must not leak to guest").
void main() {
  testWidgets('the guest sees the start page, Home and Servers only; the admin\'s things are gone', (tester) async {
    final s = await _pump(tester, seed: (s) async {
      await s.users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
      s.medications.create(name: 'Test medicine', slots: const [DoseSlot.morning, DoseSlot.night]);
      final server = s.newServer(name: 'lab', host: '192.168.1.10', username: 'admin', authMethod: AuthMethod.password);
      s.saveServer(server, isNew: true);
      final guest = s.users.newUser('Guest');
      s.users.saveUser(guest);
      s.users.switchTo(guest.id);
    });
    expect(_tabs(tester), {'Overview', 'Home', 'Servers'}, reason: 'no Files, no More (nothing more for the guest)');
    // The round picture instead of "Add server"; no bell (messages).
    expect(find.bySemanticsLabel('Guest, account menu'), findsOneWidget);
    expect(find.text('Add server'), findsNothing);
    expect(find.byTooltip('Messages'), findsNothing);
    // No medicine log, no reminders.
    expect(find.textContaining('Medicine'), findsNothing);
    expect(find.textContaining('Test medicine'), findsNothing);
    // Servers: seen, not opened, not added.
    await tester.tap(find.descendant(of: find.byType(GlassTabBar), matching: find.text('Servers')));
    await _settle(tester);
    expect(find.text('lab'), findsWidgets);
    expect(find.widgetWithText(FilledButton, 'Add'), findsNothing);
    expect(find.byTooltip('Server actions'), findsNothing);
    await tester.tap(find.text('lab').first);
    await _settle(tester);
    expect(find.text('Overview').hitTestable(), findsWidgets, reason: 'still the tab bar: no server page opened');
    await _unmount(tester, s);
  });

  testWidgets('log out shows "Who is using HomeOps?"; the guest starts with one tap; the admin needs the password', (tester) async {
    final s = await _pump(tester, seed: (s) async {
      await s.users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
      s.users.saveUser(s.users.newUser('Guest'));
    });
    expect(_tabs(tester), containsAll(['Overview', 'Files', 'More']), reason: 'the admin sees everything');
    s.users.logOut();
    await _settle(tester);
    expect(find.text('Who is using HomeOps?'), findsOneWidget);
    expect(find.byType(GlassTabBar), findsNothing);
    await tester.tap(find.bySemanticsLabel('Guest'));
    await _settle(tester);
    expect(find.text('Who is using HomeOps?'), findsNothing);
    expect(_tabs(tester), isNot(contains('Files')));
    s.users.logOut();
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel('Owner, admin, sign in'));
    await _settle(tester);
    expect(find.text('Admin sign-in'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'User name'), 'owner');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'wrong');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await _settle(tester);
    expect(find.text('The user name or the password is not right.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'secret-pass');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await _settle(tester);
    expect(find.text('Who is using HomeOps?'), findsNothing);
    expect(_tabs(tester), containsAll(['Overview', 'Files', 'More']));
    await _unmount(tester, s);
  });

  // 1.8.0 (owner): "forgot password options for signin - currently there is
  // no way to recover if admin forgets his password, we have to fix it".
  testWidgets('"Forgot password?" on the admin sign-in: the sync passphrase, then a new password', (tester) async {
    const pass = 'correct horse battery staple';
    final drive = MemorySyncStore();
    final s = await _pump(
      tester,
      services: AppServices.forTesting(
        secrets: MemorySecretStore(),
        googleConfig: GoogleOAuthConfig(clientId: 'test-client', clientSecret: 'test-secret'),
        syncStore: (_) => drive,
      ),
      seed: (s) async {
        // Sync set up: signed in (a stand-in token), the description file
        // on the stand-in Drive, its copy and the data key on this device.
        await s.secrets.write(GoogleAuth.refreshKey, 'test-refresh-token');
        final (meta, key) = await SyncMeta.create(pass);
        await drive.upload(SyncMeta.fileName, Uint8List.fromList(utf8.encode(jsonEncode(meta.toJson()))));
        await s.secrets.write(SyncService.metaCopyName, jsonEncode(meta.toJson()));
        await s.secrets.write(SyncService.dataKeyName, base64.encode(key));
        await s.users.setAdmin(name: 'Owner', username: 'owner', password: 'old-password');
        s.users.saveUser(s.users.newUser('Guest'));
        s.users.logOut();
      },
    );
    expect(find.text('Who is using HomeOps?'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Owner, admin, sign in'));
    await _settle(tester);
    await tester.tap(find.text('Forgot password?'));
    await _settle(tester);
    expect(find.text('Forgot the admin password'), findsOneWidget);
    final passphrase = find.widgetWithText(TextField, 'Sync passphrase');
    expect(passphrase, findsOneWidget);
    expect(find.widgetWithText(TextField, 'owner'), findsOneWidget, reason: 'the user name is shown (and can be changed)');
    await tester.enterText(passphrase, 'not the passphrase');
    await tester.enterText(find.widgetWithText(TextField, 'New password (at least 6)'), 'new-password');
    await tester.enterText(find.widgetWithText(TextField, 'New password again'), 'new-password');
    await tester.tap(find.widgetWithText(FilledButton, 'Set the new password'));
    await _waitFor(tester, () => find.text('That is not the sync passphrase.').evaluate().isNotEmpty);
    expect(find.text('That is not the sync passphrase.'), findsOneWidget);
    await tester.enterText(passphrase, pass);
    await tester.tap(find.widgetWithText(FilledButton, 'Set the new password'));
    await _waitFor(tester, () => find.text('Who is using HomeOps?').evaluate().isEmpty);
    await _settle(tester);
    expect(find.text('Who is using HomeOps?'), findsNothing, reason: 'the admin is signed in');
    expect(_tabs(tester), containsAll(['Overview', 'Files', 'More']));
    s.users.logOut();
    expect(await tester.runAsync(() => s.users.signInAdmin('owner', 'old-password')), isFalse);
    expect(await tester.runAsync(() => s.users.signInAdmin('owner', 'new-password')), isTrue);
    await _settle(tester);
    await _unmount(tester, s);
  });

  testWidgets('"Forgot password?" on a device without sync says what can be done instead', (tester) async {
    final s = await _pump(tester, seed: (s) async {
      await s.users.setAdmin(name: 'Owner', username: 'owner', password: 'old-password');
      s.users.logOut();
    });
    await tester.tap(find.bySemanticsLabel('Owner, admin, sign in'));
    await _settle(tester);
    await tester.tap(find.text('Forgot password?'));
    await _settle(tester);
    expect(find.text(UserService.forgotWithoutSync), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Sync passphrase'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await _settle(tester);
    expect(find.text('Who is using HomeOps?'), findsOneWidget, reason: 'nothing changed');
    await _unmount(tester, s);
  });

  testWidgets('the tab bar follows the owner\'s order', (tester) async {
    final s = await _pump(tester, seed: (s) async {
      s.shared.set(LayoutPrefs.key, const LayoutPrefs(nav: ['home', 'files', 'overview'], tabCount: 3).encode());
    });
    final bar = find.byType(GlassTabBar);
    double x(String l) => tester.getCenter(find.descendant(of: bar, matching: find.text(l))).dx;
    expect(x('Home'), lessThan(x('Files')));
    expect(x('Files'), lessThan(x('Overview')));
    expect(_tabs(tester).contains('Servers'), isFalse, reason: 'Servers is in More now');
    await _unmount(tester, s);
  });

  test('the user menu widget exists for the start page', () {
    expect(const UserMenuButton(), isA<Widget>());
  });

  // Scenes open these pages for whoever runs them (Good morning, Good night).
  Future<void> scenePages(WidgetTester tester, {required bool guest}) async {
    final s = await _pump(tester, seed: (s) async {
      s.companionRepo.ensureDefaults();
      s.medications.create(name: 'Test medicine', slots: const [DoseSlot.morning, DoseSlot.night]);
      if (guest) {
        await s.users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
        final g = s.users.newUser('Guest');
        s.users.saveUser(g);
        s.users.switchTo(g.id);
      }
    });
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const MorningViewScreen())));
    await _settle(tester);
    expect(find.byType(MorningViewScreen), findsOneWidget);
    expect(find.text('Calendar'), guest ? findsNothing : findsWidgets);
    expect(find.text('Tasks'), guest ? findsNothing : findsWidgets);
    expect(find.byType(MedicationCard), guest ? findsNothing : findsOneWidget);
    if (guest) expect(find.textContaining('Test medicine'), findsNothing);
    nav.pop();
    await _settle(tester);
    unawaited(nav.push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const NightClockScreen())));
    await _settle(tester);
    expect(find.byType(NightClockScreen), findsOneWidget);
    expect(find.textContaining('First reminder'), guest ? findsNothing : findsOneWidget, reason: 'tomorrow 09:30: the morning tablets');
    nav.pop();
    await _settle(tester);
    await _unmount(tester, s);
  }

  testWidgets('Good morning and the night clock show a guest no Google, medicine or reminder data', (tester) => scenePages(tester, guest: true));
  testWidgets('... and the admin all of it', (tester) => scenePages(tester, guest: false));
}
