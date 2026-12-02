import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// 1.6.0 music (owner: "Build a music player inside this app which uses
/// navidrome"): the Subsonic API that Navidrome speaks
/// (https://www.subsonic.org/pages/api.jsp, version 1.16.1), read only
/// except for favourites and "played".

/// A song on the music server.
@immutable
class MusicSong {
  const MusicSong({
    required this.id,
    required this.title,
    this.artist = '',
    this.album = '',
    this.albumId,
    this.artistId,
    this.coverArt,
    this.duration,
    this.track,
    this.disc,
    this.year,
    this.genre,
    this.starred = false,
    this.suffix,
    this.bitRate,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String? albumId;
  final String? artistId;
  final String? coverArt;
  final Duration? duration;
  final int? track;
  final int? disc;
  final int? year;
  final String? genre;
  final bool starred;

  /// File type (mp3, flac, ...) and kbit/s, as the server reports them.
  final String? suffix;
  final int? bitRate;

  MusicSong copyWith({bool? starred}) => MusicSong(
        id: id,
        title: title,
        artist: artist,
        album: album,
        albumId: albumId,
        artistId: artistId,
        coverArt: coverArt,
        duration: duration,
        track: track,
        disc: disc,
        year: year,
        genre: genre,
        starred: starred ?? this.starred,
        suffix: suffix,
        bitRate: bitRate,
      );

  static MusicSong? fromJson(Object? j) {
    if (j is! Map || j['id'] == null) return null;
    return MusicSong(
      id: '${j['id']}',
      title: _text(j['title']) ?? 'Untitled',
      artist: _text(j['artist']) ?? '',
      album: _text(j['album']) ?? '',
      albumId: _text(j['albumId']),
      artistId: _text(j['artistId']),
      coverArt: _text(j['coverArt']),
      duration: _int(j['duration']) == null ? null : Duration(seconds: _int(j['duration'])!),
      track: _int(j['track']),
      disc: _int(j['discNumber']),
      year: _int(j['year']),
      genre: _text(j['genre']),
      starred: j['starred'] != null,
      suffix: _text(j['suffix']),
      bitRate: _int(j['bitRate']),
    );
  }

  /// For the saved queue on this device.
  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        'albumId': ?albumId,
        'artistId': ?artistId,
        'coverArt': ?coverArt,
        if (duration != null) 'duration': duration!.inSeconds,
        'track': ?track,
        'discNumber': ?disc,
        'year': ?year,
        'genre': ?genre,
        if (starred) 'starred': true,
        'suffix': ?suffix,
        'bitRate': ?bitRate,
      };

  @override
  bool operator ==(Object other) => other is MusicSong && other.id == id && other.starred == starred;

  @override
  int get hashCode => Object.hash(id, starred);
}

/// An album with its songs (when read with [SubsonicClient.album]).
@immutable
class MusicAlbum {
  const MusicAlbum({
    required this.id,
    required this.name,
    this.artist = '',
    this.artistId,
    this.coverArt,
    this.songCount = 0,
    this.duration,
    this.year,
    this.genre,
    this.starred = false,
    this.songs = const [],
  });

  final String id;
  final String name;
  final String artist;
  final String? artistId;
  final String? coverArt;
  final int songCount;
  final Duration? duration;
  final int? year;
  final String? genre;
  final bool starred;
  final List<MusicSong> songs;

  MusicAlbum copyWith({bool? starred}) => MusicAlbum(
        id: id,
        name: name,
        artist: artist,
        artistId: artistId,
        coverArt: coverArt,
        songCount: songCount,
        duration: duration,
        year: year,
        genre: genre,
        starred: starred ?? this.starred,
        songs: songs,
      );

  static MusicAlbum? fromJson(Object? j) {
    if (j is! Map || j['id'] == null) return null;
    return MusicAlbum(
      id: '${j['id']}',
      name: _text(j['name']) ?? _text(j['title']) ?? _text(j['album']) ?? 'Untitled',
      artist: _text(j['artist']) ?? '',
      artistId: _text(j['artistId']),
      coverArt: _text(j['coverArt']),
      songCount: _int(j['songCount']) ?? 0,
      duration: _int(j['duration']) == null ? null : Duration(seconds: _int(j['duration'])!),
      year: _int(j['year']),
      genre: _text(j['genre']),
      starred: j['starred'] != null,
      songs: [for (final s in _list(j['song'])) ?MusicSong.fromJson(s)],
    );
  }
}

@immutable
class MusicArtist {
  const MusicArtist({required this.id, required this.name, this.albumCount = 0, this.coverArt, this.starred = false});

  final String id;
  final String name;
  final int albumCount;
  final String? coverArt;
  final bool starred;

  static MusicArtist? fromJson(Object? j) {
    if (j is! Map || j['id'] == null) return null;
    return MusicArtist(
      id: '${j['id']}',
      name: _text(j['name']) ?? 'Unknown artist',
      albumCount: _int(j['albumCount']) ?? 0,
      coverArt: _text(j['coverArt']),
      starred: j['starred'] != null,
    );
  }
}

@immutable
class MusicPlaylist {
  const MusicPlaylist({required this.id, required this.name, this.songCount = 0, this.duration, this.coverArt, this.owner, this.songs = const []});

