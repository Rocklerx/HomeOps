import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/app_log.dart';
import '../../data/companion_repository.dart';
import '../../data/repositories.dart';
import '../../data/secret_store.dart';
import '../../webapp/web_site.dart';
import 'audio_out.dart';
import 'music_downloads.dart';
import 'native_audio_out.dart';
import 'subsonic.dart';

/// 1.6.0 music (owner: "a Apple music style music player with full conrols
/// and ability to switch the song speaker to echo device, apple tv, or any
/// other speakers").
///
/// 1.7.0 (owner, after 4 days: "its getting stopped after each song, also
/// not playing next song automnatically"; "integrate it with the OS level
/// player"; "regarding the play on other device option for speakers, for
/// now route it just like the native player do"): the player of this device
/// holds the whole queue and goes on by itself, also with the screen locked;
/// the lock screen, the notification and Control Center show the song with
/// their buttons; the speaker button opens the system's own picker
/// (AirPlay, Bluetooth, the Android output switcher). The Home Assistant
/// speakers of 1.6.0 are gone for now.

enum MusicRepeat { off, all, one }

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
    this.volume = 1.0,
    this.error,
  });

  final List<MusicSong> queue;
  final int index;
  final bool playing;

  /// Starting a song.
  final bool loading;
  final Duration position;

  /// As the player measured it (else the server's length of the song).
  final Duration? duration;
  final bool shuffle;
  final MusicRepeat repeat;
  final double volume;

  /// Why the last song did not play.
  final String? error;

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
    double? volume,
    String? error,
    bool clearError = false,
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
        volume: volume ?? this.volume,
        error: clearError ? null : (error ?? this.error),
      );
}

/// The music server connection, the library and the player.
class MusicService {
  MusicService({
    required SharedSettings shared,
    required SettingsRepository local,
    required SecretStore secrets,
    AudioOut Function()? audio,
    http.Client? httpClient,
    DateTime Function()? clock,
    this.onSecretChanged,
    this.releaseAfterPause = const Duration(minutes: 15),
    this.downloads,
  })  : _shared = shared,
        _local = local,
        _secrets = secrets,
        _audioFactory = audio ?? defaultAudioOut,
        _http = httpClient,
        _clock = clock ?? DateTime.now {
    player.addListener(() => hasSong.value = player.value.hasSong);
  }

  static const serverKey = 'music.server';
  static const userKey = 'music.user';

  /// This device's queue (local, not synced).
  static const queueKey = 'music.queue';

  /// The most songs in the queue (an album, a playlist, the favourites).
  static const maxQueue = 1000;

  final SharedSettings _shared;
  final SettingsRepository _local;
  final SecretStore _secrets;
  final AudioOut Function() _audioFactory;
  final http.Client? _http;
  final DateTime Function() _clock;

  /// The password changed (sync passes it to the other devices).
  final VoidCallback? onSecretChanged;

  /// 1.8.0: songs saved on this device; null in the browser.
  final MusicDownloads? downloads;

  /// How long a pause keeps the system player (its notification, the lock
  /// screen controls). Android keeps the phone's processor awake while the
  /// system player is held (audio_service holds a wake lock until it
  /// stops), so a long pause lets it go; Play then continues where it was.
  final Duration releaseAfterPause;

  /// (A song that was starting when HomeOps closed changes nothing any more.)
  final ValueNotifier<MusicPlayerState> player = _Quiet(const MusicPlayerState());

  /// 1.8.0 sleep timer (owner: "sleep timer for music"; "if the timer ends
  /// let it wait till the currently playing song complete and turn off").
  /// Null when it is off.
  final ValueNotifier<SleepTimer?> sleep = _Quiet(null);

  /// Whether a song is in the player (changes far less often than [player]:
  /// the shell shows the mini player by it).
  final ValueNotifier<bool> hasSong = _Quiet(false);

  /// Changes of the connection (configured, signed in, error).
  final ValueNotifier<MusicStatus> status = _Quiet(const MusicStatus());

