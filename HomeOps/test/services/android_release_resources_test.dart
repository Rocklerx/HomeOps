import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1.7.0, found on the Android 11 emulator: the music notification showed
/// the song but no buttons. The release build's resource shrinker had
/// removed audio_service's button icons (the plugin looks them up by name,
/// which the shrinker cannot see), and Android leaves out a notification
/// button that has no icon. Every drawable that is only named from Dart must
/// be kept by android/app/src/main/res/raw/keep.xml.
void main() {
  test('the release build keeps every notification icon that the Dart code names', () {
    final keep = File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
    final rules = RegExp(r'tools:keep="([^"]*)"').firstMatch(keep)!.group(1)!.split(',').map((r) => r.trim()).where((r) => r.isNotEmpty).toList();
    bool kept(String drawable) => rules.any((r) => RegExp('^${RegExp.escape(r).replaceAll(r'\*', '.*')}\$').hasMatch('@drawable/$drawable'));

    // The buttons of the music notification (lib/services/music/native_audio_out.dart).
    final names = <String>{
      for (final c in [MediaControl.skipToPrevious, MediaControl.play, MediaControl.pause, MediaControl.skipToNext, MediaControl.stop]) c.androidIcon.split('/').last,
    };
    // Icons named in the app's own Dart code.
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      for (final m in RegExp(r"'drawable/([a-z0-9_]+)'").allMatches(s)) {
        names.add(m.group(1)!);
      }
      for (final m in RegExp(r"AndroidInitializationSettings\('([a-z0-9_]+)'\)").allMatches(s)) {
        names.add(m.group(1)!);
      }
    }
    expect(names, containsAll(<String>['ic_stat_music', 'ic_stat_homeops', 'audio_service_play_arrow', 'audio_service_pause', 'audio_service_skip_next', 'audio_service_skip_previous']));
    for (final n in names) {
      expect(kept(n), isTrue, reason: '@drawable/$n is only named from Dart, so keep.xml must keep it');
    }
  });
}