  final String id;
  final String name;
  final int songCount;
  final Duration? duration;
  final String? coverArt;
  final String? owner;
  final List<MusicSong> songs;

  static MusicPlaylist? fromJson(Object? j) {
    if (j is! Map || j['id'] == null) return null;
    return MusicPlaylist(
      id: '${j['id']}',
      name: _text(j['name']) ?? 'Playlist',
      songCount: _int(j['songCount']) ?? 0,
      duration: _int(j['duration']) == null ? null : Duration(seconds: _int(j['duration'])!),
      coverArt: _text(j['coverArt']),
      owner: _text(j['owner']),
      songs: [for (final s in _list(j['entry'])) ?MusicSong.fromJson(s)],
    );
  }
}

/// What a search found.
typedef MusicSearch = ({List<MusicArtist> artists, List<MusicAlbum> albums, List<MusicSong> songs});

/// The server said no, or could not be read.
class SubsonicException implements Exception {
  const SubsonicException(this.message, {this.code});

  /// Subsonic error code (40 = wrong user name or password, 70 = not
  /// found, ...); null when the server could not be read at all.
  final int? code;
  final String message;

  bool get wrongLogin => code == 40 || code == 41 || code == 44;

  @override
  String toString() => message;
}

/// A Subsonic / Navidrome server. Signs every request with a token (MD5 of
/// the password and a random salt), so the password itself is never sent.
class SubsonicClient {
  SubsonicClient({required Uri base, required this.user, required String password, http.Client? client, String? salt, this.timeout = const Duration(seconds: 20)})
      : base = normalizeBase(base),
        _client = client ?? http.Client(),
        _ownClient = client == null,
        _salt = salt ?? _randomSalt(),
        _password = password;

  static const apiVersion = '1.16.1';
  static const clientName = 'HomeOps';

  final Uri base;
  final String user;
  final Duration timeout;
  final http.Client _client;
  final bool _ownClient;
  final String _password;

  /// One salt per client: picture and song links stay the same (pictures
  /// are cached by their link).
  final String _salt;

  /// `http://host:4533` with a trailing slash on its path; "host:4533" alone
  /// becomes http.
  static Uri normalizeBase(Uri u) {
    var b = u;
    if (!b.hasScheme || b.host.isEmpty) b = Uri.parse('http://${u.toString().replaceFirst(RegExp('^/+'), '')}');
    final path = b.path.endsWith('/') ? b.path : '${b.path}/';
    return Uri(scheme: b.scheme, userInfo: b.userInfo.isEmpty ? null : b.userInfo, host: b.host, port: b.hasPort ? b.port : null, path: path);
  }

  /// Reads an address the owner typed ("192.168.1.20:4533", with or without
  /// http://). Null when it is not an address.
  static Uri? parseAddress(String text) {
    final t = text.trim();
    if (t.isEmpty || t.contains(' ')) return null;
    final u = Uri.tryParse(t.contains('://') ? t : 'http://$t');
    if (u == null || u.host.isEmpty || !(u.scheme == 'http' || u.scheme == 'https')) return null;
    return normalizeBase(u);
  }

