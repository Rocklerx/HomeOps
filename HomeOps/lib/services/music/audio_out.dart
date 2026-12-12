import 'dart:async';

import 'package:audioplayers/audioplayers.dart' as ap;
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_log.dart';

/// One song for the player.
class AudioTrack {
  const AudioTrack({required this.id, required this.url, required this.title, this.artist = '', this.album = '', this.art, this.duration});
  final String id;
  final Uri url;
  final String title;
  final String artist;
  final String album;

  /// The cover (shown on the lock screen and in the notification).
  final Uri? art;
  final Duration? duration;
}

/// A button outside HomeOps: the lock screen, the notification, Control
/// Center, a headset or a car.
enum MediaCommandKind { play, pause, toggle, next, previous, stop, seek, jump }

class MediaCommand {
  const MediaCommand(this.kind, {this.position, this.index});
  final MediaCommandKind kind;

  /// For [MediaCommandKind.seek].
  final Duration? position;

  /// For [MediaCommandKind.jump] (a song picked in the system's queue view).
  final int? index;
}

enum AudioLoop { off, all, one }

/// Plays the queue on this device (1.7.0). The player holds the whole queue
/// and goes on to the next song by itself: on Android and the iPhone the
/// system's own player does it, also with the screen locked (1.6.0 played
/// one song at a time and the next one often did not start: "its getting
/// stopped after each song ... i have to pause and play each time"). There
/// it also shows the song on the lock screen, in the notification and in
/// Control Center, and passes their buttons on as [commands].
abstract class AudioOut {
  /// Replaces the queue and plays [index] from [startAt] (or only loads it).
  Future<void> setQueue(List<AudioTrack> tracks, {required int index, Duration startAt = Duration.zero, bool play = true});

  /// Plays the song at [index] of the queue from its start.
  Future<void> jump(int index);

  /// Queue changes while it plays (the song now goes on).
  Future<void> insert(int index, AudioTrack track);
  Future<void> removeAt(int index);
  Future<void> move(int from, int to);

  /// The same queue in another order (shuffle on or off): the song now goes
  /// on without a break and is at [index] afterwards.
  Future<void> reorder(List<AudioTrack> tracks, int index);

  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration to);

  /// 0 to 1.
  Future<void> setVolume(double v);
  Future<void> setLoop(AudioLoop loop);

  Stream<Duration> get position;
  Stream<Duration> get duration;

  /// The song at this index of the queue started by itself because the one
  /// before ended ([AudioLoop.one]: the same index again).
  Stream<int> get advanced;

  /// Playing or paused, also from outside HomeOps (a call, a headset).
  Stream<bool> get playing;

  /// The last song of the queue ended (loop off).
  Stream<void> get completed;

  /// A song could not be played (message for the owner).
  Stream<String> get errors;

  /// Buttons outside HomeOps (none where the system shows none).
  Stream<MediaCommand> get commands;

  /// Shows the system's own choice of speakers: AirPlay and Bluetooth on the
  /// iPhone, the output switcher on Android, the sound settings on Windows
  /// (1.7.0, owner: "route it just like the native player do"). False where
  /// there is none.
  Future<bool> showRoutePicker();

  /// The name of where the sound goes now (AirPlay, Bluetooth, ...), or null
  /// for this device itself.
  Future<String?> currentRoute();

  Future<void> dispose();
}

/// A queue kept in Dart over a player of one song at a time (Windows, and
/// the stand-in for tests): when a song ends the next one starts here.
abstract class DartQueueAudioOut implements AudioOut {
  List<AudioTrack> _tracks = const [];
  int _index = -1;
  AudioLoop _loop = AudioLoop.off;

  final _advancedCtl = StreamController<int>.broadcast();
  final _playingCtl = StreamController<bool>.broadcast();
  final _completedCtl = StreamController<void>.broadcast();
  final _errorsCtl = StreamController<String>.broadcast();
  final _commandsCtl = StreamController<MediaCommand>.broadcast();

  /// Plays [t] from [at].
  Future<void> playTrack(AudioTrack t, Duration at);

