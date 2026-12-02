import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/app.dart';
import 'package:homeops/models/host_key.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/neon/glass.dart';
import 'package:homeops/ui/theme.dart';
import 'package:homeops/ui/widgets/host_key_dialog.dart';
import 'package:material_ui/material_ui.dart';

const desktop = Size(1400, 900);
const phone = Size(400, 860);

/// Pumps a few frames; the app has periodic work, so pumpAndSettle would
/// never return.
Future<void> settle(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<AppServices> pumpApp(WidgetTester tester, Size size, {void Function(AppServices s)? seed}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  final s = AppServices.forTesting();
  seed?.call(s);
  await tester.pumpWidget(ProviderScope(
    overrides: [servicesProvider.overrideWithValue(s)],
    child: const HomeOpsApp(),
  ));
  await settle(tester);
  return s;
}

Future<void> unmount(WidgetTester tester, AppServices s) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
  s.dispose();
  tester.view.reset();
}

ServerConfig seedServer(AppServices s, String name, String host) {
  final server = s.newServer(name: name, host: host, username: 'admin', authMethod: AuthMethod.password);
  s.saveServer(server, isNew: true);
  return server;
}

void main() {
  testWidgets('desktop layout shows the full sidebar and empty states', (tester) async {
    final s = await pumpApp(tester, desktop);
    // 1.5.0: the owner's order, Services after Activity.
    final order = ['Overview', 'Home', 'Servers', 'Files', 'Terminal', 'Monitoring', 'Docker', 'Activity', 'Services', 'Settings'];
    for (final label in order) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    for (var i = 1; i < order.length; i++) {
      expect(tester.getCenter(find.text(order[i]).first).dy, greaterThan(tester.getCenter(find.text(order[i - 1]).first).dy), reason: '${order[i - 1]} before ${order[i]}');
    }
    expect(find.text('Weather'), findsNothing);
    expect(find.byType(GlassTabBar), findsNothing);
    expect(find.text('Add a server'), findsOneWidget);

    await tester.tap(find.text('Servers').first);
    await settle(tester);
    expect(find.text('No servers yet'), findsOneWidget);

    await tester.tap(find.text('Docker').first);
    await settle(tester);
    expect(find.text('Add a server to manage its containers.'), findsOneWidget);
    await unmount(tester, s);
  });

  testWidgets('phone layout uses bottom navigation with a More page', (tester) async {
    final s = await pumpApp(tester, phone);
    final nav = find.byType(GlassTabBar);
    expect(nav, findsOneWidget);
    // 1.5.0, the owner's order: Overview, Home, Servers, Files (then More).
    for (final label in ['Overview', 'Home', 'Servers', 'Files', 'More']) {
      expect(find.descendant(of: nav, matching: find.text(label)), findsOneWidget, reason: label);
    }
    double x(String label) => tester.getCenter(find.descendant(of: nav, matching: find.text(label))).dx;
    expect(x('Overview') < x('Home') && x('Home') < x('Servers') && x('Servers') < x('Files') && x('Files') < x('More'), isTrue);
    for (final label in ['Docker', 'Services', 'Weather', 'Messages']) {
      expect(find.descendant(of: nav, matching: find.text(label)), findsNothing, reason: label);
    }

    await tester.tap(find.descendant(of: nav, matching: find.text('More')));
    await settle(tester);
    // Terminal, Monitoring, Docker, Activity, then Services and Settings;
    // Weather and Messages are not listed (Today / the bell open them).
    final order = ['Terminal', 'Monitoring', 'Docker', 'Activity', 'Services', 'Settings'];
    for (final label in order) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    Offset at(String label) => tester.getCenter(find.text(label).last);
    for (var i = 1; i < order.length; i++) {
      final a = at(order[i - 1]), b = at(order[i]);
      expect(b.dy > a.dy + 1 || (b.dy - a.dy).abs() <= 1 && b.dx > a.dx, isTrue, reason: '${order[i - 1]} before ${order[i]}');
    }
    expect(find.text('Weather'), findsNothing);
    await tester.tap(find.text('Settings').last);
    await settle(tester);
    expect(find.text('Stored on this device only'), findsOneWidget);
    await unmount(tester, s);
  });

  // Found in 1.6.0 testing: on a phone, More -> Medicines (from Overview)
  // opened the history below the More page, so nothing seemed to happen.
  testWidgets('phone: More -> Medicines shows the medicine history and closes the More page', (tester) async {
    final s = await pumpApp(tester, phone);
    await tester.tap(find.descendant(of: find.byType(GlassTabBar), matching: find.text('More')));
    await settle(tester);
    expect(find.text('Monitoring'), findsOneWidget);
    await tester.tap(find.text('Medicines').last);
    await settle(tester, frames: 12);
    expect(find.text('Last 30 days · tap a day to fill it in or change it'), findsOneWidget);
    expect(find.text('Monitoring'), findsNothing, reason: 'the More page is closed');
    await unmount(tester, s);
  });

  // 1.3.1: Settings was one long list; it is now grouped in tabs.
  testWidgets('settings are grouped in tabs; a tab shows only its own group', (tester) async {
    final s = await pumpApp(tester, phone);
    await tester.tap(find.descendant(of: find.byType(GlassTabBar), matching: find.text('More')));
    await settle(tester);
    await tester.tap(find.text('Settings').last);
    await settle(tester);
    final tabs = find.byType(TabBar);
    expect(tabs, findsOneWidget);
    for (final t in ['Display', 'Accounts', 'Servers', 'Security', 'About']) {
      final label = find.descendant(of: tabs, matching: find.text(t));
      expect(label, findsOneWidget, reason: t);
      // All five fit on the phone's width (no scrolling of the tab bar).
      final r = tester.getRect(label);
      expect(r.left, greaterThanOrEqualTo(0), reason: t);
      expect(r.right, lessThanOrEqualTo(phone.width), reason: t);
    }
    // The first tab: look and start page.
    expect(find.text('Liquid Glass'), findsOneWidget);
    expect(find.text('Start page'), findsOneWidget);
    expect(find.text('SSH keys'), findsNothing);
    expect(find.text('Open-source licenses'), findsNothing);
    Future<void> open(String tab) async {
      await tester.tap(find.descendant(of: tabs, matching: find.text(tab)));
      await settle(tester, frames: 12);
    }

    await open('Security');
    expect(find.text('SSH keys'), findsOneWidget);
    expect(find.text('Approved host keys'), findsOneWidget);
    await open('Servers');
    expect(find.text('Alert thresholds'), findsOneWidget);
    expect(find.text('Discovery'), findsOneWidget);
    await open('Accounts');
    expect(find.text('Home Assistant'), findsWidgets);
    await open('About');
    expect(find.text('Open-source licenses'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await unmount(tester, s);
  });

  testWidgets('servers show their connection state as text, not only colour', (tester) async {
    final s = await pumpApp(tester, desktop, seed: (s) {
      seedServer(s, 'homeserver', '192.168.1.10');
      seedServer(s, 'homeserver2', '192.168.1.11');
      seedServer(s, 'C1', '192.168.1.12');
    });
    await tester.tap(find.text('Servers').first);
    await settle(tester);
    for (final name in ['homeserver', 'homeserver2', 'C1']) {
      expect(find.text(name), findsWidgets, reason: name);
    }
    // Each card carries a text label next to the coloured status icon.
    expect(find.text('Idle'), findsNWidgets(3));
    await unmount(tester, s);
  });

  testWidgets('add server form validates input before saving', (tester) async {
    final s = await pumpApp(tester, desktop);
    await tester.tap(find.text('Servers').first);
    await settle(tester);
    await tester.tap(find.text('Add server'));
    await settle(tester);

    final save = find.widgetWithText(OutlinedButton, 'Save');
    await tester.ensureVisible(save);
    await settle(tester, frames: 3);
    await tester.tap(save);
    await settle(tester);
    expect(find.text('Name is required'), findsOneWidget);
    expect(find.text('Enter the SSH user name'), findsOneWidget);
    expect(find.text('Enter a host name or IP address'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Address'), 'bad host;rm');
    await tester.enterText(find.widgetWithText(TextFormField, 'Port'), '70000');
    // A focused field keeps scrolling itself back into view; release focus first.
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester, frames: 3);
    await tester.ensureVisible(save);
    await tester.pump();
    await tester.tap(save);
    await settle(tester);
    expect(find.text('Not a valid host name or IP address'), findsOneWidget);
    expect(find.text('Port must be between 1 and 65535'), findsOneWidget);
    expect(s.servers.all(), isEmpty, reason: 'nothing is saved while the form is invalid');
    await unmount(tester, s);
  });

  group('host key dialog', () {
    final now = DateTime(2026, 1, 1);
    final server = ServerConfig(
      id: 'a',
      name: 'homeserver',
      host: '192.168.1.10',
      username: 'admin',
      createdAt: now,
      updatedAt: now,
    );

    Future<void> pumpDialog(WidgetTester tester, HostKeyPrompt prompt) async {
      tester.view.physicalSize = desktop;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: Scaffold(body: HostKeyDialog(prompt: prompt)),
      ));
      await tester.pump();
    }

    FilledButton primary(WidgetTester tester) => tester.widget<FilledButton>(find.byType(FilledButton));

    testWidgets('a new key shows its fingerprint and needs an explicit decision', (tester) async {
      await pumpDialog(
        tester,
        HostKeyPrompt(server: server, address: '192.168.1.10', keyType: 'ssh-ed25519', fingerprint: 'SHA256:NEWKEY'),
      );
      expect(find.text('Verify new server'), findsOneWidget);
      expect(find.text('SHA256:NEWKEY'), findsOneWidget);
      expect(find.text('ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub'), findsOneWidget);
      expect(primary(tester).onPressed, isNotNull);
    });

    testWidgets('a changed key can only be replaced after typing the server name', (tester) async {
      await pumpDialog(
        tester,
        HostKeyPrompt(
          server: server,
          address: '192.168.1.10',
          keyType: 'ssh-ed25519',
          fingerprint: 'SHA256:EVIL',
          known: KnownHostKey(
            serverId: 'a',
            keyType: 'ssh-ed25519',
            fingerprint: 'SHA256:GOOD',
            approvedAt: now,
            lastSeenAt: now,
          ),
        ),
      );
      expect(find.text('WARNING: host key has changed'), findsOneWidget);
      expect(find.text('SHA256:GOOD'), findsOneWidget);
      expect(find.text('SHA256:EVIL'), findsOneWidget);
      expect(primary(tester).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'homeserver2');
      await tester.pump();
      expect(primary(tester).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'homeserver');
      await tester.pump();
      expect(primary(tester).onPressed, isNotNull);
    });
  });
}
