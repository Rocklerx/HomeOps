import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/companion_repository.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/home_repository.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/home/home_models.dart';
import 'package:homeops/services/home/home_service.dart';
import 'package:homeops/services/music/audio_out.dart';
import 'package:homeops/services/music/music_service.dart';
import 'package:homeops/services/music/subsonic.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_ha.dart';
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
/// navidrome ... Apple music style music player with full conrols and
/// ability to switch the song speaker to echo device, apple tv, or any
/// other speakers".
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
    late FakeHomeAssistant ha;
    late AppDatabase db;
    late MemorySecretStore secrets;
    late SharedSettings shared;
    late SettingsRepository local;
    late HomeRepository repo;
    late HomeService home;
    late SilentAudioOut audio;
    late MusicService music;

    MusicService make() => MusicService(shared: shared, local: local, secrets: secrets, home: home, audio: () => audio, httpClient: sub.client, remoteTick: const Duration(milliseconds: 40));

    setUp(() async {
      sub = FakeSubsonic();
      ha = FakeHomeAssistant(delay: const Duration(milliseconds: 20))..addHome();
      await ha.start();
      db = AppDatabase.inMemory();
      secrets = MemorySecretStore();
      shared = SharedSettings(db);
      local = SettingsRepository(db);
      repo = HomeRepository(db, shared);
      home = HomeService(db: db, secrets: secrets, shared: shared, repo: repo, confirmTimeout: const Duration(milliseconds: 600));
      audio = SilentAudioOut();
      music = make();
    });

    tearDown(() async {
      music.dispose();
      home.dispose();
      await ha.stop();
      db.close();
    });

    Future<List<MusicSong>> signedIn() async {
      expect(await music.connect(_address, 'tester', 'test-pass'), isNull);
      return (await music.client!.album('al-1')).songs;
    }

    Future<void> connectHome(List<String> pick) async {
      await home.configure(home: '127.0.0.1:9', tailscale: ha.base.toString(), token: 'test-token');
      await _until(() => home.status.value.connected);
      var i = 0;
      for (final e in pick) {
        repo.saveDevice(HomeDevice(entityId: e, kind: HomeDevice.guessKind(e, home.entity(e)?.attributes ?? const {}), sortOrder: i++));
      }
    }

    List<Map<String, Object?>> haCalls(String service) => [for (final c in ha.calls) if (c['service'] == service) c];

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

    test('speakers: this device, the Apple TV and Echos picked for Home, and other speakers that play links', () async {
      ha.put('media_player.kitchen', 'idle', {'friendly_name': 'Kitchen speaker', 'supported_features': 512 | 1 | 4});
      ha.put('media_player.tv_box', 'idle', {'friendly_name': 'TV box', 'supported_features': 1});
      await connectHome(['media_player.echo_1', 'media_player.apple_tv']);
      final outs = music.outputs();
      expect(outs.first, MusicOutput.device);
      expect([for (final o in outs) (o.kind, o.id)], [
        (OutputKind.device, 'device'),
        (OutputKind.echoBluetooth, 'media_player.echo_1'),
        (OutputKind.speaker, 'media_player.apple_tv'),
        (OutputKind.speaker, 'media_player.kitchen'),
      ], reason: 'Echo 2 is not picked and plays no links; the TV box cannot play media');
    });

    test('a song on the Apple TV: the link through Home Assistant, pause, play, and the next song when it ends', () async {
      final songs = await signedIn();
      await connectHome(['media_player.apple_tv']);
      ha.put('media_player.apple_tv', 'idle');
      await music.playSongs(songs);
      expect(await music.setOutput(MusicOutput.speaker('media_player.apple_tv', 'Living room Apple TV')), isNull);
      expect(audio.calls, contains('stop'), reason: 'no longer played here');
      final play = haCalls('play_media').last;
      final data = (play['service_data']! as Map).cast<String, Object?>();
      expect(data['media_content_type'], 'music');
      final link = Uri.parse(data['media_content_id']! as String);
      expect(link.path, '/rest/stream.view');
      expect(link.queryParameters['id'], 's1');
      expect(link.queryParameters.containsKey('p'), isFalse, reason: 'no password in the link');
      expect((play['target']! as Map)['entity_id'], 'media_player.apple_tv');
      await _until(() => music.player.value.playing && !music.player.value.loading);

      await music.pause();
      expect(haCalls('media_pause'), hasLength(1));
      await music.resume();
      expect(haCalls('media_play'), hasLength(1));

      // The Apple TV finished the song.
      ha.put('media_player.apple_tv', 'idle', {'media_content_id': null});
      await _until(() => music.player.value.current!.id == 's2');
      await _until(() => haCalls('play_media').any((c) => Uri.parse('${(c['service_data']! as Map)['media_content_id']}').queryParameters['id'] == 's2'));
      await _until(() => home.entity('media_player.apple_tv')!.playing && !music.player.value.loading);

      // Back to this device: the speaker stops, the song goes on here.
      expect(await music.setOutput(MusicOutput.device), isNull);
      expect(haCalls('media_stop'), isNotEmpty);
      expect(audio.calls.last, startsWith('play s2'));
    });

    test('an Echo by Bluetooth: this device\'s name is picked once, the Echo connects, and goes back to its speaker', () async {
      final songs = await signedIn();
      await connectHome(['media_player.echo_1']);
      ha.put('media_player.echo_1', 'idle', {'source_list': ['Local Speaker', 'Phone A'], 'source': 'Local Speaker'});
      await _until(() => home.entity('media_player.echo_1')?.sourceList.length == 2);
      await music.playSongs(songs);
      final echo = music.outputs().firstWhere((o) => o.kind == OutputKind.echoBluetooth);
      expect(await music.setOutput(echo), contains('Bluetooth name'));
      expect(music.echoBluetoothChoices(echo.id), ['Phone A']);
      music.setEchoBluetoothName(echo.id, 'Phone A');
      final stops = audio.calls.where((c) => c == 'stop').length;
      expect(await music.setOutput(echo), isNull);
      final sel = haCalls('select_source').last;
      expect((sel['service_data']! as Map)['source'], 'Phone A');
      expect(audio.calls.where((c) => c == 'stop').length, stops, reason: 'the song plays on here, without a break');
      expect(music.player.value.note, contains('Bluetooth'));
      expect(await music.setOutput(MusicOutput.device), isNull);
      expect((haCalls('select_source').last['service_data']! as Map)['source'], 'Local Speaker');
    });
  });
}
