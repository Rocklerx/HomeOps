import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/app_log.dart';
import '../../data/companion_repository.dart';
import '../../data/repositories.dart';
import '../../data/secret_store.dart';
import '../home/ha_client.dart' show MediaFeature;
import '../home/home_models.dart';
import '../home/home_service.dart';
import 'audio_out.dart';
import 'subsonic.dart';

/// 1.6.0 music (owner: "a Apple music style music player with full conrols
/// and ability to switch the song speaker to echo device, apple tv, or any
/// other speakers").

enum MusicRepeat { off, all, one }

enum OutputKind {
  /// This phone, tablet or computer.
  device,

  /// A Home Assistant speaker that plays a link itself (Apple TV, Google /
  /// Chromecast, Sonos, ...): media_player.play_media.
  speaker,

  /// An Echo: Echos cannot play a link, so this device plays and the Echo
  /// is asked to connect to it by Bluetooth (media_player.select_source with
  /// this device's Bluetooth name).
  echoBluetooth,
}

/// Where the music plays.
@immutable
class MusicOutput {
  const MusicOutput._(this.kind, this.id, this.name);

  static const device = MusicOutput._(OutputKind.device, 'device', 'This device');

  factory MusicOutput.speaker(String entityId, String name) => MusicOutput._(OutputKind.speaker, entityId, name);
  factory MusicOutput.echo(String entityId, String name) => MusicOutput._(OutputKind.echoBluetooth, entityId, name);

  final OutputKind kind;

  /// 'device' or the media_player entity.
  final String id;
  final String name;

  bool get remote => kind == OutputKind.speaker;

  @override
  bool operator ==(Object other) => other is MusicOutput && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

@immutable
class MusicPlayerState {
  const MusicPlayerState({
    this.queue = const [],
    this.index = -1,
    this.playing = false,
    this.loading = false,
    this.position = Duration.zero,
    this.duration,
    this.shuffle = false,
    this.repeat = MusicRepeat.off,
    this.output = MusicOutput.device,
    this.volume = 1.0,
    this.error,
    this.note,
  });

  final List<MusicSong> queue;
  final int index;
  final bool playing;

  /// Starting a song (here or on a speaker).
  final bool loading;
  final Duration position;

  /// As the player measured it (else the server's length of the song).
  final Duration? duration;
  final bool shuffle;
  final MusicRepeat repeat;
  final MusicOutput output;
  final double volume;

  /// Why the last song did not play.
  final String? error;

  /// A short note about the speaker ("Sent; the speaker did not report ...").
  final String? note;

  MusicSong? get current => index >= 0 && index < queue.length ? queue[index] : null;
  List<MusicSong> get upNext => index < 0 ? queue : queue.sublist(min(index + 1, queue.length));
  Duration get length => duration ?? current?.duration ?? Duration.zero;
  bool get hasSong => current != null;

  MusicPlayerState copyWith({
    List<MusicSong>? queue,
    int? index,
    bool? playing,
    bool? loading,
    Duration? position,
    Duration? duration,
    bool clearDuration = false,
    bool? shuffle,
    MusicRepeat? repeat,
    MusicOutput? output,
    double? volume,
    String? error,
    bool clearError = false,
    String? note,
    bool clearNote = false,
  }) =>
      MusicPlayerState(
        queue: queue ?? this.queue,
        index: index ?? this.index,
        playing: playing ?? this.playing,
        loading: loading ?? this.loading,
        position: position ?? this.position,
        duration: clearDuration ? null : (duration ?? this.duration),
        shuffle: shuffle ?? this.shuffle,
        repeat: repeat ?? this.repeat,
        output: output ?? this.output,
        volume: volume ?? this.volume,
        error: clearError ? null : (error ?? this.error),
        note: clearNote ? null : (note ?? this.note),
      );
}

/// The music server connection, the library and the player.
class MusicService {
  MusicService({
    required SharedSettings shared,
    required SettingsRepository local,
    required SecretStore secrets,
    required HomeService home,
    AudioOut Function()? audio,
    http.Client? httpClient,
    DateTime Function()? clock,
    this.onSecretChanged,
    this.onPlaying,
    Duration remoteTick = const Duration(seconds: 1),
  })  : _shared = shared,
        _local = local,
        _secrets = secrets,
        _home = home,
        _audioFactory = audio ?? PluginAudioOut.new,
        _http = httpClient,
        _clock = clock ?? DateTime.now,
        _remoteTick = remoteTick {
    player.addListener(() {
      hasSong.value = player.value.hasSong;
      _holdCheck();
    });
  }

