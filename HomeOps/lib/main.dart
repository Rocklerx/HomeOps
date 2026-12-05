import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/app_log.dart';
import 'services/app_services.dart';
import 'state/providers.dart';
import 'ui/neon/glass.dart';
import 'webapp/web_site.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LiquidGlass.precache();

  LicenseRegistry.addLicense(() async* {
    final ofl = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['JetBrains Mono'], ofl);
    final michroma = await rootBundle.loadString('assets/fonts/Michroma-OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['Michroma'], michroma);
    final inter = await rootBundle.loadString('assets/fonts/Inter-OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['Inter'], inter);
  });

  FlutterError.onError = (details) {
    log.e('flutter', details.exceptionAsString(), details.stack);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log.e('app', 'Uncaught error', error);
    return true;
  };

  // HomeOps Web (1.7.0): the first sync brings the data (a few seconds).
  if (kIsWeb) runApp(const WebLoadingApp());

  AppServices services;
  try {
    services = await AppServices.create();
  } catch (e, st) {
    // The website session ended: the page is going to the sign-in.
    if (e is WebSiteException && e.signedOut) return;
    log.e('app', 'Startup failed', '$e\n$st');
    runApp(StartupErrorApp(error: e));
    return;
  }
  services.startBackground();

  runApp(
    ProviderScope(
      overrides: [servicesProvider.overrideWithValue(services)],
      child: const HomeOpsApp(),
    ),
  );
}