  SubsonicClient? _client;
  AudioOut? _audio;
  final _subs = <StreamSubscription<Object?>>[];
  Timer? _saveTimer;
  bool _disposed = false;
  List<MusicSong>? _unshuffled;
  final _cache = <String, (DateTime, Object)>{};

  // Played-song reports (scrobble) for the song now.
  String? _nowPlayingSent;
  String? _playedSent;

  /// The player holds the queue (false after a restart of HomeOps, a stop
  /// or an error: the next Play loads it again).
  bool _loaded = false;

  /// The last song of the queue ended (Play starts it again).
  bool _atEnd = false;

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
        if (d <= Duration.zero) return;
        player.value = player.value.copyWith(duration: d);
      }))
      ..add(a.advanced.listen(_advanced))
      ..add(a.playing.listen(_playingOutside))
      ..add(a.completed.listen((_) => _finished()))
      ..add(a.errors.listen((m) {
        _loaded = false;
        player.value = player.value.copyWith(playing: false, loading: false, error: m);
      }))
      ..add(a.commands.listen(_command));
    return a;
  }

  /// Reads the saved server, password and queue.
  Future<void> start() async {
    await reload();
    unawaited(downloads?.load());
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
    final wire = _wire(base);
    if (_client != null && _client!.base == wire && _client!.user == user && _clientPassword == password) {
      status.value = status.value.copyWith(configured: true, signedIn: true);
      return;
    }
    _client?.close();
    _client = SubsonicClient(base: wire, user: user, password: password, client: _http);
    _clientPassword = password;
    _cache.clear();
    status.value = const MusicStatus(configured: true, signedIn: true);
  }

  String? _clientPassword;

  /// HomeOps Web (1.7.0): the music server answers plain http at home, so
  /// the browser reaches it through the website's core on C1.
  static Uri _wire(Uri base) => WebSite.current?.viaHttp(base) ?? base;

  /// Signs in to the music server at [addressText]; null when it worked,
  /// else what went wrong. Nothing is saved when it does not work.
  Future<String?> connect(String addressText, String userName, String password) async {
    final base = SubsonicClient.parseAddress(addressText);
    if (base == null) return 'That is not an address. Type it like 192.168.1.20:4533 or http://music.example:4533.';
    final u = userName.trim();
    if (u.isEmpty) return 'Type the user name.';
    if (password.isEmpty) return 'Type the password.';
    final c = SubsonicClient(base: _wire(base), user: u, password: password, client: _http);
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

  /// Forgets the server on all devices (and stops the music). The songs
  /// downloaded on this device are removed (other devices keep theirs).
  Future<void> forget() async {
    await stop();
    await downloads?.removeAll();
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

  /// A cover picture: the one saved with a download (also offline), else
  /// the server's.
  Uri? coverUrl(String? coverId, {int size = 300}) => coverId == null ? null : (downloads?.coverOf(coverId) ?? _client?.coverUrl(coverId, size: size));

  /// 1.8.0: saves [songs] on this device, one after the other. False when
  /// it cannot (the browser, or no music server).
  bool download(List<MusicSong> songs) {
    final d = downloads, c = _client;
    if (d == null || c == null) return false;
    d.download(songs, c);
    return true;
  }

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
    if (queue.length > maxQueue) {
      queue = queue.sublist(index, min(queue.length, index + maxQueue));
      index = 0;
    }
    player.value = player.value.copyWith(queue: queue, index: index, shuffle: shuffle, clearError: true);
    await _load();
  }

  /// Play / pause.
  Future<void> toggle() => player.value.playing ? pause() : resume();

  Future<void> pause() async {
    final s = player.value;
    if (!s.hasSong) return;
    if (_loaded) await _out.pause();
    player.value = player.value.copyWith(playing: false);
    _sleepEnd?.cancel();
    _armRelease();
    _saveSoon();
  }

  Future<void> resume() async {
    final s = player.value;
    if (!s.hasSong) return;
    _releaseTimer?.cancel();
    if (!_loaded || s.error != null) {
      // After a restart of HomeOps, a stop or a song that failed.
      await _load(at: s.position);
      return;
    }
    if (_atEnd) {
      // The queue had ended: the song again from its start.
      await _go(s.index);
      return;
    }
    await _out.resume();
    player.value = player.value.copyWith(playing: true, clearError: true);
    _armSongEnd();
  }

  Future<void> next() async {
    final s = player.value;
    if (s.queue.isEmpty) return;
    if (s.index + 1 < s.queue.length) {
      await _go(s.index + 1);
    } else if (s.repeat == MusicRepeat.all) {
      await _go(0);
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
    await _go(s.index - 1);
  }

  /// Plays the song at [index] of the queue.
  Future<void> jumpTo(int index) async {
    final s = player.value;
    if (index < 0 || index >= s.queue.length) return;
    await _go(index);
  }

  Future<void> seek(Duration to) async {
    final s = player.value;
    if (!s.hasSong) return;
    final t = to < Duration.zero ? Duration.zero : to;
    if (!_loaded) {
      await _load(at: t);
      return;
    }
    _atEnd = false;
    await _out.seek(t);
    player.value = player.value.copyWith(position: t);
    _armSongEnd();
  }

  void setShuffle(bool on) {
    final s = player.value;
    if (on == s.shuffle) return;
    final cur = s.current;
    if (on) {
      _unshuffled = s.queue;
      // Only the entry now (the same song may be in the queue twice).
      final rest = [...s.queue];
      if (cur != null) rest.removeAt(s.index);
      rest.shuffle();
      player.value = s.copyWith(shuffle: true, queue: [?cur, ...rest], index: cur == null ? -1 : 0);
    } else {
      final orig = _unshuffled ?? s.queue;
      final i = cur == null ? -1 : orig.indexWhere((x) => x.id == cur.id);
      player.value = s.copyWith(shuffle: false, queue: orig, index: i < 0 ? s.index.clamp(-1, orig.length - 1) : i);
      _unshuffled = null;
    }
    final now = player.value;
    final c = _client;
    if (_loaded && c != null && now.hasSong) {
      if (now.current!.id == cur?.id) {
        // The song goes on; only the order around it changes.
        unawaited(_out.reorder(_tracks(c, now.queue), now.index));
      } else {
        unawaited(_load(at: Duration.zero, play: now.playing));
      }
    }
    _saveSoon();
  }

  void cycleRepeat() {
    final s = player.value;
    player.value = s.copyWith(repeat: MusicRepeat.values[(s.repeat.index + 1) % MusicRepeat.values.length]);
    unawaited(_out.setLoop(_loopOf(player.value.repeat)));
    _saveSoon();
  }

  /// After the song now.
  void playNext(MusicSong song) {
    final s = player.value;
    if (!s.hasSong) {
      unawaited(playSongs([song]));
      return;
    }
    final at = s.index + 1;
    final q = [...s.queue]..insert(at, song);
    player.value = s.copyWith(queue: q);
    _unshuffled = _unshuffled == null ? null : [..._unshuffled!, song];
    _queueChanged((o, c) => o.insert(at, _track(c, song)));
  }

  /// At the end of the queue.
  void addToQueue(MusicSong song) {
    final s = player.value;
    if (!s.hasSong) {
      unawaited(playSongs([song]));
      return;
    }
    final at = s.queue.length;
    player.value = s.copyWith(queue: [...s.queue, song]);
    _unshuffled = _unshuffled == null ? null : [..._unshuffled!, song];
    _queueChanged((o, c) => o.insert(at, _track(c, song)));
  }

  /// Takes the song at [index] out of the queue (not the one playing).
  void removeAt(int index) {
    final s = player.value;
    if (index < 0 || index >= s.queue.length || index == s.index) return;
    final q = [...s.queue]..removeAt(index);
    player.value = s.copyWith(queue: q, index: index < s.index ? s.index - 1 : s.index);
    _queueChanged((o, _) => o.removeAt(index));
  }

  /// Moves a song in the queue ([to] counted after the removal).
  void move(int from, int to) {
    final s = player.value;
    if (from < 0 || from >= s.queue.length || to < 0 || to >= s.queue.length || from == to) return;
    final q = [...s.queue];
    q.insert(to, q.removeAt(from));
    player.value = s.copyWith(queue: q, index: DartQueueAudioOut.movedIndex(s.index, from, to));
    _queueChanged((o, _) => o.move(from, to));
  }

  /// The same change in the player's queue (when it holds the queue).
  void _queueChanged(Future<void> Function(AudioOut o, SubsonicClient c) change) {
    final c = _client;
    if (_loaded && c != null) unawaited(change(_out, c));
    _saveSoon();
  }

  /// Stops and keeps the queue (also ends the sleep timer: nothing plays).
  Future<void> stop() async {
    _releaseTimer?.cancel();
    cancelSleepTimer();
    if (_audio != null) await _out.stop();
    _loaded = false;
    _atEnd = false;
    player.value = player.value.copyWith(playing: false, loading: false);
    _saveSoon();
  }

  Future<void> setVolume(double v) async {
    final level = v.clamp(0.0, 1.0);
    player.value = player.value.copyWith(volume: level);
    await _out.setVolume(level);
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

  // ---- speakers (1.7.0) ---------------------------------------------------------

  /// The system's own choice of speakers: AirPlay and Bluetooth on the
  /// iPhone, the output switcher on Android, the sound settings on Windows.
  /// False where there is none (the browser).
  Future<bool> showSpeakers() => _out.showRoutePicker();

  /// Where the sound plays now (an AirPlay or Bluetooth name), null for this
  /// device itself.
  Future<String?> speakerName() => _out.currentRoute();

  // ---- playing ----------------------------------------------------------------

  static AudioLoop _loopOf(MusicRepeat r) => switch (r) {
        MusicRepeat.off => AudioLoop.off,
        MusicRepeat.all => AudioLoop.all,
        MusicRepeat.one => AudioLoop.one,
      };

  AudioTrack _track(SubsonicClient c, MusicSong s) {
    final file = downloads?.fileOf(s.id);
    return AudioTrack(
      id: s.id,
      // 1.8.0: a downloaded song plays from its file (also offline).
      url: file != null ? Uri.file(file) : c.streamUrl(s.id),
      title: s.title,
      artist: s.artist,
      album: s.album,
      art: s.coverArt == null ? null : (downloads?.coverOf(s.coverArt) ?? c.coverUrl(s.coverArt!, size: 600)),
      duration: s.duration,
    );
  }

  List<AudioTrack> _tracks(SubsonicClient c, List<MusicSong> songs) => [for (final s in songs) _track(c, s)];

  /// Gives the player the whole queue and plays the song now from [at].
  Future<void> _load({Duration at = Duration.zero, bool play = true}) async {
    final s = player.value;
    final song = s.current;
    final c = _client;
    if (song == null || _disposed) return;
    if (c == null) {
      player.value = s.copyWith(playing: false, error: 'The music server is not set up.');
      return;
    }
    _atEnd = false;
    _releaseTimer?.cancel();
    player.value = s.copyWith(loading: play, playing: play, position: at, clearDuration: true, clearError: true);
    await _out.setVolume(s.volume);
    await _out.setLoop(_loopOf(s.repeat));
    await _out.setQueue(_tracks(c, s.queue), index: s.index, startAt: at, play: play);
    if (_disposed) return;
    _loaded = true;
    if (player.value.error == null) player.value = player.value.copyWith(loading: false);
    if (play) {
      _began(song);
      _armSongEnd();
    } else {
      _armRelease();
    }
    _saveSoon();
  }

  /// Plays the song at [i] of the queue the player holds.
  Future<void> _go(int i) async {
    final s = player.value;
    if (!_loaded || s.error != null) {
      player.value = s.copyWith(index: i, position: Duration.zero, clearDuration: true);
      await _load();
      return;
    }
    _atEnd = false;
    _releaseTimer?.cancel();
    player.value = s.copyWith(index: i, playing: true, position: Duration.zero, clearDuration: true, clearError: true);
    await _out.jump(i);
    final song = player.value.current;
    if (song != null) _began(song);
    // With the sleep timer waiting, the song chosen now is the one that
    // plays to its end.
    _armSongEnd();
    _saveSoon();
  }

  /// A song started: "now playing" for the server.
  void _began(MusicSong song) {
    _nowPlayingSent = null;
    _playedSent = null;
    _report(song, submission: false);
  }

  /// The song now ended: counted as played, if it was not yet.
  void _ended() {
    final song = player.value.current;
    if (song != null && _playedSent != song.id) {
      _playedSent = song.id;
      _report(song, submission: true);
    }
  }

  /// The player went on to the song at [i] by itself (the one before
  /// ended; with repeat one the same song again).
  void _advanced(int i) {
    if (_disposed) return;
    final s = player.value;
    if (i < 0 || i >= s.queue.length) return;
    _ended();
    _atEnd = false;
    player.value = s.copyWith(index: i, position: Duration.zero, clearDuration: true, loading: false, clearError: true);
    _began(s.queue[i]);
    _saveSoon();
    // The sleep timer was waiting for the song that just ended (the player
    // went on before HomeOps stopped it): stop at the start of this one.
    if (sleep.value?.afterSong ?? false) unawaited(_sleepStop(nextAlreadyStarted: true));
  }

  /// The last song of the queue ended.
  void _finished() {
    if (_disposed) return;
    _ended();
    _atEnd = true;
    // The music stopped by itself: nothing left for the sleep timer.
    cancelSleepTimer();
    player.value = player.value.copyWith(playing: false, loading: false, position: Duration.zero);
    _armRelease();
    _saveSoon();
  }

  /// Paused or played outside HomeOps (a call, a headset, the lock screen
  /// of another app).
  void _playingOutside(bool p) {
    final s = player.value;
    if (_disposed || !_loaded || !s.hasSong || p == s.playing) return;
    if (p && _atEnd) return;
    player.value = s.copyWith(playing: p);
    if (p) {
      _releaseTimer?.cancel();
      _armSongEnd();
    } else {
      _sleepEnd?.cancel();
      _armRelease();
    }
    _saveSoon();
  }

  // ---- after a long pause (1.8.0) ---------------------------------------------

  Timer? _releaseTimer;

  /// Lets the system player go after [releaseAfterPause] without playing.
  void _armRelease() {
    _releaseTimer?.cancel();
    if (!_loaded || _disposed) return;
    _releaseTimer = Timer(releaseAfterPause, () {
      _releaseTimer = null;
      if (_disposed || player.value.playing || !_loaded) return;
      log.i('music', 'Paused for ${releaseAfterPause.inMinutes} min: the system player is let go');
      unawaited(stop());
    });
  }

  // ---- sleep timer (1.8.0) -----------------------------------------------------

  Timer? _sleepClock;
  Timer? _sleepEnd;

  /// The music stops when [after] has passed and the song playing then has
  /// ended (owner: "if the timer ends let it wait till the currently
  /// playing song complete and turn off").
  void setSleepTimer(Duration after) {
    _cancelSleepTimers();
    sleep.value = SleepTimer(endsAt: _clock().add(after));
    _sleepClock = Timer(after, _sleepTimeUp);
    log.i('music', 'Sleep timer: ${after.inMinutes} min');
  }

  /// The music stops when the song playing now has ended.
  void sleepAfterThisSong() {
    _cancelSleepTimers();
    sleep.value = const SleepTimer(afterSong: true);
    _armSongEnd();
    log.i('music', 'Sleep timer: after this song');
  }

  void cancelSleepTimer() {
    if (sleep.value == null) return;
    _cancelSleepTimers();
    sleep.value = null;
  }

  void _cancelSleepTimers() {
    _sleepClock?.cancel();
    _sleepEnd?.cancel();
    _sleepClock = null;
    _sleepEnd = null;
  }

  /// The time is up: the song that plays now still plays to its end.
  void _sleepTimeUp() {
    _sleepClock = null;
    final t = sleep.value;
    if (_disposed || t == null) return;
    final s = player.value;
    if (!s.playing || !s.hasSong) {
      // Nothing plays: nothing to stop.
      cancelSleepTimer();
      return;
    }
    sleep.value = SleepTimer(endsAt: t.endsAt, afterSong: true);
    _armSongEnd();
    log.i('music', 'Sleep timer: the time is up, the music stops after this song');
  }

  /// Stopped this much before the end of the song: the last moment of a
  /// song is quiet, and stopping exactly at its end would let the player
  /// begin the next one.
  static const songEndMargin = Duration(milliseconds: 250);

  /// While the sleep timer waits for the song: a timer to just before its
  /// end (again after every seek, pause, play and new song).
  void _armSongEnd() {
    _sleepEnd?.cancel();
    _sleepEnd = null;
    final s = player.value;
    if (_disposed || !(sleep.value?.afterSong ?? false) || !s.playing || !s.hasSong) return;
    final len = s.length;
    // An unknown length: the start of the next song stops it (_advanced).
    if (len <= Duration.zero) return;
    final left = len - s.position - songEndMargin;
    _sleepEnd = Timer(left < Duration.zero ? Duration.zero : left, () => unawaited(_sleepStop()));
  }

  /// The song ended (or is about to): the music stops and lets the system
  /// player go; Play later starts the next song.
  Future<void> _sleepStop({bool nextAlreadyStarted = false}) async {
    if (_disposed || !(sleep.value?.afterSong ?? false)) return;
    _cancelSleepTimers();
    sleep.value = null;
    final s = player.value;
    if (!s.hasSong) return;
    var index = s.index;
    if (!nextAlreadyStarted) {
      _ended();
      if (s.repeat != MusicRepeat.one) {
        if (s.index + 1 < s.queue.length) {
          index = s.index + 1;
        } else if (s.repeat == MusicRepeat.all) {
          index = 0;
        }
      }
    }
    await stop();
    player.value = player.value.copyWith(index: index, position: Duration.zero, clearDuration: index != s.index);
    _saveSoon();
    log.i('music', 'Sleep timer: the music stopped after the song');
  }

  /// A button of the lock screen, the notification, Control Center, a
  /// headset or a car: the same as HomeOps' own buttons.
  void _command(MediaCommand c) {
    if (_disposed) return;
    switch (c.kind) {
      case MediaCommandKind.play:
        unawaited(resume());
      case MediaCommandKind.pause:
        unawaited(pause());
      case MediaCommandKind.toggle:
        unawaited(toggle());
      case MediaCommandKind.next:
        unawaited(next());
      case MediaCommandKind.previous:
        unawaited(previous());
      case MediaCommandKind.stop:
        unawaited(stop());
      case MediaCommandKind.seek:
        if (c.position != null) unawaited(seek(c.position!));
      case MediaCommandKind.jump:
        if (c.index != null) unawaited(jumpTo(c.index!));
    }
  }

  void _localPosition(Duration p) {
    final s = player.value;
    if (!s.hasSong) return;
    // About four updates a second are enough for the slider.
    if ((p - s.position).abs() < const Duration(milliseconds: 240) && s.playing && !s.loading) return;
    player.value = s.copyWith(position: p, loading: false);
    _maybePlayed(p);
    // The sleep timer's stop follows the real position of the song.
    if (sleep.value?.afterSong ?? false) _armSongEnd();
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
    _releaseTimer?.cancel();
    _cancelSleepTimers();
    if (player.value.queue.isNotEmpty) _save();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_audio?.dispose());
    _client?.close();
    downloads?.dispose();
    player.dispose();
    hasSong.dispose();
    status.dispose();
    sleep.dispose();
  }
}

/// The music sleep timer (1.8.0).
@immutable
class SleepTimer {
  const SleepTimer({this.endsAt, this.afterSong = false});

  /// When the chosen time is up (null for "after this song").
  final DateTime? endsAt;

  /// The time is up, or "after this song" was chosen: the music stops when
  /// the song that plays now has ended.
  final bool afterSong;

  /// What is left of the chosen time (zero once it is up).
  Duration left(DateTime now) {
    final e = endsAt;
    if (afterSong || e == null || !e.isAfter(now)) return Duration.zero;
    return e.difference(now);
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