  /// "Title · Artist" while music plays, null when it stops (Android keeps
  /// HomeOps running meanwhile, with a notification, so the next song still
  /// starts with the screen off).
  final void Function(String? playing)? onPlaying;
  String? _held;

  void _holdCheck() {
    final s = player.value;
    final song = s.current;
    final t = s.playing && song != null ? '${song.title}${song.artist.isEmpty ? '' : ' · ${song.artist}'}' : null;
    if (t == _held) return;
    _held = t;
    onPlaying?.call(t);
  }

  static const serverKey = 'music.server';
  static const userKey = 'music.user';

  /// This device's queue (local, not synced).
  static const queueKey = 'music.queue';

  /// This device's Bluetooth name as an Echo lists it (local: every device
  /// has its own): `music.echoBluetooth.<entity>`.
  static String echoNameKey(String entityId) => 'music.echoBluetooth.$entityId';

  final SharedSettings _shared;
  final SettingsRepository _local;
  final SecretStore _secrets;
  final HomeService _home;
  final AudioOut Function() _audioFactory;
  final http.Client? _http;
  final DateTime Function() _clock;
  final Duration _remoteTick;

  /// The password changed (sync passes it to the other devices).
  final VoidCallback? onSecretChanged;

  /// (A song that was starting when HomeOps closed changes nothing any more.)
  final ValueNotifier<MusicPlayerState> player = _Quiet(const MusicPlayerState());

  /// Whether a song is in the player (changes far less often than [player]:
  /// the shell shows the mini player by it).
  final ValueNotifier<bool> hasSong = _Quiet(false);

  /// Changes of the connection (configured, signed in, error).
  final ValueNotifier<MusicStatus> status = _Quiet(const MusicStatus());

  SubsonicClient? _client;
  AudioOut? _audio;
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _remoteTimer;
  Timer? _saveTimer;
  bool _disposed = false;
  List<MusicSong>? _unshuffled;
  final _cache = <String, (DateTime, Object)>{};

  // Played-song reports (scrobble) for the song now.
  String? _nowPlayingSent;
  String? _playedSent;

  // A song on a Home Assistant speaker.
  DateTime? _remoteStarted;
  Duration _remoteOffset = Duration.zero;
  bool _remoteSawPlaying = false;
  bool _userPaused = false;

  SubsonicClient? get client => _client;
  String get address => _shared.get(serverKey) ?? '';
  String get user => _shared.get(userKey) ?? '';
  bool get configured => address.isNotEmpty && user.isNotEmpty;

  AudioOut get _out => _audio ??= _startAudio();

  AudioOut _startAudio() {
    final a = _audioFactory();
    _subs
      ..add(a.position.listen(_localPosition))
      ..add(a.duration.listen((d) {
        if (player.value.output.remote || d <= Duration.zero) return;
        player.value = player.value.copyWith(duration: d);
      }))
      ..add(a.completed.listen((_) {
        if (player.value.output.remote) return;
        unawaited(_ended());
      }))
      ..add(a.errors.listen((m) {
        if (player.value.output.remote) return;
        player.value = player.value.copyWith(playing: false, loading: false, error: m);
      }));
    return a;
  }

  /// Reads the saved server, password and queue.
  Future<void> start() async {
    await reload();
    _restoreQueue();
  }