  /// The song now ended.
  void songEnded() {
    if (_tracks.isEmpty || _index < 0) return;
    if (_loop == AudioLoop.one) {
      _send(_advancedCtl, _index);
      unawaited(playTrack(_tracks[_index], Duration.zero));
      return;
    }
    var next = _index + 1;
    if (next >= _tracks.length) {
      if (_loop != AudioLoop.all) {
        _send(_playingCtl, false);
        _send(_completedCtl, null);
        return;
      }
      next = 0;
    }
    _index = next;
    _send(_advancedCtl, next);
    unawaited(playTrack(_tracks[next], Duration.zero));
  }

  void reportError(String message) => _send(_errorsCtl, message);

  static void _send<T>(StreamController<T> c, T v) {
    if (!c.isClosed) c.add(v);
  }

  @override
  Future<void> setQueue(List<AudioTrack> tracks, {required int index, Duration startAt = Duration.zero, bool play = true}) async {
    _tracks = [...tracks];
    _index = tracks.isEmpty ? -1 : index.clamp(0, tracks.length - 1);
    if (play && tracks.isNotEmpty) await playTrack(_tracks[_index], startAt);
  }

  @override
  Future<void> jump(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    _index = index;
    await playTrack(_tracks[index], Duration.zero);
  }

  @override
  Future<void> insert(int index, AudioTrack track) async {
    final i = index.clamp(0, _tracks.length);
    _tracks = [..._tracks]..insert(i, track);
    if (i <= _index) _index++;
  }

  @override
  Future<void> removeAt(int index) async {
    if (index < 0 || index >= _tracks.length || index == _index) return;
    _tracks = [..._tracks]..removeAt(index);
    if (index < _index) _index--;
  }

  @override
  Future<void> move(int from, int to) async {
    if (from < 0 || from >= _tracks.length || to < 0 || to >= _tracks.length || from == to) return;
    final q = [..._tracks];
    q.insert(to, q.removeAt(from));
    _tracks = q;
    _index = movedIndex(_index, from, to);
  }

  /// Where the song at [now] is after the song at [from] moved to [to].
  static int movedIndex(int now, int from, int to) {
    if (from == now) return to;
    var i = now;
    if (from < i) i--;
    if (to <= i) i++;
    return i;
  }

  @override
  Future<void> reorder(List<AudioTrack> tracks, int index) async {
    _tracks = [...tracks];
    _index = tracks.isEmpty ? -1 : index.clamp(0, tracks.length - 1);
  }

  @override
  Future<void> setLoop(AudioLoop loop) async => _loop = loop;

  @override
  Stream<int> get advanced => _advancedCtl.stream;
  @override
  Stream<bool> get playing => _playingCtl.stream;
  @override
  Stream<void> get completed => _completedCtl.stream;
  @override
  Stream<String> get errors => _errorsCtl.stream;
  @override
  Stream<MediaCommand> get commands => _commandsCtl.stream;

  @override
  Future<bool> showRoutePicker() async => false;

  @override
  Future<String?> currentRoute() async => null;

  Future<void> closeQueue() async {
    await _advancedCtl.close();
    await _playingCtl.close();
    await _completedCtl.close();
    await _errorsCtl.close();
    await _commandsCtl.close();
  }
}

/// [AudioOut] with the audioplayers plugin and a queue in Dart (Windows:
/// Media Foundation).
class PluginAudioOut extends DartQueueAudioOut {
  PluginAudioOut() {
    _subs
      ..add(_player.eventStream.listen((_) {}, onError: (Object e) {
        log.w('music', 'Player error: $e');
        reportError(_plain(e));
      }))
      ..add(_player.onPlayerComplete.listen((_) => songEnded()));
    unawaited(_setUp());
  }

  final _player = ap.AudioPlayer(playerId: 'homeops-music');
  final _subs = <StreamSubscription<Object?>>[];

  Future<void> _setUp() async {
    try {
      await _player.setReleaseMode(ap.ReleaseMode.stop);
    } catch (e) {
      log.w('music', 'Player set-up', e);
    }
  }

