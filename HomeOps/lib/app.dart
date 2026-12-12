import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app_info.dart';
import 'data/app_settings.dart';
import 'data/users.dart' show Perm;
import 'models/host_key.dart';
import 'services/app_services.dart';
import 'services/companion/companion_models.dart';
import 'services/update/update_service.dart' show ReleaseInfo;
import 'ui/screens/messages_screen.dart';
import 'ui/screens/settings_screen.dart' show SettingsScreen, SettingsTab;
import 'state/providers.dart';
import 'ui/neon/glass.dart';
import 'ui/neon/neon.dart';
import 'ui/shell/app_shell.dart';
import 'ui/theme.dart';
import 'ui/widgets/host_key_dialog.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
final GlobalKey<ScaffoldMessengerState> rootMessengerKey = GlobalKey<ScaffoldMessengerState>(debugLabel: 'messenger');

/// The bar at the bottom for a new message while HomeOps is in front.
SnackBar messageBar(AppMessage m) => SnackBar(
      // A bar with a button stays until closed unless told otherwise (it
      // covered the bottom of the screen for good, found in 1.6.0 testing).
      persist: false,
      content: Text(m.body.isEmpty ? m.title : '${m.title} · ${m.body}', maxLines: 2, overflow: TextOverflow.ellipsis),
      duration: Duration(seconds: m.important ? 10 : 5),
      action: SnackBarAction(
        label: 'Open',
        onPressed: () => rootNavigatorKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => const MessagesScreen())),
      ),
    );

class HomeOpsApp extends ConsumerStatefulWidget {
  const HomeOpsApp({super.key});

  @override
  ConsumerState<HomeOpsApp> createState() => _HomeOpsAppState();
}

class _HomeOpsAppState extends ConsumerState<HomeOpsApp> {
  late final AppLifecycleListener _lifecycle;
  // Kept in a field: Riverpod's ref must not be used in dispose().
  late final AppServices _services;
  Future<HostKeyDecision>? _openPrompt;
  StreamSubscription<AppMessage>? _fresh;
  StreamSubscription<ReleaseInfo>? _newRelease;

  @override
  void initState() {
    super.initState();
    final services = _services = ref.read(servicesProvider);
    // A new message while HomeOps is in front is shown at the bottom (1.6.0:
    // only to a user who may see messages).
    _fresh = services.companion.fresh.listen((m) {
      if (!services.users.can(Perm.messages)) return;
      rootMessengerKey.currentState?.showSnackBar(messageBar(m));
    });
    // 1.8.0: the check of the day found a newer HomeOps.
    _newRelease = services.updates.found.listen((r) {
      if (!services.users.can(Perm.settings)) return;
      rootMessengerKey.currentState?.showSnackBar(SnackBar(
        persist: false,
        duration: const Duration(seconds: 10),
        content: Text('HomeOps ${r.version} is available.'),
        action: SnackBarAction(
          label: 'Update',
          onPressed: () => rootNavigatorKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen(initialTab: SettingsTab.about))),
        ),
      ));
    });
    // Host key prompts from user-initiated connections are shown as dialogs.
    services.connections.promptHandler = (prompt) {
      final ctx = rootNavigatorKey.currentContext;
      if (ctx == null) return Future.value(HostKeyDecision.reject);
      // Never stack two prompts: wait for the open one first.
      final previous = _openPrompt;
      final next = () async {
        if (previous != null) await previous;
        final c = rootNavigatorKey.currentContext;
        if (c == null || !c.mounted) return HostKeyDecision.reject;
        return showHostKeyDialog(c, prompt);
      }();
      _openPrompt = next;
      return next;
    };
    _lifecycle = AppLifecycleListener(
      onPause: () {
        _services.companion.foreground = false;
        final mobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
        if (mobile || !_services.settings.value.monitorInBackground) _services.pauseBackground();
        // The Home Assistant connection is opened again on return.
        if (mobile) _services.home.pause();
      },
      onResume: () {
        _services.companion.foreground = true;
        _services.resumeBackground();
        _services.sync.onResume();
        unawaited(_services.updates.checkDaily());
        _services.home.resume();
        _services.google.onResume();
        _services.health.onResume();
        unawaited(_services.weather.refresh());
        unawaited(_services.companion.run());
      },
    );
  }

  @override
  void dispose() {
    unawaited(_fresh?.cancel());
    unawaited(_newRelease?.cancel());
    _lifecycle.dispose();
    _services.connections.promptHandler = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    return MaterialApp(
      title: AppInfo.name,
      debugShowCheckedModeBanner: false,
      navigatorKey: rootNavigatorKey,
      scaffoldMessengerKey: rootMessengerKey,
      // 1.7.0: the look picked in Settings > Display (Neon: as before).
      theme: buildTheme(Brightness.light, look: AppLook.byKey(settings.look), glow: settings.pageGlow),
      darkTheme: buildTheme(Brightness.dark, look: AppLook.byKey(settings.look), glow: settings.pageGlow),
      themeMode: switch (settings.themeMode) {
        AppThemeMode.dark => ThemeMode.dark,
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.system => ThemeMode.system,
      },
      // Bridges ThemeData to dependencies that still use package:flutter/material.dart.
      // The colour mode (green/amber/blue/white/red night) recolours the whole
      // rendered app by brightness, like a monochrome screen.
      builder: (context, child) {
        final bridged = GlassStyle(
          tint: settings.glassTint,
          reduce: settings.reduceTransparency,
          // ignore: deprecated_member_use
          child: MaterialUiCompatibilityBridge(child: child!),
        );
        // 1.6.0: dark and light themes get different matrices (see
        // Phosphor.filterFor).
        final dark = switch (settings.themeMode) {
          AppThemeMode.dark => true,
          AppThemeMode.light => false,
          AppThemeMode.system => MediaQuery.platformBrightnessOf(context) == Brightness.dark,
        };
        final filter = Phosphor.parse(settings.phosphor).filterFor(dark ? Brightness.dark : Brightness.light);
        return filter == null ? bridged : ColorFiltered(colorFilter: filter, child: bridged);
      },
      home: const AppShell(),
    );
  }
}

/// HomeOps Web (1.7.0): shown while the first sync brings the data.
class WebLoadingApp extends StatelessWidget {
  const WebLoadingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: AppInfo.name,
      theme: buildTheme(Brightness.dark),
      home: Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Image.asset('assets/images/logo.png', width: 72, height: 72),
            const SizedBox(height: 20),
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(height: 16),
            const Text('Bringing your data from the sync…'),
          ]),
        ),
      ),
    );
  }
}

/// Minimal app shown when the local database cannot be opened.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key, required this.error});
  final Object error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.dark),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48, color: AppColors.danger),
                const SizedBox(height: 16),
                const Text('HomeOps could not start', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                SelectableText('$error', textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
