import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/companion_repository.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/music/audio_out.dart';
import 'package:homeops/services/music/music_downloads.dart';
import 'package:homeops/services/music/music_service.dart';
import 'package:homeops/services/music/subsonic.dart';
import 'package:path/path.dart' as p;

import '../support/fake_subsonic.dart';

Future<void> _until(bool Function() ok, {Duration max = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(max);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// A documentation address (TEST-NET-1): the stand-in answers.
const _address = '192.0.2.10:4533';

/// 1.8.0 (owner): "how does download music work? If it's saved away from app
/// then implement it (i mean downloading music to the device should not
/// increase app's size, let it increase app's data size)". Downloads go to
/// HomeOps' own data folder (here a temporary folder of the test).
void main() {
  late Directory dir;
  late FakeSubsonic sub;
  late AppDatabase db;
  late SettingsRepository local;
  late SilentAudioOut audio;
  late MusicDownloads downloads;
  late MusicService music;

  String folder() => p.join(dir.path, 'music');
  MusicDownloads makeDownloads() => MusicDownloads(directory: folder(), local: local, httpClient: sub.client);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('homeops-downloads-');
    sub = FakeSubsonic();
    db = AppDatabase.inMemory();
    local = SettingsRepository(db);
    audio = SilentAudioOut();
    downloads = makeDownloads();
    music = MusicService(shared: SharedSettings(db), local: local, secrets: MemorySecretStore(), audio: () => audio, httpClient: sub.client, downloads: downloads);
    expect(await music.connect(_address, 'tester', 'test-pass'), isNull);
  });

  tearDown(() async {
    music.dispose();
    db.close();
    // Windows: a virus scanner may hold a new file for a moment.
    for (var i = 0; i < 10 && dir.existsSync(); i++) {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  });

  Future<List<MusicSong>> album() async => (await music.client!.album('al-1')).songs;
  Future<void> settled() => _until(() => downloads.active.value.isEmpty);

  test('a song is saved in HomeOps\' data folder and plays from that file; the others still stream', () async {
    final songs = await album();
    expect(music.download([songs[0]]), isTrue);
    await _until(() => downloads.isDownloaded('s1'));
    await settled();
    final file = downloads.fileOf('s1')!;
    expect(p.dirname(file), folder());
    expect(File(file).lengthSync(), 64);
    expect(p.basename(file), isNot(contains('s1')), reason: 'a name of its own, not the server\'s id');
    expect(p.extension(file), '.flac', reason: 'the original file');
    expect(sub.calls.where((c) => c.$1 == 'download').single.$2['id'], 's1');
    expect(downloads.totalBytes, 64);
    expect(downloads.coverOf('al-1'), isNotNull, reason: 'its cover is saved too');
    expect(music.coverUrl('al-1')!.isScheme('file'), isTrue);
    final index = jsonDecode(File(p.join(folder(), MusicDownloads.indexName)).readAsStringSync()) as Map;
    expect([for (final s in index['songs'] as List) s['id']], ['s1']);
    expect(jsonEncode(index), isNot(contains('test-pass')));

    await music.playSongs(songs);
    expect(audio.queue[0].url, Uri.file(file));
    expect(audio.queue[0].art!.isScheme('file'), isTrue);
    expect(audio.queue[1].url.path, '/rest/stream.view');
    expect(audio.nowPlaying, Uri.file(file));

    await downloads.remove('s1');
    expect(File(file).existsSync(), isFalse);
    expect(downloads.coverOf('al-1'), isNull, reason: 'no other download uses it');
    expect(downloads.totalBytes, 0);
    expect(music.coverUrl('al-1')!.path, '/rest/getCoverArt.view');
  });

  test('the smaller copy is an MP3 the music server makes; the choice is this device\'s', () async {
    expect(downloads.quality, DownloadQuality.original);
    downloads.quality = DownloadQuality.smaller;
    expect(local.all()[MusicDownloads.qualityKey], 'smaller');
    sub.audioType = 'audio/mpeg';
    final songs = await album();
    music.download([songs[1]]);
    await _until(() => downloads.isDownloaded('s2'));
    await settled();
    final call = sub.calls.lastWhere((c) => c.$1 == 'stream');
    expect(call.$2, containsPair('id', 's2'));
    expect(call.$2, containsPair('format', 'mp3'));
    expect(call.$2, containsPair('maxBitRate', '${MusicDownloads.smallerKbps}'));
    expect(sub.calls.where((c) => c.$1 == 'download'), isEmpty);
    expect(p.extension(downloads.fileOf('s2')!), '.mp3');
    expect(downloads.songs.value['s2']!.quality, DownloadQuality.smaller);
  });

  test('a download the server refuses leaves nothing behind and says why; waiting ones can be stopped', () async {
    sub.downloads = false;
    final songs = await album();
    music.download([songs[0]]);
    await _until(() => downloads.lastError.value != null);
    await settled();
    expect(downloads.lastError.value, contains('Downloads are disabled'));
    expect(downloads.isDownloaded('s1'), isFalse);
    expect(Directory(folder()).listSync(), isEmpty);

    sub.downloads = true;
    music.download(songs);
    downloads.cancel('s3');
    expect(downloads.active.value.keys, ['s1', 's2']);
    music.download([songs[0]]);
    expect(downloads.active.value.keys, ['s1', 's2'], reason: 'a song is not asked for twice');
    await settled();
    expect(downloads.songs.value.keys.toSet(), {'s1', 's2'});
    expect(downloads.lastError.value, isNull);
    expect(sub.calls.where((c) => c.$1 == 'download' && c.$2['id'] == 's3'), isEmpty);
    expect(sub.calls.where((c) => c.$1 == 'download' && c.$2['id'] == 's1'), hasLength(2), reason: 'once refused, once saved');
  });

  test('the downloads come back after a restart; half-saved files and files the list does not know are removed', () async {
    final songs = await album();
    music.download([songs[0], songs[1]]);
    await _until(() => downloads.songs.value.length == 2);
    await settled();
    File(p.join(folder(), 'abcdef.mp3.part')).writeAsStringSync('half');
    File(p.join(folder(), '0123abcd.flac')).writeAsStringSync('not in the list');

    final again = makeDownloads();
    addTearDown(again.dispose);
    await again.load();
    expect(again.songs.value.keys.toSet(), {'s1', 's2'});
    // (load() removes them, also when a scanner held them for a moment.)
    expect(again.fileOf('s1'), downloads.fileOf('s1'));
    expect(again.coverOf('al-1'), isNotNull);
    expect(File(p.join(folder(), 'abcdef.mp3.part')).existsSync(), isFalse);
    expect(File(p.join(folder(), '0123abcd.flac')).existsSync(), isFalse);

    // A file removed by hand: its song is forgotten. (Windows: a virus
    // scanner may still hold the new file for a moment.)
    final s2 = File(downloads.fileOf('s2')!);
    for (var i = 0; i < 20 && s2.existsSync(); i++) {
      try {
        s2.deleteSync();
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    expect(s2.existsSync(), isFalse);
    final third = makeDownloads();
    addTearDown(third.dispose);
    await third.load();
    expect(third.songs.value.keys, ['s1']);
    expect(third.sorted().map((s) => s.title), ['First Song']);
  });

  test('signing out of the music server removes this device\'s downloads; without a server nothing downloads', () async {
    final songs = await album();
    music.download(songs);
    await _until(() => downloads.songs.value.length == 3);
    await settled();
    expect(downloads.sorted().map((s) => s.id), ['s1', 's2', 's3'], reason: 'in the album\'s order');
    await music.forget();
    expect(downloads.songs.value, isEmpty);
    expect(Directory(folder()).existsSync(), isFalse, reason: 'the empty folder goes too');
    expect(music.download(songs), isFalse, reason: 'no music server now');
  });
}