  /// Again after the sync brought another server or password.
  Future<void> reload() async {
    final base = SubsonicClient.parseAddress(address);
    final password = await _secrets.read(SecretKeys.musicPassword);
    if (_disposed) return;
    if (base == null || user.isEmpty || password == null || password.isEmpty) {
      _client?.close();
      _client = null;
      status.value = MusicStatus(configured: configured, signedIn: false);
      return;
    }
    if (_client != null && _client!.base == base && _client!.user == user && _clientPassword == password) {
      status.value = status.value.copyWith(configured: true, signedIn: true);
      return;
    }
    _client?.close();
    _client = SubsonicClient(base: base, user: user, password: password, client: _http);
    _clientPassword = password;
    _cache.clear();
    status.value = const MusicStatus(configured: true, signedIn: true);
  }

  String? _clientPassword;

  /// Signs in to the music server at [addressText]; null when it worked,
  /// else what went wrong. Nothing is saved when it does not work.
  Future<String?> connect(String addressText, String userName, String password) async {
    final base = SubsonicClient.parseAddress(addressText);
    if (base == null) return 'That is not an address. Type it like 192.168.1.20:4533 or http://music.example:4533.';
    final u = userName.trim();
    if (u.isEmpty) return 'Type the user name.';
    if (password.isEmpty) return 'Type the password.';
    final c = SubsonicClient(base: base, user: u, password: password, client: _http);
    try {
      await c.ping();
    } on SubsonicException catch (e) {
      c.close();
      return e.message;
    }
    _shared.set(serverKey, base.toString());
    _shared.set(userKey, u);
    await _secrets.write(SecretKeys.musicPassword, password);
    _client?.close();
    _client = c;
    _clientPassword = password;
    _cache.clear();
    status.value = const MusicStatus(configured: true, signedIn: true);
    onSecretChanged?.call();
    log.i('music', 'Signed in to the music server');
    return null;
  }

  /// Forgets the server on all devices (and stops the music).
  Future<void> forget() async {
    await stop();
    _shared.set(serverKey, '');
    _shared.set(userKey, '');
    await _secrets.delete(SecretKeys.musicPassword);
    _client?.close();
    _client = null;
    _cache.clear();
    player.value = const MusicPlayerState();
    _local.remove(queueKey);
    status.value = const MusicStatus();
    onSecretChanged?.call();
  }

  /// [load] once per [maxAge] for [key] (the library pages).
  Future<T> cached<T extends Object>(String key, Future<T> Function(SubsonicClient c) load, {Duration maxAge = const Duration(minutes: 10), bool refresh = false}) async {
    final c = _client;
    if (c == null) throw const SubsonicException('The music server is not set up.');
    final hit = _cache[key];
    if (!refresh && hit != null && _clock().difference(hit.$1) < maxAge && hit.$2 is T) return hit.$2 as T;
    final v = await load(c);
    _cache[key] = (_clock(), v);
    return v;
  }

  Uri? coverUrl(String? coverId, {int size = 300}) => coverId == null ? null : _client?.coverUrl(coverId, size: size);

  // ---- the queue ------------------------------------------------------------

  /// Plays [songs] from [start] (or all of them shuffled).
  Future<void> playSongs(List<MusicSong> songs, {int start = 0, bool shuffle = false}) async {
    if (songs.isEmpty) return;
    var queue = [...songs];
    var index = start.clamp(0, songs.length - 1);
    _unshuffled = null;
    if (shuffle) {
      _unshuffled = queue;
      final first = shuffle && start == 0 ? queue[Random().nextInt(queue.length)] : queue[index];
      final rest = [...queue]..remove(first);
      rest.shuffle();
      queue = [first, ...rest];
      index = 0;
    }
    player.value = player.value.copyWith(queue: queue, index: index, shuffle: shuffle, clearError: true, clearNote: true);
    await _startCurrent();
  }

  /// Play / pause.
  Future<void> toggle() => player.value.playing ? pause() : resume();

