import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/app.dart';
import 'package:homeops/data/layout_prefs.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/music/audio_out.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/neon/glass.dart';
import 'package:homeops/ui/screens/music/music_screen.dart';
import 'package:homeops/ui/screens/music/now_playing.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_subsonic.dart';

Future<void> _settle(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Lets the stand-in server answer (its futures run outside the fake time).
Future<void> _net(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
  await _settle(tester);
}

Finder _tab(String l) => find.descendant(of: find.byType(GlassTabBar), matching: find.text(l));

/// Lets real time pass for file work (downloads) until [done].
Future<void> _files(WidgetTester tester, bool Function() done, {int seconds = 20}) async {
  for (var i = 0; i < seconds * 5 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue, reason: 'the file work did not finish in time');
  await _settle(tester);
}

/// 1.6.0 (owner): "a Apple music style music player with full conrols".
void main() {
  testWidgets('Music: sign in, an album, a song plays; the mini player and the full player', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    final sub = FakeSubsonic();
    final audio = SilentAudioOut();
    final s = AppServices.forTesting(musicClient: sub.client, audioOut: () => audio);
    // Music in the tab bar for this test (it is first in More by default).
    s.shared.set(LayoutPrefs.key, const LayoutPrefs(nav: ['overview', 'music', 'home', 'servers'], tabCount: 4).encode());
    await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
    await _settle(tester);

    await tester.tap(_tab('Music'));
    await _settle(tester);
    expect(find.text('Navidrome'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Server address'), '192.0.2.10:4533');
    await tester.enterText(find.widgetWithText(TextField, 'User name'), 'tester');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'test-pass');
    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await _net(tester);
    await _net(tester);
    expect(find.text('Navidrome'), findsNothing, reason: 'signed in: the library');
    expect(find.text('Recently added'), findsOneWidget);
    expect(find.text('Album One'), findsWidgets);

    // An album and its songs.
    await tester.tap(find.bySemanticsLabel('Album One, Artist A').first);
    await _net(tester);
    expect(find.text('First Song'), findsOneWidget);
    expect(find.text('Third Song'), findsOneWidget);
    await tester.tap(find.text('Second Song'));
    await _net(tester);
    expect(audio.calls, contains('play s2'));
    final mini = find.byType(MiniPlayer);
    expect(mini, findsOneWidget);
    expect(find.descendant(of: mini, matching: find.text('Second Song')), findsOneWidget);

    // The full player.
    await tester.tap(find.bySemanticsLabel(RegExp('^Now playing: Second Song')));
    await _settle(tester);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    final player = find.byType(NowPlayingScreen);
    // Found on the Android emulator: the page behind showed through the
    // player. A plain black fill covers it all, and there is no blur layer
    // while no cover has loaded (this stand-in's cover is not a picture).
    final fill = find.descendant(of: player, matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == Colors.black));
    expect(fill, findsWidgets);
    expect(tester.getSize(fill.first), tester.getSize(player));
    expect(find.descendant(of: player, matching: find.byType(ImageFiltered)), findsNothing);
    // "Close the player" is its own small button for a screen reader (on
    // the emulator its label covered the whole player).
    final close = tester.getSemantics(find.bySemanticsLabel('Close the player'));
    expect(close.rect.width, lessThan(200));
    expect(close.rect.height, lessThan(100));
    await tester.tap(find.descendant(of: player, matching: find.byTooltip('Next song')));
    await _net(tester);
    expect(audio.calls.last, 'play s3');
    expect(find.descendant(of: player, matching: find.text('Third Song')), findsOneWidget);
    await tester.tap(find.descendant(of: player, matching: find.byTooltip('Pause')));
    await _settle(tester);
    expect(audio.calls.last, 'pause');
    expect(find.descendant(of: player, matching: find.byTooltip('Play')), findsOneWidget);
    await tester.tap(find.descendant(of: player, matching: find.byTooltip('Repeat is off')));
    await _settle(tester);
    expect(find.descendant(of: player, matching: find.byTooltip('Repeat all')), findsOneWidget);
    // Up Next: nothing after the last song.
    await tester.tap(find.descendant(of: player, matching: find.byTooltip('Up Next')));
    await _settle(tester);
    expect(find.text('Nothing after this song.'), findsOneWidget);
    await tester.tap(find.descendant(of: player, matching: find.byTooltip('Hide Up Next')));
    await _settle(tester);
    // 1.7.0: the speaker button opens the system's own choice of speakers
    // and then shows where the sound goes.
    audio.route = 'Kitchen speaker';
    await tester.tap(find.descendant(of: player, matching: find.text('This device')));
    await _settle(tester, frames: 12);
    expect(audio.calls.last, 'speakers');
    expect(find.descendant(of: player, matching: find.text('Kitchen speaker')), findsOneWidget);
    // A device without a picker says where to choose.
    audio
      ..hasRoutePicker = false
      ..route = null;
    await tester.tap(find.descendant(of: player, matching: find.text('Kitchen speaker')));
    await _settle(tester);
    expect(find.textContaining('has no speaker picker'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'OK'));
    await _settle(tester, frames: 12);
    expect(find.textContaining('has no speaker picker'), findsNothing);
    expect(find.descendant(of: player, matching: find.text('This device')), findsOneWidget);
    // Swipe down closes the player.
    await tester.drag(find.descendant(of: player, matching: find.text('Third Song')), const Offset(0, 300));
    await _settle(tester);
    expect(find.byType(NowPlayingScreen), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget, reason: 'the song stays in the mini player');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    s.dispose();
    tester.view.reset();
  });

  // 1.8.0 (owner): "how does download music work? ... downloading music to
  // the device should not increase app's size, let it increase app's data
  // size".
  testWidgets('Music: an album downloaded with one tap; Downloaded plays it from the files; Remove all', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    final dir = Directory.systemTemp.createTempSync('homeops-ui-downloads-');
    final sub = FakeSubsonic();
    final audio = SilentAudioOut();
    final s = AppServices.forTesting(musicClient: sub.client, audioOut: () => audio, dataDirectory: dir.path);
    s.shared.set(LayoutPrefs.key, const LayoutPrefs(nav: ['overview', 'music', 'home', 'servers'], tabCount: 4).encode());
    await tester.runAsync(() => s.music.connect('192.0.2.10:4533', 'tester', 'test-pass'));
    await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
    await _settle(tester);
    final d = s.music.downloads!;

    await tester.tap(_tab('Music'));
    await _net(tester);
    await tester.tap(find.bySemanticsLabel('Album One, Artist A').first);
    await _net(tester);
    await tester.tap(find.text('Download'));
    await _files(tester, () => d.songs.value.length == 3 && d.active.value.isEmpty);
    expect(find.text('Downloaded on this device'), findsOneWidget);
    expect(find.descendant(of: find.byType(SongTile), matching: find.byIcon(Icons.download_done)), findsNWidgets(3));
    expect(Directory('${dir.path}${Platform.pathSeparator}music').listSync().whereType<File>().length, greaterThanOrEqualTo(4), reason: '3 songs, a cover, the list');

    await tester.pageBack();
    await _settle(tester);
    // The last chip of the library's row is built once the row is scrolled.
    await tester.drag(find.widgetWithText(ChoiceChip, 'Listen Now'), const Offset(-500, 0));
    await _settle(tester);
    expect(find.widgetWithText(ChoiceChip, 'Downloaded').hitTestable(), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Downloaded'));
    await _settle(tester);
    expect(find.textContaining('3 songs · '), findsOneWidget);
    await tester.tap(find.text('First Song'));
    await _net(tester);
    expect(audio.nowPlaying?.isScheme('file'), isTrue, reason: 'it plays from the file');

    await tester.tap(find.text('Remove all'));
    await _settle(tester);
    await tester.tap(find.text('Remove all').last);
    // The list empties at once; the files go next, then the empty folder.
    final musicDir = Directory('${dir.path}${Platform.pathSeparator}music');
    await _files(tester, () => d.songs.value.isEmpty && !musicDir.existsSync());
    expect(find.text('Nothing downloaded yet'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    s.dispose();
    tester.view.reset();
    // Best effort: Windows may still hold a file of the test's folder open.
    await tester.runAsync(() async {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException catch (_) {}
    });
  });

  testWidgets('a guest without Music: no Music page, no mini player, the music stops', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1.0;
    final sub = FakeSubsonic();
    final audio = SilentAudioOut();
    final s = AppServices.forTesting(musicClient: sub.client, audioOut: () => audio);
    late String guestId;
    await tester.runAsync(() async {
      await s.users.setAdmin(name: 'Owner', username: 'owner', password: 'secret-pass');
      final g = s.users.newUser('Guest');
      s.users.saveUser(g);
      guestId = g.id;
      await s.music.connect('192.0.2.10:4533', 'tester', 'test-pass');
      await s.music.playSongs((await s.music.client!.album('al-1')).songs);
    });
    await tester.pumpWidget(ProviderScope(overrides: [servicesProvider.overrideWithValue(s)], child: const HomeOpsApp()));
    await _settle(tester);
    expect(find.byType(MiniPlayer), findsOneWidget, reason: 'the admin sees the song now');
    await tester.tap(_tab('More'));
    await _settle(tester);
    expect(find.text('Music'), findsWidgets);
    s.users.switchTo(guestId);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await _settle(tester);
    expect(find.byType(MiniPlayer), findsNothing);
    expect(s.music.player.value.playing, isFalse);
    expect(audio.calls.last, 'stop');
    expect(find.text('Music'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    s.dispose();
    tester.view.reset();
  });
}
