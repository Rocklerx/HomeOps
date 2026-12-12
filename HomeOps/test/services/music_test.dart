import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/companion_repository.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/music/audio_out.dart';
import 'package:homeops/services/music/music_service.dart';
import 'package:homeops/services/music/subsonic.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_subsonic.dart';

Future<void> _until(bool Function() ok, {Duration max = const Duration(seconds: 5)}) async {
  final end = DateTime.now().add(max);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// A documentation address (TEST-NET-1): the stand-in answers, nothing real
/// is contacted.
const _address = '192.0.2.10:4533';

/// 1.6.0 (owner): "Build a music player inside this app which uses
/// navidrome ... Apple music style music player with full conrols".
/// 1.7.0: the player holds the whole queue, the system's media controls,
/// the system's own speaker picker (the Home Assistant speakers are gone).
void main() {
  group('Subsonic client', () {
    test('signs every request with a token; the password itself is never sent', () async {
      late Uri asked;
      final c = SubsonicClient(
        base: Uri.parse('http://192.0.2.10:4533'),
        user: 'tester',
        password: 'test-pass',
        salt: 'abc123',
        client: MockClient((r) async {
          asked = r.url;
          return http.Response(jsonEncode({'subsonic-response': {'status': 'ok', 'version': '1.16.1'}}), 200);
        }),
      );
      await c.ping();
      expect(asked.path, '/rest/ping.view');
      expect(asked.queryParameters, {
        'u': 'tester',
        't': md5.convert(utf8.encode('test-passabc123')).toString(),
        's': 'abc123',
        'v': '1.16.1',
        'c': 'HomeOps',
        'f': 'json',
      });
      expect(asked.toString(), isNot(contains('test-pass')));
      // Song and picture links: the same sign-in, the same link every time.
      expect(c.streamUrl('s1').queryParameters['id'], 's1');
      expect(c.streamUrl('s1').path, '/rest/stream.view');
      expect(c.coverUrl('al-1'), c.coverUrl('al-1'));
      expect(c.coverUrl('al-1').queryParameters['size'], '300');
    });

    test('addresses as they are typed', () {
      expect(SubsonicClient.parseAddress('192.168.1.20:4533').toString(), 'http://192.168.1.20:4533/');
      expect(SubsonicClient.parseAddress(' http://music.example:4533 ').toString(), 'http://music.example:4533/');
      expect(SubsonicClient.parseAddress('https://music.example/navidrome').toString(), 'https://music.example/navidrome/');
      expect(SubsonicClient.parseAddress('https://music.example/navidrome/?x=1#y').toString(), 'https://music.example/navidrome/');
      expect(SubsonicClient.parseAddress('ftp://music.example'), isNull);
      expect(SubsonicClient.parseAddress('not an address'), isNull);
      expect(SubsonicClient.parseAddress(''), isNull);
      // A server below a path keeps it.
      final c = SubsonicClient(base: SubsonicClient.parseAddress('https://music.example/navidrome')!, user: 'u', password: 'p', salt: 's');
      expect(c.streamUrl('x').path, '/navidrome/rest/stream.view');
    });

    test('reads the library: albums, an album with its songs, artists, playlists, search, favourites', () async {
      final fake = FakeSubsonic();
      final c = SubsonicClient(base: SubsonicClient.parseAddress(_address)!, user: 'tester', password: 'test-pass', client: fake.client);
      final albums = await c.albums();
      expect(albums.map((a) => a.name), ['Album One', 'Album Two']);
      expect(albums.first.songCount, 3);
      expect(albums.first.duration, const Duration(seconds: 620));
      final a = await c.album('al-1');
      expect(a.songs.map((s) => s.title), ['First Song', 'Second Song', 'Third Song']);
      expect(a.songs.first.duration, const Duration(seconds: 180));
      expect(a.songs.first.suffix, 'flac');
      // One artist under one letter: an object, not a list.
      final artists = await c.artists();
      expect(artists.single.name, 'Artist A');
      expect((await c.artist('ar-1')).$2.length, 2);
      expect((await c.playlists()).single.name, 'Mix');
      expect((await c.playlist('pl-1')).songs.map((s) => s.id), ['s2', 's4']);
      final found = await c.search('second');
      expect(found.songs.single.id, 's2');
      await c.star(songId: 's3', on: true);
      expect((await c.starred()).songs.single.id, 's3');
      await c.star(songId: 's3', on: false);
      expect((await c.starred()).songs, isEmpty);
      expect(fake.methods, containsAllInOrder(['getAlbumList2', 'getAlbum', 'getArtists', 'getArtist', 'getPlaylists', 'getPlaylist', 'search3', 'star', 'getStarred2']));
    });

    test('a wrong password, a broken server and a page that is not Navidrome have plain messages', () async {
      final fake = FakeSubsonic();
      final wrong = SubsonicClient(base: SubsonicClient.parseAddress(_address)!, user: 'tester', password: 'nope', client: fake.client);
      await expectLater(wrong.ping(), throwsA(isA<SubsonicException>().having((e) => e.wrongLogin, 'wrongLogin', isTrue).having((e) => e.message, 'message', 'Wrong user name or password.')));
      fake.broken = true;
      final ok = SubsonicClient(base: SubsonicClient.parseAddress(_address)!, user: 'tester', password: 'test-pass', client: fake.client);
      await expectLater(ok.ping(), throwsA(isA<SubsonicException>().having((e) => e.message, 'message', 'The music server answered 500.')));
      final web = SubsonicClient(base: SubsonicClient.parseAddress(_address)!, user: 'u', password: 'p', client: MockClient((_) async => http.Response('<html>router</html>', 200)));
      await expectLater(web.ping(), throwsA(isA<SubsonicException>().having((e) => e.message, 'message', contains('does not answer like a Navidrome'))));
    });
  });

  group('Music player', () {
    late FakeSubsonic sub;
    late AppDatabase db;
    late MemorySecretStore secrets;
    late SharedSettings shared;
    late SettingsRepository local;
    late SilentAudioOut audio;
    late MusicService music;

    MusicService make() => MusicService(shared: shared, local: local, secrets: secrets, audio: () => audio, httpClient: sub.client);

    setUp(() async {
      sub = FakeSubsonic();
      db = AppDatabase.inMemory();
      secrets = MemorySecretStore();
      shared = SharedSettings(db);
      local = SettingsRepository(db);
      audio = SilentAudioOut();
      music = make();
    });

    tearDown(() async {
      music.dispose();
      db.close();
    });

    Future<List<MusicSong>> signedIn() async {
      expect(await music.connect(_address, 'tester', 'test-pass'), isNull);
      return (await music.client!.album('al-1')).songs;
    }

    test('sign-in: a wrong password saves nothing; the right one is kept, the password only in secure storage', () async {
      expect(await music.connect(_address, 'tester', 'nope'), 'Wrong user name or password.');
      expect(shared.get(MusicService.serverKey), isNull);
      expect(await secrets.read(SecretKeys.musicPassword), isNull);
      expect(music.status.value.signedIn, isFalse);
      expect(await music.connect('not an address', 'tester', 'test-pass'), contains('not an address'));

      expect(await music.connect(_address, 'tester', 'test-pass'), isNull);
      expect(shared.get(MusicService.serverKey), 'http://192.0.2.10:4533/');
      expect(shared.get(MusicService.userKey), 'tester');
      expect(await secrets.read(SecretKeys.musicPassword), 'test-pass');
      expect(music.status.value.signedIn, isTrue);
      expect([for (final r in db.db.select('SELECT value FROM shared_settings')) r['value']], isNot(contains('test-pass')));

      // Another start (or another device after the sync) signs in by itself.
      final again = make();
      addTearDown(again.dispose);
      await again.start();
      expect(again.status.value.signedIn, isTrue);
      expect(again.client!.base.toString(), 'http://192.0.2.10:4533/');

      await music.forget();
      expect(shared.get(MusicService.serverKey), '');
      expect(await secrets.read(SecretKeys.musicPassword), isNull);
      expect(music.status.value.signedIn, isFalse);
    });

    test('an album: next, previous, the end, repeat all and repeat one', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      expect(audio.calls.last, 'play s1');
      expect(music.player.value.current!.id, 's1');
      expect(music.player.value.playing, isTrue);
      await music.next();
      expect(audio.calls.last, 'play s2');
      // In its first 3 seconds "previous" is the song before ...
      await music.previous();
      expect(audio.calls.last, 'play s1');
      // ... later it is the start of this song.
      audio.report(const Duration(seconds: 10), of: const Duration(seconds: 180));
      await _until(() => music.player.value.position == const Duration(seconds: 10));
      await music.previous();
      expect(audio.calls.last, 'seek 0');
      expect(music.player.value.current!.id, 's1');
      // A song that ends plays the next.
      audio.finish();
      await _until(() => music.player.value.current!.id == 's2');
      expect(audio.calls.last, 'play s2');
      await music.jumpTo(2);
      expect(audio.calls.last, 'play s3');
      // The last song ends: the music stops (repeat off).
      audio.finish();
      await _until(() => !music.player.value.playing);
      expect(music.player.value.index, 2);
      music.cycleRepeat();
      expect(music.player.value.repeat, MusicRepeat.all);
      await music.resume();
      audio.finish();
      await _until(() => music.player.value.current!.id == 's1');
      music.cycleRepeat();
      expect(music.player.value.repeat, MusicRepeat.one);
      final before = audio.calls.where((c) => c == 'play s1').length;
      audio.finish();
      await _until(() => audio.calls.where((c) => c == 'play s1').length == before + 1);
      expect(music.player.value.current!.id, 's1');
      await music.pause();
      expect(audio.calls.last, 'pause');
      expect(music.player.value.playing, isFalse);
    });

    test('shuffle keeps the song now first; off brings back the order', () async {
      final songs = await signedIn();
      await music.playSongs(songs, start: 1);
      music.setShuffle(true);
      final q = music.player.value.queue.map((s) => s.id).toList();
      expect(q.first, 's2');
      expect(q.toSet(), {'s1', 's2', 's3'});
      expect(music.player.value.index, 0);
      music.setShuffle(false);
      expect(music.player.value.queue.map((s) => s.id), ['s1', 's2', 's3']);
      expect(music.player.value.current!.id, 's2');
      await music.playSongs(songs, shuffle: true);
      expect(music.player.value.shuffle, isTrue);
      expect(music.player.value.queue.length, 3);
    });

    test('Up Next: play next, add, remove and move', () async {
      final songs = await signedIn();
      final other = (await music.client!.album('al-2')).songs.single;
      await music.playSongs(songs);
      music.playNext(other);
      expect(music.player.value.queue.map((s) => s.id), ['s1', 's4', 's2', 's3']);
      music.addToQueue(songs.first);
      expect(music.player.value.queue.map((s) => s.id), ['s1', 's4', 's2', 's3', 's1']);
      music.removeAt(4);
      music.removeAt(0); // the song now stays
      expect(music.player.value.queue.map((s) => s.id), ['s1', 's4', 's2', 's3']);
      music.move(3, 1);
      expect(music.player.value.queue.map((s) => s.id), ['s1', 's3', 's4', 's2']);
      expect(music.player.value.current!.id, 's1');
      music.move(0, 2);
      expect(music.player.value.queue.map((s) => s.id), ['s3', 's4', 's1', 's2']);
      expect(music.player.value.index, 2, reason: 'the song now moved with it');
      expect(music.player.value.upNext.map((s) => s.id), ['s2']);
    });

    test('played songs are reported to the server: now playing at the start, played after half', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      await _until(() => sub.calls.any((c) => c.$1 == 'scrobble' && c.$2['id'] == 's1' && c.$2['submission'] == 'false'));
      expect(sub.played, isEmpty);
      audio.report(const Duration(seconds: 95), of: const Duration(seconds: 180));
      await _until(() => sub.played.contains('s1'));
      audio.report(const Duration(seconds: 120));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(sub.played.where((x) => x == 's1').length, 1, reason: 'once per play');
    });

    test('hearts: on and off for the song now', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      expect(await music.toggleStar(music.player.value.current!), isNull);
      expect(sub.starred, {'s1'});
      expect(music.player.value.current!.starred, isTrue);
      expect(await music.toggleStar(music.player.value.current!), isNull);
      expect(sub.starred, isEmpty);
    });

    test('the queue comes back after a restart of HomeOps (not playing)', () async {
      final songs = await signedIn();
      await music.playSongs(songs, start: 1);
      music.cycleRepeat();
      music.saveNow();
      final again = make();
      addTearDown(again.dispose);
      await again.start();
      final p = again.player.value;
      expect(p.queue.map((s) => s.id), ['s1', 's2', 's3']);
      expect(p.current!.title, 'Second Song');
      expect(p.repeat, MusicRepeat.all);
      expect(p.playing, isFalse);
    });

    // 1.7.0 (owner): "Music app is good but its getting stopped after each
    // song, also not playing next song automnatically".
    test('the player holds the whole queue and goes on by itself; a song that ends counts as played', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      expect(audio.queueIds, ['s1', 's2', 's3'], reason: 'the whole album, not one song');
      expect(audio.queueIndex, 0);
      // The covers for the lock screen and the notification.
      expect(audio.queue.first.art?.queryParameters['id'], 'al-1');
      expect(audio.queue.first.title, 'First Song');
      expect(audio.queue.first.duration, const Duration(seconds: 180));
      final queues = audio.calls.where((c) => c.startsWith('queue')).length;
      audio.finish();
      await _until(() => music.player.value.current!.id == 's2');
      expect(music.player.value.playing, isTrue);
      expect(music.player.value.position, Duration.zero);
      expect(audio.calls.where((c) => c.startsWith('queue')).length, queues, reason: 'the player went on; HomeOps did not start the song');
      await _until(() => sub.played.contains('s1'));
      await _until(() => sub.calls.any((c) => c.$1 == 'scrobble' && c.$2['id'] == 's2' && c.$2['submission'] == 'false'));
      // Changes of Up Next go to the player's queue too.
      final other = (await music.client!.album('al-2')).songs.single;
      music.playNext(other);
      music.addToQueue(songs.first);
      music.move(4, 2);
      music.removeAt(3);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(music.player.value.queue.map((s) => s.id), ['s1', 's2', 's1', 's3']);
      expect(audio.queueIds, ['s1', 's2', 's1', 's3']);
      expect(audio.queueIndex, music.player.value.index);
      audio.finish();
      await _until(() => music.player.value.index == 2);
      expect(music.player.value.current!.id, 's1');
      // Shuffle: the song goes on, only the order around it changes.
      music.setShuffle(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(audio.calls.last, startsWith('order s1,'));
      expect(audio.queueIndex, 0);
      expect(audio.queueIds, music.player.value.queue.map((s) => s.id).toList());
    });

    // 1.7.0 (owner): "integrate it with the OS level player, so that just
    // like other apps i can pause, play, click next, previous, progress bar
    // ... in lock screen, notification panel".
    test('the buttons of the lock screen and the notification do what HomeOps\' own buttons do', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      audio.press(const MediaCommand(MediaCommandKind.pause));
      await _until(() => !music.player.value.playing);
      expect(audio.calls.last, 'pause');
      audio.press(const MediaCommand(MediaCommandKind.play));
      await _until(() => music.player.value.playing);
      expect(audio.calls.last, 'resume');
      audio.press(const MediaCommand(MediaCommandKind.next));
      await _until(() => music.player.value.current!.id == 's2');
      expect(audio.calls.last, 'play s2');
      audio.press(const MediaCommand(MediaCommandKind.previous));
      await _until(() => music.player.value.current!.id == 's1');
      audio.press(const MediaCommand(MediaCommandKind.seek, position: Duration(seconds: 42)));
      await _until(() => music.player.value.position == const Duration(seconds: 42));
      expect(audio.calls.last, 'seek 42');
      audio.press(const MediaCommand(MediaCommandKind.jump, index: 2));
      await _until(() => music.player.value.current!.id == 's3');
      audio.press(const MediaCommand(MediaCommandKind.toggle));
      await _until(() => !music.player.value.playing);
      audio.press(const MediaCommand(MediaCommandKind.stop));
      await _until(() => audio.calls.last == 'stop');
      expect(music.player.value.queue, hasLength(3), reason: 'Stop keeps the queue');
      // Play after Stop: the queue is given to the player again, where it was.
      audio.report(const Duration(seconds: 7));
      await _until(() => music.player.value.position == const Duration(seconds: 7));
      await music.resume();
      expect(audio.calls.last, 'play s3 at 7');
    });

    test('paused from outside HomeOps (a call, a headset): the player shows it', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      audio.outside(false);
      await _until(() => !music.player.value.playing);
      audio.outside(true);
      await _until(() => music.player.value.playing);
      // A song that fails: the message, and Play loads the queue again.
      audio.fail('The song could not be played (test).');
      await _until(() => music.player.value.error != null);
      expect(music.player.value.playing, isFalse);
      final queues = audio.calls.where((c) => c.startsWith('queue')).length;
      await music.resume();
      expect(audio.calls.where((c) => c.startsWith('queue')).length, queues + 1);
      expect(music.player.value.error, isNull);
      expect(music.player.value.playing, isTrue);
    });

    // 1.7.0 (owner): "regarding the play on other device option for
    // speakers, for now route it just like the native player do".
    // 1.8.0 (owner): "sleep timer for music"; "if the timer ends let it wait
    // till the currently playing song complete and turn off".
    test('sleep timer: when the time is up the song plays to its end, then the music stops; Play starts the next song', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      audio.report(const Duration(seconds: 10), of: const Duration(seconds: 180));
      music.setSleepTimer(const Duration(milliseconds: 60));
      expect(music.sleep.value, isNotNull);
      expect(music.sleep.value!.afterSong, isFalse);
      await _until(() => music.sleep.value?.afterSong ?? false);
      expect(music.player.value.playing, isTrue, reason: 'the time is up, but the song goes on');
      expect(audio.calls, isNot(contains('stop')));
      // The song near its end: the music stops before the next one begins.
      audio.report(const Duration(seconds: 179, milliseconds: 900), of: const Duration(seconds: 180));
      await _until(() => audio.calls.contains('stop'));
      expect(music.sleep.value, isNull);
      expect(music.player.value.playing, isFalse);
      expect(music.player.value.current!.id, 's2', reason: 'Play later starts the next song');
      expect(music.player.value.position, Duration.zero);
      await _until(() => sub.played.contains('s1'));
      await music.resume();
      expect(audio.queueIndex, 1);
      expect(audio.calls.last, 'play s2');
      expect(music.player.value.playing, isTrue);
    });

    test('sleep timer "after this song": also when the player has gone on by itself, it stops at the start of the next one', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      music.sleepAfterThisSong();
      expect(music.sleep.value!.afterSong, isTrue);
      audio.finish(); // the player went on to s2 before HomeOps stopped it
      await _until(() => audio.calls.contains('stop'));
      expect(music.player.value.current!.id, 's2');
      expect(music.player.value.position, Duration.zero);
      expect(music.player.value.playing, isFalse);
      expect(music.sleep.value, isNull);
    });

    test('sleep timer: the time is up while paused (nothing to stop); off again; a seek moves the stop', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      await music.pause();
      music.setSleepTimer(const Duration(milliseconds: 40));
      await _until(() => music.sleep.value == null);
      expect(audio.calls, isNot(contains('stop')));

      await music.resume();
      music.setSleepTimer(const Duration(minutes: 30));
      expect(music.sleep.value!.left(DateTime.now()).inMinutes, inInclusiveRange(29, 30));
      music.cancelSleepTimer();
      expect(music.sleep.value, isNull);

      // Waiting for the song: a seek back puts the stop later.
      audio.report(const Duration(seconds: 100), of: const Duration(seconds: 180));
      music.sleepAfterThisSong();
      await music.seek(const Duration(seconds: 179, milliseconds: 800));
      await _until(() => audio.calls.contains('stop'));
      expect(music.player.value.current!.id, 's2');
    });

    test('a long pause lets the system player go (Android keeps the phone awake while it is held); Play goes on where it was', () async {
      final quick = MusicService(shared: shared, local: local, secrets: secrets, audio: () => audio, httpClient: sub.client, releaseAfterPause: const Duration(milliseconds: 60));
      addTearDown(quick.dispose);
      expect(await quick.connect(_address, 'tester', 'test-pass'), isNull);
      final songs = (await quick.client!.album('al-1')).songs;
      await quick.playSongs(songs);
      audio.report(const Duration(seconds: 42), of: const Duration(seconds: 180));
      await _until(() => quick.player.value.position == const Duration(seconds: 42));
      await quick.pause();
      await _until(() => audio.calls.contains('stop'));
      expect(quick.player.value.current!.id, 's1');
      expect(quick.player.value.position, const Duration(seconds: 42));
      await quick.resume();
      expect(audio.calls.last, 'play s1 at 42', reason: 'the player gets the queue again, at the same place');
      expect(quick.player.value.playing, isTrue);
      // Playing: nothing is let go.
      final stops = audio.calls.where((c) => c == 'stop').length;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(audio.calls.where((c) => c == 'stop').length, stops);
    });

    test('the speaker button opens the system\'s own choice of speakers', () async {
      final songs = await signedIn();
      await music.playSongs(songs);
      expect(await music.speakerName(), isNull, reason: 'this device');
      expect(await music.showSpeakers(), isTrue);
      expect(audio.calls.last, 'speakers');
      audio.route = 'Kitchen speaker';
      expect(await music.speakerName(), 'Kitchen speaker');
      audio.hasRoutePicker = false;
      expect(await music.showSpeakers(), isFalse);
      await music.setVolume(0.5);
      expect(audio.calls.last, 'volume 50');
      expect(music.player.value.volume, 0.5);
    });
  });
}