  static String _randomSalt() {
    final r = Random.secure();
    return List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  Map<String, String> get _auth => {
        'u': user,
        't': md5.convert(utf8.encode(_password + _salt)).toString(),
        's': _salt,
        'v': apiVersion,
        'c': clientName,
      };

  /// The link of a method (`rest/<method>.view`).
  Uri link(String method, [Map<String, String> params = const {}]) =>
      base.replace(path: '${base.path}rest/$method.view', queryParameters: {..._auth, ...params});

  Future<Map<String, Object?>> _call(String method, [Map<String, String> params = const {}]) async {
    final http.Response r;
    try {
      r = await _client.get(link(method, {'f': 'json', ...params})).timeout(timeout);
    } on TimeoutException {
      throw const SubsonicException('The music server did not answer in time.');
    } catch (e) {
      throw SubsonicException('The music server cannot be reached ($e).');
    }
    if (r.statusCode == 401 || r.statusCode == 403) throw SubsonicException('The music server refused the sign-in (${r.statusCode}).', code: 40);
    if (r.statusCode != 200) throw SubsonicException('The music server answered ${r.statusCode}.');
    Object? j;
    try {
      j = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      throw const SubsonicException('This address does not answer like a Navidrome (Subsonic) server.');
    }
    final resp = j is Map ? j['subsonic-response'] : null;
    if (resp is! Map) throw const SubsonicException('This address does not answer like a Navidrome (Subsonic) server.');
    if (resp['status'] != 'ok') {
      final e = resp['error'];
      final code = e is Map ? _int(e['code']) : null;
      final msg = e is Map ? _text(e['message']) : null;
      throw SubsonicException(code == 40 ? 'Wrong user name or password.' : (msg ?? 'The music server reported an error.'), code: code);
    }
    return resp.cast<String, Object?>();
  }

  /// Checks the address, user name and password.
  Future<void> ping() => _call('ping');

  /// Albums: [type] newest (recently added), recent (recently played),
  /// frequent (most played), random, alphabeticalByName, starred.
  Future<List<MusicAlbum>> albums({String type = 'newest', int size = 40, int offset = 0}) async {
    final r = await _call('getAlbumList2', {'type': type, 'size': '$size', 'offset': '$offset'});
    return [for (final a in _list(_map(r['albumList2'])?['album'])) ?MusicAlbum.fromJson(a)];
  }

  /// An album with its songs.
  Future<MusicAlbum> album(String id) async {
    final r = await _call('getAlbum', {'id': id});
    final a = MusicAlbum.fromJson(r['album']);
    if (a == null) throw const SubsonicException('The album was not found.', code: 70);
    return a;
  }

  /// All artists, A to Z.
  Future<List<MusicArtist>> artists() async {
    final r = await _call('getArtists');
    final out = <MusicArtist>[];
    for (final i in _list(_map(r['artists'])?['index'])) {
      for (final a in _list(_map(i)?['artist'])) {
        final x = MusicArtist.fromJson(a);
        if (x != null) out.add(x);
      }
    }
    return out;
  }

  /// An artist and their albums.
  Future<(MusicArtist, List<MusicAlbum>)> artist(String id) async {
    final r = await _call('getArtist', {'id': id});
    final a = MusicArtist.fromJson(r['artist']);
    if (a == null) throw const SubsonicException('The artist was not found.', code: 70);
    return (a, [for (final x in _list(_map(r['artist'])?['album'])) ?MusicAlbum.fromJson(x)]);
  }

  Future<List<MusicPlaylist>> playlists() async {
    final r = await _call('getPlaylists');
    return [for (final p in _list(_map(r['playlists'])?['playlist'])) ?MusicPlaylist.fromJson(p)];
  }

  /// A playlist with its songs.
  Future<MusicPlaylist> playlist(String id) async {
    final r = await _call('getPlaylist', {'id': id});
    final p = MusicPlaylist.fromJson(r['playlist']);
    if (p == null) throw const SubsonicException('The playlist was not found.', code: 70);
    return p;
  }

  Future<MusicSearch> search(String query, {int artists = 8, int albums = 12, int songs = 30}) async {
    final r = await _call('search3', {'query': query, 'artistCount': '$artists', 'albumCount': '$albums', 'songCount': '$songs'});
    final s = _map(r['searchResult3']);
    return (
      artists: [for (final a in _list(s?['artist'])) ?MusicArtist.fromJson(a)],
      albums: [for (final a in _list(s?['album'])) ?MusicAlbum.fromJson(a)],
      songs: [for (final a in _list(s?['song'])) ?MusicSong.fromJson(a)],
    );
  }

  Future<List<MusicSong>> randomSongs({int size = 50}) async {
    final r = await _call('getRandomSongs', {'size': '$size'});
    return [for (final s in _list(_map(r['randomSongs'])?['song'])) ?MusicSong.fromJson(s)];
  }

  /// The favourites (hearts).
  Future<MusicSearch> starred() async {
    final r = await _call('getStarred2');
    final s = _map(r['starred2']);
    return (
      artists: [for (final a in _list(s?['artist'])) ?MusicArtist.fromJson(a)],
      albums: [for (final a in _list(s?['album'])) ?MusicAlbum.fromJson(a)],
      songs: [for (final a in _list(s?['song'])) ?MusicSong.fromJson(a)],
    );
  }

  /// Heart on or off for a song ([songId]) or an album ([albumId]).
  Future<void> star({String? songId, String? albumId, required bool on}) =>
      _call(on ? 'star' : 'unstar', {'id': ?songId, 'albumId': ?albumId});

  /// Tells the server a song is playing ([submission] false) or was played.
  Future<void> scrobble(String songId, {required bool submission, DateTime? at}) =>
      _call('scrobble', {'id': songId, 'submission': '$submission', if (at != null) 'time': '${at.millisecondsSinceEpoch}'});

  /// The song itself, for the player (here or on a speaker).
  Uri streamUrl(String songId) => link('stream', {'id': songId});

  /// A cover picture, [size] pixels square.
  Uri coverUrl(String coverId, {int size = 300}) => link('getCoverArt', {'id': coverId, 'size': '$size'});

  void close() {
    if (_ownClient) _client.close();
  }
}

Map<String, Object?>? _map(Object? v) => v is Map ? v.cast<String, Object?>() : null;

/// A Subsonic JSON field that is a list, or a single object when there is
/// only one, or missing.
List<Object?> _list(Object? v) => v is List ? v : (v == null ? const [] : [v]);

String? _text(Object? v) => v == null ? null : ('$v'.trim().isEmpty ? null : '$v'.trim());

int? _int(Object? v) => v is int ? v : (v is num ? v.round() : (v is String ? int.tryParse(v) : null));