  static String _plain(Object e) {
    final s = '$e';
    if (s.contains('Cleartext') || s.contains('cleartext')) return 'This device does not allow the plain http link of the music server.';
    return 'The song could not be played ($s).';
  }

  @override
  Future<void> playTrack(AudioTrack t, Duration at) async {
    try {
      // 1.8.0: a downloaded song is a file on this device.
      final ap.Source source = t.url.isScheme('file') ? ap.DeviceFileSource(t.url.toFilePath()) : ap.UrlSource(t.url.toString());
      await _player.play(source, position: at == Duration.zero ? null : at);
    } catch (e) {
      log.w('music', 'Play failed', e);
      reportError(_plain(e));
    }
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration to) => _player.seek(to);

  @override
  Future<void> setVolume(double v) => _player.setVolume(v.clamp(0.0, 1.0));

  @override
  Stream<Duration> get position => _player.onPositionChanged;

  @override
  Stream<Duration> get duration => _player.onDurationChanged;

  /// Windows chooses the speaker for all apps: its sound settings.
  @override
  Future<bool> showRoutePicker() async {
    try {
      return await launchUrl(Uri.parse('ms-settings:sound'));
    } catch (e) {
      log.d('music', 'Sound settings: $e');
      return false;
    }
  }

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await closeQueue();
    await _player.dispose();
  }
}

/// [AudioOut] that plays nothing (tests, and where no player is wanted): it
/// records what it was asked, and a test can end a song, press a button of
/// the lock screen or pause it from outside.
class SilentAudioOut extends DartQueueAudioOut {
  final List<String> calls = [];
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  Uri? nowPlaying;

  /// What [showRoutePicker] answers, and where the sound goes ([currentRoute]).
  bool hasRoutePicker = true;
  String? route;

  /// The ids of the queue the player holds, and where it is.
  List<String> get queueIds => [for (final t in _tracks) t.id];
  int get queueIndex => _index;
  List<AudioTrack> get queue => List.unmodifiable(_tracks);

  @override
  Future<void> playTrack(AudioTrack t, Duration at) async {
    nowPlaying = t.url;
    calls.add('play ${t.id}${at == Duration.zero ? '' : ' at ${at.inSeconds}'}');
  }

  @override
  Future<void> setQueue(List<AudioTrack> tracks, {required int index, Duration startAt = Duration.zero, bool play = true}) {
    calls.add('queue ${[for (final t in tracks) t.id].join(',')}');
    return super.setQueue(tracks, index: index, startAt: startAt, play: play);
  }

  @override
  Future<void> reorder(List<AudioTrack> tracks, int index) {
    calls.add('order ${[for (final t in tracks) t.id].join(',')}');
    return super.reorder(tracks, index);
  }

  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> resume() async => calls.add('resume');
  @override
  Future<void> stop() async {
    nowPlaying = null;
    calls.add('stop');
  }

  @override
  Future<void> seek(Duration to) async => calls.add('seek ${to.inSeconds}');
  @override
  Future<void> setVolume(double v) async => calls.add('volume ${(v * 100).round()}');
  @override
  Future<void> setLoop(AudioLoop loop) {
    calls.add('loop ${loop.name}');
    return super.setLoop(loop);
  }

  @override
  Future<bool> showRoutePicker() async {
    calls.add('speakers');
    return hasRoutePicker;
  }

  @override
  Future<String?> currentRoute() async => route;

  /// A test: the song got to [at] ([of] long).
  void report(Duration at, {Duration? of}) {
    if (of != null) _duration.add(of);
    _position.add(at);
  }

  /// A test: the song ended (the next one starts here by itself).
  void finish() => songEnded();

  /// A test: the song failed.
  void fail(String message) => reportError(message);

  /// A test: a button of the lock screen or the notification.
  void press(MediaCommand c) => DartQueueAudioOut._send(_commandsCtl, c);

  /// A test: paused or played from outside HomeOps (a call, a headset).
  void outside(bool playing) => DartQueueAudioOut._send(_playingCtl, playing);

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration> get duration => _duration.stream;

  @override
  Future<void> dispose() async {
    await _position.close();
    await _duration.close();
    await closeQueue();
  }
}