  Future<void> pause() async {
    final s = player.value;
    if (!s.hasSong) return;
    _userPaused = true;
    if (s.output.remote) {
      await _home.media(s.output.id, 'pause');
      _remoteOffset = _remotePosition();
      _remoteStarted = null;
    } else {
      await _out.pause();
    }
    player.value = player.value.copyWith(playing: false);
    _saveSoon();
  }

  Future<void> resume() async {
    final s = player.value;
    if (!s.hasSong) return;
    _userPaused = false;
    if (s.output.remote) {
      final e = _home.entity(s.output.id);
      if (e != null && (e.paused || e.playing)) {
        await _home.media(s.output.id, 'play');
        _remoteStarted = _clock();
      } else {
        // The speaker forgot the song: start it again where it was.
        await _startCurrent(at: s.position);
        return;
      }
    } else if (_audio == null || s.error != null || _localIdle) {
      await _startCurrent(at: s.position);
      return;
    } else {
      await _out.resume();
    }
    player.value = player.value.copyWith(playing: true, clearError: true);
  }

  /// Nothing loaded in the player here (after a restart of HomeOps).
  bool _localIdle = true;

  Future<void> next() async {
    final s = player.value;
    if (s.queue.isEmpty) return;
    if (s.index + 1 < s.queue.length) {
      player.value = s.copyWith(index: s.index + 1, position: Duration.zero, clearDuration: true);
      await _startCurrent();
    } else if (s.repeat == MusicRepeat.all) {
      player.value = s.copyWith(index: 0, position: Duration.zero, clearDuration: true);
      await _startCurrent();
    } else {
      await stop();
      player.value = player.value.copyWith(index: s.queue.length - 1, position: Duration.zero);
    }
  }

  /// Back to the start of the song, or (in its first 3 seconds) the song
  /// before.
  Future<void> previous() async {
    final s = player.value;
    if (s.queue.isEmpty) return;
    if (s.position > const Duration(seconds: 3) || s.index == 0) {
      await seek(Duration.zero);
      return;
    }
    player.value = s.copyWith(index: s.index - 1, position: Duration.zero, clearDuration: true);
    await _startCurrent();
  }

  /// Plays the song at [index] of the queue.
  Future<void> jumpTo(int index) async {
    final s = player.value;
    if (index < 0 || index >= s.queue.length) return;
    player.value = s.copyWith(index: index, position: Duration.zero, clearDuration: true);
    await _startCurrent();
  }

  Future<void> seek(Duration to) async {
    final s = player.value;
    if (!s.hasSong) return;
    final t = to < Duration.zero ? Duration.zero : to;
    if (s.output.remote) {
      final e = _home.entity(s.output.id);
      if (e != null && e.supports(MediaFeature.seek)) {
        await _home.seekTo(s.output.id, t.inMilliseconds / 1000);
        _remoteOffset = t;
        _remoteStarted = s.playing ? _clock() : null;
      } else {
        // Cannot jump on this speaker: start the song again.
        if (t == Duration.zero) await _startCurrent();
      }
    } else if (_localIdle) {
      await _startCurrent(at: t);
      return;
    } else {
      await _out.seek(t);
    }
    player.value = player.value.copyWith(position: t);
  }

  void setShuffle(bool on) {
    final s = player.value;
    if (on == s.shuffle) return;
    if (on) {
      final cur = s.current;
      _unshuffled = s.queue;
      final rest = [...s.queue]..removeWhere((x) => identical(x, cur));
      rest.shuffle();
      player.value = s.copyWith(shuffle: true, queue: [?cur, ...rest], index: cur == null ? -1 : 0);
    } else {
      final orig = _unshuffled ?? s.queue;
      final cur = s.current;
      final i = cur == null ? -1 : orig.indexWhere((x) => x.id == cur.id);
      player.value = s.copyWith(shuffle: false, queue: orig, index: i < 0 ? s.index.clamp(-1, orig.length - 1) : i);
      _unshuffled = null;
    }
    _saveSoon();
  }

