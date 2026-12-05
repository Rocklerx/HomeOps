import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/app.dart';
import 'package:homeops/data/medication_repository.dart';
import 'package:homeops/models/connection.dart';
import 'package:homeops/models/metrics.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/companion/companion_engine.dart' show GreetingLine;
import 'package:homeops/services/monitoring/monitor_service.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/neon/neon.dart';
import 'package:homeops/ui/screens/medication_screen.dart' show doseShowKey;
import 'package:homeops/ui/screens/server_dashboard.dart';
import 'package:homeops/ui/screens/today_card.dart' show greetingFor;
import 'package:homeops/ui/theme.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

ServerMetrics _metrics(DateTime t, double cpu, {bool temps = true}) => ServerMetrics(
      timestamp: t,
      cpuPercent: cpu,
      perCorePercent: List<double>.generate(12, (i) => (cpu + i * 7) % 100),
      load1: 1.5,
      load5: 1.2,
      load15: 0.9,
      memTotal: 16 << 30,
      memAvailable: 6 << 30,
      swapTotal: 4 << 30,
      swapFree: 3 << 30,
      disks: const [DiskUsage(device: '/dev/sda1', mount: '/', fsType: 'ext4', total: 500 << 30, used: 300 << 30, available: 200 << 30)],
      uptimeSeconds: 123456,
      temperatures: temps ? const [TemperatureReading(source: 'coretemp', label: 'Package id 0', celsius: 52)] : const [],
      processCount: 240,
    );

Future<void> _pumpDashboard(WidgetTester tester, Size size, {bool temps = true, int samples = 30}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  final now = DateTime(2026, 11, 28, 12);
  final recent = [for (var i = 0; i < samples; i++) _metrics(now.subtract(Duration(seconds: 3 * (samples - i))), 10.0 + i, temps: temps)];
  final server = ServerConfig(
    id: 's1',
    name: 'homeserver',
    host: '192.168.1.10',
    username: 'admin',
    createdAt: now,
    updatedAt: now,
  );
  await tester.pumpWidget(MaterialApp(
    key: ValueKey('$size $temps $samples'),
    theme: buildTheme(Brightness.dark),
    home: Scaffold(
      body: ServerDashboard(
        server: server,
        state: MonitorState(metrics: recent.isEmpty ? _metrics(now, 12, temps: temps) : recent.last, lastUpdated: now),
        info: const ConnectionInfo(status: ConnectionStatus.connected),
        recent: recent,
      ),
    ),
  ));
  await tester.pump();
}

