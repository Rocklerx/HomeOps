import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/users.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/screens/web_access_panel.dart';
import 'package:material_ui/material_ui.dart';

/// 1.6.0 HomeOps Web settings.
void main() {
  Future<AppServices> pump(WidgetTester tester, {required bool windows}) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    final s = AppServices.forTesting();
    await tester.pumpWidget(ProviderScope(
      overrides: [servicesProvider.overrideWithValue(s)],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: WebAccessPanel(windows: windows)))),
    ));
    await tester.pump();
    return s;
  }

  testWidgets('on a phone: how it works and who may use it; logins are added by the admin', (tester) async {
    final s = await pump(tester, windows: false);
    expect(find.textContaining('Switch it on in HomeOps on your Windows PC'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('Nobody yet: add your own Tailscale login first.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Tailscale login'), 'Owner@Example.com');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump();
    expect(s.web.logins, {'owner@example.com': AppUser.adminId});
    expect(find.text('owner@example.com'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove owner@example.com'));
    await tester.pump();
    expect(s.web.logins, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    s.dispose();
    tester.view.reset();
  });

  testWidgets('on Windows: the switch, off by default, and the port', (tester) async {
    final s = await pump(tester, windows: true);
    final sw = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(sw.value, isFalse);
    expect(find.text('Not listening'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Port'), findsOneWidget);
    expect(find.textContaining('tailscale serve'), findsNothing, reason: 'the command shows once it is on');
    await tester.pumpWidget(const SizedBox.shrink());
    s.dispose();
    tester.view.reset();
  });
}