  void cycleRepeat() {
    final s = player.value;
    player.value = s.copyWith(repeat: MusicRepeat.values[(s.repeat.index + 1) % MusicRepeat.values.length]);
    _saveSoon();
  }

  /// After the song now.
  void playNext(MusicSong song) {
    final s = player.value;
    if (!s.hasSong) {
      unawaited(playSongs([song]));
      return;
    }
    final q = [...s.queue]..insert(s.index + 1, song);
    player.value = s.copyWith(queue: q);
    _unshuffled = _unshuffled == null ? null : [..._unshuffled!, song];
    _saveSoon();
  }

  /// At the end of the queue.
  void addToQueue(MusicSong song) {
    final s = player.value;
    if (!s.hasSong) {
      unawaited(playSongs([song]));
      return;
    }
    player.value = s.copyWith(queue: [...s.queue, song]);
    _unshuffled = _unshuffled == null ? null : [..._unshuffled!, song];
    _saveSoon();
  }

  /// Takes the song at [index] out of the queue (not the one playing).
  void removeAt(int index) {
    final s = player.value;
    if (index < 0 || index >= s.queue.length || index == s.index) return;
    final q = [...s.queue]..removeAt(index);
    player.value = s.copyWith(queue: q, index: index < s.index ? s.index - 1 : s.index);
    _saveSoon();
  }

  /// Moves a song in the queue ([to] counted after the removal).
  void move(int from, int to) {
    final s = player.value;
    if (from < 0 || from >= s.queue.length || to < 0 || to >= s.queue.length || from == to) return;
    final q = [...s.queue];
    final x = q.removeAt(from);
    q.insert(to, x);
    var i = s.index;
    if (from == s.index) {
      i = to;
    } else {
      if (from < i) i--;
      if (to <= i) i++;
    }
    player.value = s.copyWith(queue: q, index: i);
    _saveSoon();
  }

  /// Stops and keeps the queue.
  Future<void> stop() async {
    final s = player.value;
    _stopRemoteWatch();
    if (s.output.remote) {
      try {
        await _home.stopMedia(s.output.id);
      } catch (_) {}
    }
    if (_audio != null) await _out.stop();
    _localIdle = true;
    player.value = player.value.copyWith(playing: false, loading: false);
    _saveSoon();
  }

  Future<void> setVolume(double v) async {
    final s = player.value;
    final level = v.clamp(0.0, 1.0);
    player.value = s.copyWith(volume: level);
    switch (s.output.kind) {
      case OutputKind.device:
        await _out.setVolume(level);
      case OutputKind.speaker:
      case OutputKind.echoBluetooth:
        await _home.setVolume(s.output.id, level);
    }
  }

  /// Heart on or off.
  Future<String?> toggleStar(MusicSong song) async {
    final c = _client;
    if (c == null) return 'The music server is not set up.';
    try {
      await c.star(songId: song.id, on: !song.starred);
    } on SubsonicException catch (e) {
      return e.message;
    }
    final changed = song.copyWith(starred: !song.starred);
    final s = player.value;
    player.value = s.copyWith(queue: [for (final x in s.queue) x.id == song.id ? changed : x]);
    _cache.removeWhere((k, _) => k.startsWith('starred'));
    return null;
  }

  // ---- speakers -------------------------------------------------------------

  /// Where the music can play: this device, the Apple TVs and Echos picked
  /// for the Home page, and Home Assistant's other speakers that can play a
  /// link.
  List<MusicOutput> outputs() {
    final out = <MusicOutput>[MusicOutput.device];
    final seen = <String>{};
    for (final d in _home.visibleDevices()) {
      if (d.kind == DeviceKind.appletv) {
        out.add(MusicOutput.speaker(d.entityId, _home.nameOf(d)));
        seen.add(d.entityId);
      } else if (d.kind == DeviceKind.echo) {
        out.add(MusicOutput.echo(d.entityId, _home.nameOf(d)));
        seen.add(d.entityId);
      }
    }
    for (final e in _home.entities) {
      if (!e.entityId.startsWith('media_player.') || seen.contains(e.entityId) || e.unavailable) continue;
      if (isEcho(e.attributes, e.sourceList)) {
        out.add(MusicOutput.echo(e.entityId, e.name));
      } else if (e.supports(MediaFeature.playMedia)) {
        out.add(MusicOutput.speaker(e.entityId, e.name));
      }
    }
    return out;
  }