void main() {
  test('colour modes: full colour has no filter, night mode keeps only red', () {
    expect(Phosphor.color.filterFor(Brightness.dark), isNull);
    expect(Phosphor.color.filterFor(Brightness.light), isNull);
    expect(Phosphor.parse('red'), Phosphor.red);
    expect(Phosphor.parse('nonsense'), Phosphor.color);
    for (final p in Phosphor.values.where((p) => p != Phosphor.color)) {
      expect(p.filterFor(Brightness.dark), isNotNull, reason: p.name);
      expect(p.filterFor(Brightness.light), isNotNull, reason: p.name);
    }
    final (r, g, b, _) = Phosphor.red.tint!;
    expect(r, 1.0);
    expect(g, lessThan(0.1));
    expect(b, lessThan(0.1));
  });

  // 1.6.0, owner: "if i apply red, not only the text appear red but also
  // many area of the contents BG appear light red".
  test('colour modes colour the text, not the backgrounds', () {
    const white = Color(0xFFFFFFFF), black = Color(0xFF000000);
    // Dark theme: pages, cards and bars stay black; text glows in the colour.
    for (final bg in const [AppColors.bg, Neon.panel, AppColors.surfaceHigh, Color(0xFF181C24)]) {
      final (r, g, b) = Phosphor.red.apply(bg, Brightness.dark);
      expect(r + g + b, lessThan(12), reason: 'background ${bg.toARGB32().toRadixString(16)} stays (almost) black');
    }
    final (tr, tg, tb) = Phosphor.red.apply(AppColors.text, Brightness.dark);
    expect(tr, greaterThan(200));
    expect(tg + tb, lessThan(30));
    // Light theme: white stays white (1.5.x made it fully red); dark text is
    // the colour, like ink.
    for (final p in Phosphor.values.where((p) => p != Phosphor.color)) {
      expect(p.apply(white, Brightness.light), (255, 255, 255), reason: p.name);
      expect(p.apply(AppColors.lightBg, Brightness.light).$1, greaterThan(235), reason: p.name);
    }
    final (ir, ig, ib) = Phosphor.red.apply(black, Brightness.light);
    expect(ir, greaterThan(150));
    expect(ig + ib, lessThan(30));
    // Full colour is not changed.
    expect(Phosphor.color.apply(const Color(0xFF336699), Brightness.light), (0x33, 0x66, 0x99));
  });

  test('heat colours run green to red', () {
    expect(Neon.heatAt(0), Neon.heat.first);
    expect(Neon.heatAt(1), Neon.heat.last);
    expect(Neon.heatAt(-5), Neon.heat.first);
  });

  testWidgets('LED meters and scope graphs draw known, unknown and missing values', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: Scaffold(
        body: ListView(
          children: [
            const LedMeter(value: 0.42, segments: 20),
            const LedMeter(value: null, segments: 20),
            const LedMeter(value: 1.0, colors: Neon.heat, segments: 30),
            const SizedBox(height: 200, child: LedMeter(value: 0.7, vertical: true, segments: 16)),
            const SizedBox(
              height: 120,
              child: ScopeGraph(series: [
                ScopeSeries(color: Neon.cpu, values: [1, 5, null, 7, 9], fill: true),
                ScopeSeries(color: Neon.thermal, values: [40, 41, 42, 43, 44], max: 110),
                ScopeSeries(color: Neon.cpu, values: [], heatColored: true),
              ], maxY: 100, leftLabels: ['100%', '50%', '0%'], rightLabels: ['110°', '55°', '0°']),
            ),
            NeonCard(title: 'Network', icon: Icons.public, color: Neon.network, value: '22 KB/s', subtitle: 'R: 14 KB/s  S: 8 KB/s', child: const SizedBox(height: 10)),
          ],
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Network'), findsOneWidget);
    expect(find.text('22 KB/s'), findsOneWidget);
  });

  testWidgets('server dashboard on a desktop and a phone, with and without sensors', (tester) async {
    for (final (size, temps) in [(const Size(1400, 1000), true), (const Size(400, 860), false), (const Size(800, 1200), true)]) {
      await _pumpDashboard(tester, size, temps: temps);
      expect(find.text('CPU Overview'), findsOneWidget);
      expect(find.text(size.width >= 600 ? 'Memory Utilization' : 'Memory'), findsOneWidget);
      expect(find.text(temps ? '52 °C' : 'Unavailable'), findsWidgets);
      await tester.scrollUntilVisible(find.text('Logical processors'), 300);
      expect(find.textContaining('CPU 11'), findsOneWidget);
    }
    // First samples: the graphs say they are still collecting.
    await _pumpDashboard(tester, const Size(1400, 1000), samples: 1);
    expect(find.text('Collecting live samples…'), findsWidgets);
    tester.view.reset();
  });

  testWidgets('start page: summary, apps, status bar and the medicine log', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    final s = AppServices.forTesting();
    final srv = s.newServer(name: 'homeserver', host: '192.168.1.10', username: 'admin', authMethod: AuthMethod.password);
    s.saveServer(srv, isNew: true);
    final med = s.medications.create(name: 'Medicine A', dose: '1 tablet', slots: [DoseSlot.morning, DoseSlot.night]);
    // Both doses shown during the whole medicine day, whatever the hour of
    // the run (1.7.0: the release run at 00:12 was before 06:00 and inside
    // the medicine day that started at 2:00 AM the day before).
    s.shared.set(doseShowKey(DoseSlot.morning), '02:00');
    s.shared.set(doseShowKey(DoseSlot.night), '02:00');
    await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // 1.4.0: a short servers summary that leads to the Servers page (the
    // meters moved there); no "All clear" card while nothing is wrong.
    expect(find.text('Summary'), findsNothing);
    expect(find.text('Meters'), findsOneWidget);
    // Its own button, so a tap on it (or a screen reader) opens the Servers
    // page and not a server.
    expect(find.widgetWithText(TextButton, 'Meters'), findsOneWidget);
    expect(find.text('0/1 online'), findsOneWidget);
    expect(find.text('All clear'), findsNothing);
    // 1.5.0: the medicine log is one small row of "Today" (no card of its own).
    expect(find.byTooltip('Medicine log'), findsOneWidget);
    expect(find.text('Medicine log'), findsNothing);
    expect(find.textContaining('1 server · 0 online'), findsOneWidget);
    expect(find.text('Wake homeserver'), findsNothing, reason: 'no Wake-on-LAN address learned yet');
    // Recent activity left the start page (1.5.0).
    expect(find.text('Recent activity'), findsNothing);

    // 1.5.1: a friendly message is the greeting (in place of "Good
    // afternoon" and the like), with what it brings below the date.
    // ("Good morning" / "Good night" can also be scene buttons: count.)
    final clockGreeting = greetingFor(DateTime.now().hour);
    s.companion.greeting.value = null; // whatever the real time brought
    await tester.pump();
    final before = find.text(clockGreeting).evaluate().length;
    expect(before, greaterThan(0));
    s.companion.greeting.value = GreetingLine(title: 'Remember to eat dinner', body: 'Tomorrow: Rain, 30°, rain 80 %', ruleId: 'default.dinner', at: DateTime.now());
    await tester.pump();
    expect(find.text('Remember to eat dinner'), findsOneWidget);
    expect(find.text('Tomorrow: Rain, 30°, rain 80 %'), findsOneWidget);
    expect(find.text(clockGreeting).evaluate().length, before - 1, reason: 'in place of the clock greeting');
    s.companion.greeting.value = null;
    await tester.pump();
    expect(find.text(clockGreeting).evaluate().length, before);
    expect(find.text('Remember to eat dinner'), findsNothing);

    // Tap "Medicine A" (the morning chip comes first): logged with the time.
    await tester.tap(find.text('Medicine A').first);
    await tester.pump(const Duration(milliseconds: 300));
    // The medicine day (it starts at 2:00 AM), as the app logs it.
    final today = MedicationRepository.doseDay(DateTime.now());
    expect(s.medications.day(today).keys, contains('${med.id}:$today:morning'));
    expect(find.text('1/2'), findsOneWidget);
    // Tap again: undone.
    await tester.tap(find.text('Medicine A').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(s.medications.day(today), isEmpty);

    // 1.5.0: a past day is filled in from the history.
    await tester.tap(find.byTooltip('Medicine history'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The day before the medicine day (between midnight and 2:00 AM the
    // medicine day is still the calendar day before).
    final day = MedicationRepository.doseDate(DateTime.now());
    final yesterday = DateTime(day.year, day.month, day.day - 1);
    final yId = MedicationRepository.dayOf(yesterday);
    await tester.tap(find.text(DateFormat('EEE d MMM').format(yesterday)));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(DateFormat('EEEE d MMMM y').format(yesterday)), findsOneWidget);
    await tester.tap(find.byType(Checkbox).last); // the night dose
    await tester.pump(const Duration(milliseconds: 300));
    final e = s.medications.day(yId)['${med.id}:$yId:night'];
    expect(e, isNotNull);
    expect(e!.takenAt, DateTime(yesterday.year, yesterday.month, yesterday.day, 21), reason: 'the usual time of the night dose');
    await tester.tap(find.text('Done'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pageBack();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // The summary opens the Servers page with the meters; the list is one
    // tap away.
    await tester.tap(find.text('Meters'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('All servers'), findsOneWidget);
    expect(find.byTooltip('Show as a list'), findsOneWidget);
    await tester.tap(find.byTooltip('Show as a list'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('admin@192.168.1.10'), findsOneWidget);
    expect(find.text('All servers'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    s.dispose();
    tester.view.reset();
  });
}
