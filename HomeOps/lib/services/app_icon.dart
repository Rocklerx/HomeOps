import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/app_log.dart';

/// One of the app icons (drawn by tool/make_icon_set.py).
@immutable
class AppIconChoice {
  const AppIconChoice(this.key, this.name, this.blurb);

  /// classic, midnight, ... (the preview `assets/icons/KEY.png`).
  final String key;

  /// As the system knows it: the Android launcher entry `.IconNAME`, the
  /// iPhone icon set `AppIcon-NAME` (Classic: AppIcon).
  final String name;
  final String blurb;

  String get asset => 'assets/icons/$key.png';
}

/// The app icon on the home screen (1.7.0, owner: "need customisable icons
/// for the app, do it with 10 pre defined icons as per your taste or
/// internet taste, make it a option inside settings"). Each device keeps
/// its own (the system holds it, nothing is synced).
class AppIconService {
  AppIconService({MethodChannel? channel, bool? supported})
      : _channel = channel ?? const MethodChannel('homeops/icon'),
        _supported = supported;

  static const choices = [
    AppIconChoice('classic', 'Classic', 'Blue to teal, the icon since 1.0'),
    AppIconChoice('midnight', 'Midnight', 'Neon blue on night blue'),
    AppIconChoice('glass', 'Glass', 'Frosted glass, as on iOS 26'),
    AppIconChoice('sunset', 'Sunset', 'Orange to pink'),
    AppIconChoice('aurora', 'Aurora', 'Violet to teal'),
    AppIconChoice('forest', 'Forest', 'Deep green'),
    AppIconChoice('terminal', 'Terminal', 'Green on graphite, like a console'),
    AppIconChoice('light', 'Light', 'Black on white'),
    AppIconChoice('dark', 'Dark', 'White on black'),
    AppIconChoice('gold', 'Gold', 'Gold on black'),
  ];

  final MethodChannel _channel;
  final bool? _supported;

  /// Android and the iPhone. Windows keeps the icon of HomeOps.exe, a
  /// browser shows the site's own.
  bool get supported => _supported ?? (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS));

  /// The key of the icon now.
  final ValueNotifier<String> current = ValueNotifier('classic');

  /// Asks the system which icon is on.
  Future<void> load() async {
    if (!supported) return;
    try {
      final name = await _channel.invokeMethod<String>('current');
      final c = choices.where((x) => x.name == name).firstOrNull;
      if (c != null) current.value = c.key;
    } catch (e) {
      log.d('icon', 'Current app icon: $e');
    }
  }

  /// Null when it worked, else why not.
  Future<String?> set(String key) async {
    final c = choices.where((x) => x.key == key).firstOrNull;
    if (c == null) return 'There is no icon "$key".';
    if (!supported) return 'The app icon cannot be changed on this device.';
    try {
      final ok = await _channel.invokeMethod<bool>('set', {'name': c.name});
      if (ok != true) return 'The system did not change the icon.';
    } on PlatformException catch (e) {
      return e.message ?? 'The system did not change the icon.';
    } catch (e) {
      return 'The system did not change the icon ($e).';
    }
    current.value = key;
    log.i('icon', 'App icon: ${c.name}');
    return null;
  }

  void dispose() => current.dispose();
}