  /// An Echo in Home Assistant (Alexa Media Player): it lists its own
  /// speaker as "Local Speaker" and reports the Echo that heard the last
  /// request. It cannot play a link.
  static bool isEcho(Map<String, Object?> attributes, List<String> sources) =>
      sources.any((s) => s.toLowerCase() == 'local speaker') || attributes.containsKey('last_called') || attributes.containsKey('bluetooth_list');

  /// This device's Bluetooth name on the Echo [entityId] (picked once).
  String? echoBluetoothName(String entityId) {
    final v = _local.all()[echoNameKey(entityId)];
    return v == null || v.isEmpty ? null : v;
  }

  void setEchoBluetoothName(String entityId, String name) => _local.set(echoNameKey(entityId), name);

  /// The Bluetooth devices the Echo [entityId] knows (Home Assistant's
  /// source list without the Echo's own speaker).
  List<String> echoBluetoothChoices(String entityId) =>
      [for (final s in _home.entity(entityId)?.sourceList ?? const <String>[]) if (s.toLowerCase() != 'local speaker') s];

  /// Moves the music to [to]; the song goes on where it was.
  Future<String?> setOutput(MusicOutput to) async {
    final s = player.value;
    if (to == s.output) return null;
    final at = s.position;
    final wasPlaying = s.playing;
    // Both play from this device (alone or through an Echo by Bluetooth):
    // the song goes on without a break.
    final stayHere = !s.output.remote && !to.remote && _audio != null && !_localIdle;
    // Leave the old one.
    if (s.output.remote) {
      _stopRemoteWatch();
      try {
        await _home.stopMedia(s.output.id);
      } catch (_) {}
    } else if (_audio != null && to.remote) {
      await _out.stop();
      _localIdle = true;
    }
    if (s.output.kind == OutputKind.echoBluetooth && to.kind != OutputKind.echoBluetooth) {
      // The Echo goes back to its own speaker.
      await _home.selectSource(s.output.id, 'Local Speaker');
    }
    String? note;
    if (to.kind == OutputKind.echoBluetooth) {
      final name = echoBluetoothName(to.id);
      if (name == null) return 'Pick this device\'s Bluetooth name for ${to.name} first.';
      final r = await _home.selectSource(to.id, name);
      note = r.accepted ? 'Asked ${to.name} to connect to "$name" by Bluetooth. The music plays from this device.' : r.message;
    }
    player.value = player.value.copyWith(output: to, note: note, clearNote: note == null, clearError: true);
    if (stayHere) {
      // An Echo sets the loudness itself; this device plays at full volume.
      await _out.setVolume(to.kind == OutputKind.device ? player.value.volume : 1.0);
      return null;
    }
    if (s.hasSong && wasPlaying) {
      await _startCurrent(at: at);
    } else if (s.hasSong) {
      player.value = player.value.copyWith(position: at);
    }
    return null;
  }

  // ---- playing ----------------------------------------------------------------

