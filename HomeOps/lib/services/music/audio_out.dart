import 'dart:async';

import 'package:audioplayers/audioplayers.dart' as ap;

import '../../core/app_log.dart';

/// Plays one song at a time on this device (1.6.0 music). A stand-in in
/// tests ([SilentAudioOut]).
abstract class AudioOut {
  /// Starts [url] from the beginning (after [startAt], when given).
  Future<void> play(Uri url, {Duration startAt = Duration.zero});
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration to);

  /// 0 to 1.
  Future<void> setVolume(double v);

  Stream<Duration> get position;
  Stream<Duration> get duration;

  /// The song played to its end.
  Stream<void> get completed;

  /// A song could not be played (message for the owner).
  Stream<String> get errors;

  Future<void> dispose();
}

/// [AudioOut] with the audioplayers plugin: Android (MediaPlayer), iPhone
/// (AVPlayer, keeps playing in the background), Windows (Media
/// Foundation).
class PluginAudioOut implements AudioOut {
  PluginAudioOut() {
    _sub = _player.eventStream.listen((_) {}, onError: (Object e) {
      log.w('music', 'Player error: $e');
      if (!_errors.isClosed) _errors.add(_plain(e));
    });
    unawaited(_setUp());
  }

  final _player = ap.AudioPlayer(playerId: 'homeops-music');
  final _errors = StreamController<String>.broadcast();
  StreamSubscription<Object?>? _sub;

  Future<void> _setUp() async {
    try {
      await _player.setReleaseMode(ap.ReleaseMode.stop);
      await _player.setAudioContext(ap.AudioContext(
        iOS: ap.AudioContextIOS(category: ap.AVAudioSessionCategory.playback),
        android: const ap.AudioContextAndroid(
          contentType: ap.AndroidContentType.music,
          usageType: ap.AndroidUsageType.media,
          audioFocus: ap.AndroidAudioFocus.gain,
          stayAwake: true,
        ),
      ));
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
  Future<void> play(Uri url, {Duration startAt = Duration.zero}) async {
    try {
      await _player.play(ap.UrlSource(url.toString()), position: startAt == Duration.zero ? null : startAt);
    } catch (e) {
      log.w('music', 'Play failed', e);
      if (!_errors.isClosed) _errors.add(_plain(e));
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

  @override
  Stream<void> get completed => _player.onPlayerComplete;

  @override
  Stream<String> get errors => _errors.stream;

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    await _errors.close();
    await _player.dispose();
  }
}

/// [AudioOut] that plays nothing (tests, and where no player is wanted):
/// it records what it was asked and lets a test end a song.
class SilentAudioOut implements AudioOut {
  final List<String> calls = [];
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _completed = StreamController<void>.broadcast();
  final _errors = StreamController<String>.broadcast();
  Uri? playing;

  @override
  Future<void> play(Uri url, {Duration startAt = Duration.zero}) async {
    playing = url;
    calls.add('play ${url.queryParameters['id']}${startAt == Duration.zero ? '' : ' at ${startAt.inSeconds}'}');
  }

  @override
  Future<void> pause() async => calls.add('pause');
  @override
  Future<void> resume() async => calls.add('resume');
  @override
  Future<void> stop() async {
    playing = null;
    calls.add('stop');
  }

  @override
  Future<void> seek(Duration to) async => calls.add('seek ${to.inSeconds}');
  @override
  Future<void> setVolume(double v) async => calls.add('volume ${(v * 100).round()}');

  /// A test: the song got to [at] ([of] long).
  void report(Duration at, {Duration? of}) {
    if (of != null) _duration.add(of);
    _position.add(at);
  }

  /// A test: the song ended.
  void finish() => _completed.add(null);

  /// A test: the song failed.
  void fail(String message) => _errors.add(message);

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration> get duration => _duration.stream;
  @override
  Stream<void> get completed => _completed.stream;
  @override
  Stream<String> get errors => _errors.stream;

  @override
  Future<void> dispose() async {
    await _position.close();
    await _duration.close();
    await _completed.close();
    await _errors.close();
  }
}
