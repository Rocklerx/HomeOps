import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A stand-in Navidrome (Subsonic API 1.16.1) for tests: a small library of
/// made-up albums and songs, the token check of the real server
/// (t = md5(password + s)), favourites and "played" reports. Nothing leaves
/// the test.
class FakeSubsonic {
  FakeSubsonic({this.user = 'tester', this.password = 'test-pass'});

  final String user;
  String password;

  /// Every request: method and its parameters (without the sign-in ones).
  final List<(String, Map<String, String>)> calls = [];

  /// Songs reported as played (scrobble submission=true).
  final List<String> played = [];
  final Set<String> starred = {};

  /// Answers 500 to everything (a broken server).
  bool broken = false;

  /// What "stream" sends (the emulator check: a real WAV file the Android
  /// player can play); default a few bytes no player plays.
  List<int>? audio;
  String audioType = 'audio/flac';

  /// Whether "download" is allowed (as Navidrome's EnableDownloads).
  bool downloads = true;

  static Map<String, Object?> song(String id, String title, {String album = 'Album One', String albumId = 'al-1', int track = 1, int duration = 200}) => {
        'id': id,
        'title': title,
        'artist': 'Artist A',
        'artistId': 'ar-1',
        'album': album,
        'albumId': albumId,
        'coverArt': albumId,
        'track': track,
        'duration': duration,
        'suffix': 'flac',
        'bitRate': 900,
      };

  late final Map<String, List<Map<String, Object?>>> albumSongs = {
    'al-1': [
      song('s1', 'First Song', track: 1, duration: 180),
      song('s2', 'Second Song', track: 2, duration: 200),
      song('s3', 'Third Song', track: 3, duration: 240),
    ],
    'al-2': [
      song('s4', 'Fourth Song', album: 'Album Two', albumId: 'al-2', track: 1, duration: 150),
    ],
  };

  Map<String, Object?> _album(String id) {
    final songs = albumSongs[id]!;
    return {
      'id': id,
      'name': id == 'al-1' ? 'Album One' : 'Album Two',
      'artist': 'Artist A',
      'artistId': 'ar-1',
      'coverArt': id,
      'songCount': songs.length,
      'duration': songs.fold<int>(0, (a, s) => a + (s['duration']! as int)),
      'year': 2020,
      if (starred.contains(id)) 'starred': '2026-01-01T00:00:00Z',
    };
  }

  http.Client get client => MockClient(_handle);

  Future<http.Response> _handle(http.Request r) async {
    if (broken) return http.Response('oops', 500);
    final m = RegExp(r'/rest/(\w+)\.view$').firstMatch(r.url.path);
    if (m == null) return http.Response('<html>not here</html>', 404);
    final method = m.group(1)!;
    final q = r.url.queryParameters;
    calls.add((method, {for (final e in q.entries) if (!const {'u', 't', 's', 'v', 'c', 'f'}.contains(e.key)) e.key: e.value}));
    final okLogin = q['u'] == user && q['s'] != null && q['t'] == md5.convert(utf8.encode(password + q['s']!)).toString();
    if (!okLogin) return _json({'status': 'failed', 'version': '1.16.1', 'error': {'code': 40, 'message': 'Wrong username or password'}});
    Map<String, Object?> ok(Map<String, Object?> body) => {'status': 'ok', 'version': '1.16.1', 'type': 'navidrome', ...body};
    switch (method) {
      case 'ping':
        return _json(ok({}));
      case 'getAlbumList2':
        return _json(ok({'albumList2': {'album': [_album('al-1'), _album('al-2')]}}));
      case 'getAlbum':
        final id = q['id']!;
        if (!albumSongs.containsKey(id)) return _json({'status': 'failed', 'error': {'code': 70, 'message': 'Album not found'}});
        return _json(ok({'album': {..._album(id), 'song': [for (final s in albumSongs[id]!) {...s, if (starred.contains(s['id'])) 'starred': '2026-01-01T00:00:00Z'}]}}));
      case 'getArtists':
        // One index letter with a single artist: Subsonic JSON may give an
        // object instead of a list.
        return _json(ok({'artists': {'index': {'name': 'A', 'artist': {'id': 'ar-1', 'name': 'Artist A', 'albumCount': 2}}}}));
      case 'getArtist':
        return _json(ok({'artist': {'id': 'ar-1', 'name': 'Artist A', 'albumCount': 2, 'album': [_album('al-1'), _album('al-2')]}}));
      case 'getPlaylists':
        return _json(ok({'playlists': {'playlist': [{'id': 'pl-1', 'name': 'Mix', 'songCount': 2, 'duration': 380}]}}));
      case 'getPlaylist':
        return _json(ok({'playlist': {'id': 'pl-1', 'name': 'Mix', 'songCount': 2, 'entry': [albumSongs['al-1']![1], albumSongs['al-2']![0]]}}));
      case 'search3':
        final text = (q['query'] ?? '').toLowerCase();
        final songs = [for (final l in albumSongs.values) for (final s in l) if ('${s['title']}'.toLowerCase().contains(text)) s];
        return _json(ok({'searchResult3': {'song': songs, 'album': [if ('album one'.contains(text)) _album('al-1')]}}));
      case 'getRandomSongs':
        return _json(ok({'randomSongs': {'song': [for (final l in albumSongs.values) ...l]}}));
      case 'getStarred2':
        return _json(ok({
          'starred2': {
            'song': [for (final l in albumSongs.values) for (final s in l) if (starred.contains(s['id'])) {...s, 'starred': '2026-01-01T00:00:00Z'}],
            'album': [for (final id in albumSongs.keys) if (starred.contains(id)) _album(id)],
          }
        }));
      case 'star':
        starred.addAll([?q['id'], ?q['albumId']]);
        return _json(ok({}));
      case 'unstar':
        starred.removeAll([?q['id'], ?q['albumId']]);
        return _json(ok({}));
      case 'scrobble':
        if (q['submission'] == 'true') played.add(q['id']!);
        return _json(ok({}));
      case 'stream':
        // A few bytes of "audio" (the players in tests never play it), or
        // [audio].
        final bytes = audio ?? List.filled(64, 0);
        return http.Response.bytes(bytes, 200, headers: {'content-type': audioType, 'content-length': '${bytes.length}'});
      case 'download':
        // 1.8.0: the original file (Navidrome can switch downloads off).
        if (!downloads) return _json({'status': 'failed', 'version': '1.16.1', 'error': {'code': 50, 'message': 'Downloads are disabled'}});
        final bytes = audio ?? List.filled(64, 0);
        return http.Response.bytes(bytes, 200, headers: {'content-type': audioType, 'content-length': '${bytes.length}'});
      case 'getCoverArt':
        return http.Response.bytes(const [0x89, 0x50, 0x4e, 0x47], 200, headers: {'content-type': 'image/png'});
    }
    return _json({'status': 'failed', 'error': {'code': 0, 'message': 'Unknown method $method'}});
  }

  static http.Response _json(Map<String, Object?> resp) =>
      http.Response(jsonEncode({'subsonic-response': resp}), 200, headers: {'content-type': 'application/json; charset=utf-8'});

  /// The method names asked for, in order.
  List<String> get methods => [for (final c in calls) c.$1];
}