  Future<void> _startCurrent({Duration at = Duration.zero}) async {
    final s = player.value;
    final song = s.current;
    final c = _client;
    if (song == null || _disposed) return;
    if (c == null) {
      player.value = s.copyWith(playing: false, error: 'The music server is not set up.');
      return;
    }
    _userPaused = false;
    _nowPlayingSent = null;
    _playedSent = null;
    final url = c.streamUrl(song.id);
    player.value = s.copyWith(loading: true, playing: true, position: at, clearDuration: true, clearError: true);
    if (s.output.remote) {
      if (_audio != null) {
        await _out.stop();
        _localIdle = true;
      }
      final r = await _home.playUrl(s.output.id, url, title: song.title);
      if (r.outcome == OpOutcome.failed) {
        player.value = player.value.copyWith(playing: false, loading: false, error: r.message);
        return;
      }
      if (at > Duration.zero && (_home.entity(s.output.id)?.supports(MediaFeature.seek) ?? false)) {
        await _home.seekTo(s.output.id, at.inMilliseconds / 1000);
      }
      _remoteOffset = at;
      _remoteStarted = _clock();
      _remoteSawPlaying = false;
      player.value = player.value.copyWith(loading: false, note: r.outcome == OpOutcome.confirmed ? null : r.message, clearNote: r.outcome == OpOutcome.confirmed);
      _startRemoteWatch();
    } else {
      _stopRemoteWatch();
      await _out.setVolume(s.output.kind == OutputKind.device ? s.volume : 1.0);
      await _out.play(url, startAt: at);
      _localIdle = false;
      if (player.value.error == null) player.value = player.value.copyWith(loading: false);
    }
    _report(song, submission: false);
    _saveSoon();
  }

  void _localPosition(Duration p) {
    final s = player.value;
    if (s.output.remote || !s.hasSong) return;
    // About four updates a second are enough for the slider.
    if ((p - s.position).abs() < const Duration(milliseconds: 240) && s.playing && !s.loading) return;
    player.value = s.copyWith(position: p, loading: false);
    _maybePlayed(p);
  }

  void _maybePlayed(Duration p) {
    final s = player.value;
    final song = s.current;
    if (song == null || _playedSent == song.id) return;
    final len = s.length;
    // Counted as played after half of it or four minutes (like Last.fm).
    if ((len > Duration.zero && p * 2 >= len) || p >= const Duration(minutes: 4)) {
      _playedSent = song.id;
      _report(song, submission: true);
    }
  }

  void _report(MusicSong song, {required bool submission}) {
    final c = _client;
    if (c == null) return;
    if (!submission) {
      if (_nowPlayingSent == song.id) return;
      _nowPlayingSent = song.id;
    }
    unawaited(c.scrobble(song.id, submission: submission, at: submission ? _clock() : null).catchError((Object e) {
      log.d('music', 'Scrobble: $e');
    }));
  }

  Future<void> _ended() async {
    if (_disposed) return;
    final s = player.value;
    final song = s.current;
    if (song != null && _playedSent != song.id) {
      _playedSent = song.id;
      _report(song, submission: true);
    }
    if (s.repeat == MusicRepeat.one) {
      await _startCurrent();
      return;
    }
    if (s.index + 1 < s.queue.length || s.repeat == MusicRepeat.all) {
      await next();
    } else {
      _localIdle = true;
      _stopRemoteWatch();
      player.value = s.copyWith(playing: false, position: Duration.zero);
      _saveSoon();
    }
  }

  // ---- a song on a Home Assistant speaker ------------------------------------

  Duration _remotePosition() {
    final s = player.value;
    final e = _home.entity(s.output.id);
    final reported = e?.positionAt(_clock());
    if (reported != null && _remoteSawPlaying) return Duration(milliseconds: (reported * 1000).round());
    final started = _remoteStarted;
    return started == null ? _remoteOffset : _remoteOffset + _clock().difference(started);
  }

  void _startRemoteWatch() {
    // Never twice: a second listener would outlive _stopRemoteWatch and
    // take the speaker's "stopped" for the end of a song.
    _stopRemoteWatch();
    _remoteTimer = Timer.periodic(_remoteTick, (_) => _remoteCheck());
    _home.tick.addListener(_remoteCheck);
  }

  void _stopRemoteWatch() {
    _remoteTimer?.cancel();
    _remoteTimer = null;
    _home.tick.removeListener(_remoteCheck);
  }

  bool _remoteEnding = false;

  void _remoteCheck() {
    final s = player.value;
    if (!s.output.remote || !s.hasSong || _disposed) return;
    final e = _home.entity(s.output.id);
    final now = _clock();
    final playing = e?.playing ?? false;
    if (playing) _remoteSawPlaying = true;
    final pos = _remotePosition();
    final len = s.length;
    var ended = false;
    if (_remoteSawPlaying && !playing && !_userPaused && e != null) {
      if (e.paused) {
        // Paused on the speaker itself.
        _remoteOffset = pos;
        _remoteStarted = null;
        player.value = s.copyWith(playing: false, position: pos);
        return;
      }
      ended = true;
    }
    // A speaker that never reports playing: the song's length decides.
    if (!ended && !_userPaused && len > Duration.zero && _remoteStarted != null && pos > len + const Duration(seconds: 4)) ended = true;
    if (ended) {
      if (_remoteEnding) return;
      _remoteEnding = true;
      unawaited(_ended().whenComplete(() => _remoteEnding = false));
      return;
    }
    if (playing && !s.playing && !_userPaused) {
      _remoteStarted ??= now;
    }
    final shown = len > Duration.zero && pos > len ? len : pos;
    // Paused here: the speaker may still say "playing" for a moment.
    player.value = s.copyWith(position: shown, playing: !_userPaused && (s.playing || playing));
    _maybePlayed(shown);
  }

  // ---- saved queue -------------------------------------------------------------

  void _saveSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), _save);
  }

  /// Saves the queue now (tests).
  @visibleForTesting
  void saveNow() {
    _saveTimer?.cancel();
    _save();
  }

  void _save() {
    if (_disposed) return;
    final s = player.value;
    if (s.queue.isEmpty) {
      _local.remove(queueKey);
      return;
    }
    final start = max(0, s.index - 100);
    final songs = s.queue.sublist(start, min(s.queue.length, start + 500));
    _local.set(
      queueKey,
      jsonEncode({
        'songs': [for (final x in songs) x.toJson()],
        'index': s.index - start,
        'position': s.position.inSeconds,
        'shuffle': s.shuffle,
        'repeat': s.repeat.name,
        'volume': s.volume,
      }),
    );
  }

  void _restoreQueue() {
    final raw = _local.all()[queueKey];
    if (raw == null || raw.isEmpty) return;
    try {
      final j = jsonDecode(raw) as Map;
      final songs = [for (final x in (j['songs'] as List? ?? const [])) ?MusicSong.fromJson(x)];
      if (songs.isEmpty) return;
      final index = (j['index'] is int ? j['index']! as int : 0).clamp(0, songs.length - 1);
      player.value = MusicPlayerState(
        queue: songs,
        index: index,
        position: Duration(seconds: j['position'] is int ? j['position']! as int : 0),
        shuffle: j['shuffle'] == true,
        repeat: MusicRepeat.values.where((r) => r.name == j['repeat']).firstOrNull ?? MusicRepeat.off,
        volume: j['volume'] is num ? (j['volume']! as num).toDouble().clamp(0.0, 1.0) : 1.0,
      );
    } catch (e) {
      log.d('music', 'Saved queue unreadable: $e');
    }
  }

  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    if (player.value.queue.isNotEmpty) _save();
    _stopRemoteWatch();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_audio?.dispose());
    _client?.close();
    player.dispose();
    hasSong.dispose();
    status.dispose();
  }
}

/// A [ValueNotifier] that ignores new values after [dispose].
class _Quiet<T> extends ValueNotifier<T> {
  _Quiet(super.value);
  bool _gone = false;

  @override
  set value(T v) {
    if (!_gone) super.value = v;
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
  }
}

@immutable
class MusicStatus {
  const MusicStatus({this.configured = false, this.signedIn = false});

  /// An address and user name are saved (perhaps from another device).
  final bool configured;

  /// The password is here too: the library can be read.
  final bool signedIn;

  MusicStatus copyWith({bool? configured, bool? signedIn}) => MusicStatus(configured: configured ?? this.configured, signedIn: signedIn ?? this.signedIn);
}
