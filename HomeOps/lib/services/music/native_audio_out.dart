import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/app_log.dart';
import 'audio_out.dart';

/// [AudioOut] with the system's own player (1.7.0): ExoPlayer on Android,
/// AVQueuePlayer on the iPhone, the browser's audio on the web. It holds the
/// whole queue, so the next song starts by itself, also with the screen
/// locked; audio_service shows the song on the lock screen, in the
/// notification and in Control Center (play / pause, next, previous, the
/// time line) and passes their buttons on as [commands].
class NativeAudioOut implements AudioOut {
  NativeAudioOut() {
    _subs
      ..add(_player.playingStream.listen((p) {
        _send(_playingCtl, p);
        _broadcast();
      }))
      ..add(_player.currentIndexStream.listen(_indexChanged))
      ..add(_player.sequenceStateStream.listen((_) => _publishItem()))
      ..add(_player.positionDiscontinuityStream.listen(_discontinuity))
      ..add(_player.durationStream.listen((d) {
        if (d == null || d <= Duration.zero) return;
        _send(_durationCtl, d);
        _publishItem(duration: d);
      }))
      ..add(_player.processingStateStream.listen((s) {
        if (s == ProcessingState.completed) {
          _send(_completedCtl, null);
          // just_audio stays "playing" at the end of the queue: paused, so
          // the buttons show Play and Play starts the song again.
          unawaited(_player.pause());
        }
        _broadcast();
      }))
      ..add(_player.playbackEventStream.listen((_) => _broadcast(), onError: (Object e, StackTrace _) => log.d('music', 'Player event: $e')))
      ..add(_player.errorStream.listen((e) {
        log.w('music', 'Player error: ${e.code} ${e.message}');
        _send(_errorsCtl, _plain(e));
      }));
  }

  final _player = AudioPlayer();
  final _subs = <StreamSubscription<Object?>>[];
  List<AudioTrack> _tracks = const [];

  final _advancedCtl = StreamController<int>.broadcast();
  final _playingCtl = StreamController<bool>.broadcast();
  final _durationCtl = StreamController<Duration>.broadcast();
  final _completedCtl = StreamController<void>.broadcast();
  final _errorsCtl = StreamController<String>.broadcast();
  final _commandsCtl = StreamController<MediaCommand>.broadcast();

  static const _route = MethodChannel('homeops/route');

  // audio_service runs once per app process.
  static Future<_Handler?>? _service;
  static NativeAudioOut? _current;
  _Handler? _handlerNow;

  static Future<_Handler?> _startService() async {
    try {
      if (!kIsWeb) {
        final session = await AudioSession.instance;
        await session.configure(const AudioSessionConfiguration.music());
      }
      return await AudioService.init<_Handler>(
        builder: _Handler.new,
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.homeops.homeops.music',
          androidNotificationChannelName: 'Music',
          androidNotificationChannelDescription: 'The song that plays, with its buttons.',
          androidNotificationIcon: 'drawable/ic_stat_music',
          // Stays a foreground service while paused, so Play on the lock
          // screen and in the notification always works (Android 12+ may
          // refuse to start it again from the background). Stop closes it.
          androidStopForegroundOnPause: false,
        ),
      );
    } catch (e) {
      log.w('music', 'System media controls not available', e);
      return null;
    }
  }

  Future<_Handler?> _ensureService() async {
    _current = this;
    return _service ??= _startService();
  }

  void _command(MediaCommand c) => _send(_commandsCtl, c);

  static void _send<T>(StreamController<T> c, T v) {
    if (!c.isClosed) c.add(v);
  }

  static String _plain(Object e) {
    final s = e is PlayerException ? (e.message ?? '${e.code}') : '$e';
    if (s.contains('Cleartext') || s.contains('cleartext')) return 'This device does not allow the plain http link of the music server.';
    return 'The song could not be played ($s).';
  }

  // ---- where the player is ------------------------------------------------

  /// The index the player is at by HomeOps' own calls. When the player's
  /// index changes otherwise, a song ended and the next one started. During
  /// a change of the queue (and a moment after it) the player's index
  /// catches up with the new queue and says nothing about songs.
  int _cur = -1;
  int _editing = 0;
  DateTime _quietUntil = DateTime(0);
  Timer? _settle;
  Future<void> _chain = Future<void>.value();
  static const _quiet = Duration(milliseconds: 700);

  bool get _calm => _editing == 0 && !DateTime.now().isBefore(_quietUntil);

  void _indexChanged(int? i) {
    if (i == null || i == _cur || !_calm) return;
    _cur = i;
    _send(_advancedCtl, i);
  }

  /// The same song again (loop one, or a queue of one song with loop all).
  void _discontinuity(PositionDiscontinuity d) {
    if (d.reason != PositionDiscontinuityReason.autoAdvance) return;
    final i = d.event.currentIndex;
    if (i == null || i != d.previousEvent.currentIndex || i != _cur || !_calm) return;
    _send(_advancedCtl, i);
  }

  /// After a change: the player may have gone on meanwhile.
  void _reconcile() {
    final i = _player.currentIndex;
    if (_editing > 0 || i == null || i == _cur) return;
    _cur = i;
    _send(_advancedCtl, i);
  }

  /// Runs queue changes one after the other.
  Future<void> _edit(Future<void> Function() f) {
    final run = _chain.then((_) async {
      _editing++;
      try {
        await f();
      } on PlayerInterruptedException {
        // Another queue was set meanwhile.
      } catch (e) {
        log.w('music', 'Queue change failed', e);
        _send(_errorsCtl, _plain(e));
      } finally {
        _editing--;
        _quietUntil = DateTime.now().add(_quiet);
        _settle?.cancel();
        _settle = Timer(_quiet + const Duration(milliseconds: 50), _reconcile);
      }
    });
    _chain = run;
    return run;
  }

  /// Play wanted (a pause while a queue loads keeps it paused).
  bool _wantPlay = false;

  // ---- the system's media controls ------------------------------------------

  MediaItem _item(AudioTrack t, {Duration? duration}) =>
      MediaItem(id: t.id, title: t.title, artist: t.artist.isEmpty ? null : t.artist, album: t.album.isEmpty ? null : t.album, artUri: t.art, duration: duration ?? t.duration);

  void _publishItem({Duration? duration}) {
    final h = _handlerNow;
    if (h == null) return;
    final SequenceState s;
    try {
      s = _player.sequenceState;
    } catch (_) {
      return;
    }
    final i = s.currentIndex;
    if (i == null || i < 0 || i >= s.sequence.length) return;
    final t = s.sequence[i].tag;
    if (t is! AudioTrack) return;
    final item = _item(t, duration: duration ?? _player.duration);
    final old = h.mediaItem.value;
    if (old != null && old.id == item.id && old.duration == item.duration) return;
    h.mediaItem.add(item);
  }

  void _publishQueue() {
    final h = _handlerNow;
    if (h == null) return;
    h.queue.add([for (final t in _tracks) _item(t)]);
  }

  void _broadcast() {
    final h = _handlerNow;
    if (h == null) return;
    final playing = _player.playing;
    h.playbackState.add(PlaybackState(
      controls: [MediaControl.skipToPrevious, playing ? MediaControl.pause : MediaControl.play, MediaControl.skipToNext, MediaControl.stop],
      systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward, MediaAction.skipToQueueItem},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: switch (_player.processingState) {
        ProcessingState.idle => AudioProcessingState.idle,
        ProcessingState.loading => AudioProcessingState.loading,
        ProcessingState.buffering => AudioProcessingState.buffering,
        ProcessingState.ready => AudioProcessingState.ready,
        ProcessingState.completed => AudioProcessingState.completed,
      },
      playing: playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
      queueIndex: _player.currentIndex,
    ));
  }

  AudioSource _source(AudioTrack t) => AudioSource.uri(t.url, tag: t);

  // ---- AudioOut ---------------------------------------------------------------

  @override
  Future<void> setQueue(List<AudioTrack> tracks, {required int index, Duration startAt = Duration.zero, bool play = true}) {
    _wantPlay = play;
    return _edit(() async {
      _handlerNow = await _ensureService();
      _tracks = [...tracks];
      _publishQueue();
      if (tracks.isEmpty) {
        _cur = -1;
        await _player.stop();
        return;
      }
      final i = index.clamp(0, tracks.length - 1);
      _cur = i;
      await _player.setAudioSources([for (final t in tracks) _source(t)], initialIndex: i, initialPosition: startAt);
      _publishItem();
      if (_wantPlay) unawaited(_player.play());
    });
  }

  @override
  Future<void> jump(int index) {
    _wantPlay = true;
    return _edit(() async {
      if (index < 0 || index >= _tracks.length) return;
      _cur = index;
      await _player.seek(Duration.zero, index: index);
      if (_wantPlay && !_player.playing) unawaited(_player.play());
    });
  }

  @override
  Future<void> insert(int index, AudioTrack track) => _edit(() async {
        final i = index.clamp(0, _tracks.length);
        _tracks = [..._tracks]..insert(i, track);
        if (i <= _cur) _cur++;
        _publishQueue();
        await _player.insertAudioSource(i, _source(track));
      });

  @override
  Future<void> removeAt(int index) => _edit(() async {
        if (index < 0 || index >= _tracks.length || index == _cur) return;
        _tracks = [..._tracks]..removeAt(index);
        if (index < _cur) _cur--;
        _publishQueue();
        await _player.removeAudioSourceAt(index);
      });

  @override
  Future<void> move(int from, int to) => _edit(() async {
        if (from < 0 || from >= _tracks.length || to < 0 || to >= _tracks.length || from == to) return;
        final q = [..._tracks];
        q.insert(to, q.removeAt(from));
        _tracks = q;
        _cur = DartQueueAudioOut.movedIndex(_cur, from, to);
        _publishQueue();
        await _player.moveAudioSource(from, to);
      });

  /// Takes out every song but the one playing and puts the others around it
  /// in the new order: the song goes on without a break.
  @override
  Future<void> reorder(List<AudioTrack> tracks, int index) => _edit(() async {
        final len = _player.audioSources.length;
        final cur = _cur;
        _tracks = [...tracks];
        _publishQueue();
        if (tracks.isEmpty || index < 0 || index >= tracks.length || cur < 0 || cur >= len) {
          _cur = tracks.isEmpty ? -1 : index.clamp(0, tracks.length - 1);
          return;
        }
        if (cur + 1 < len) await _player.removeAudioSourceRange(cur + 1, len);
        if (cur > 0) await _player.removeAudioSourceRange(0, cur);
        if (index > 0) await _player.insertAudioSources(0, [for (final t in tracks.sublist(0, index)) _source(t)]);
        if (index + 1 < tracks.length) await _player.addAudioSources([for (final t in tracks.sublist(index + 1)) _source(t)]);
        _cur = index;
      });

  @override
  Future<void> pause() {
    _wantPlay = false;
    return _player.pause();
  }

  @override
  Future<void> resume() async {
    _wantPlay = true;
    // play() ends only when the music pauses again.
    unawaited(_player.play());
  }

  @override
  Future<void> stop() {
    _wantPlay = false;
    return _edit(() async {
      await _player.stop();
      await _handlerNow?.quit();
    });
  }

  @override
  Future<void> seek(Duration to) => _player.seek(to);

  @override
  Future<void> setVolume(double v) => _player.setVolume(v.clamp(0.0, 1.0));

  @override
  Future<void> setLoop(AudioLoop loop) => _player.setLoopMode(switch (loop) {
        AudioLoop.off => LoopMode.off,
        AudioLoop.all => LoopMode.all,
        AudioLoop.one => LoopMode.one,
      });

  @override
  Stream<Duration> get position => _player.positionStream;
  @override
  Stream<Duration> get duration => _durationCtl.stream;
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
  Future<bool> showRoutePicker() async {
    if (kIsWeb) return false;
    try {
      return await _route.invokeMethod<bool>('show') ?? false;
    } catch (e) {
      log.d('music', 'Speaker picker: $e');
      return false;
    }
  }

  @override
  Future<String?> currentRoute() async {
    if (kIsWeb) return null;
    try {
      return await _route.invokeMethod<String>('current');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> dispose() async {
    if (identical(_current, this)) _current = null;
    _settle?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _player.dispose();
    await _advancedCtl.close();
    await _playingCtl.close();
    await _durationCtl.close();
    await _completedCtl.close();
    await _errorsCtl.close();
    await _commandsCtl.close();
  }
}

/// The buttons of the lock screen, the notification and Control Center:
/// passed on to HomeOps' player (the same as its own buttons).
class _Handler extends BaseAudioHandler with SeekHandler {
  void _to(MediaCommand c) => NativeAudioOut._current?._command(c);

  /// Takes the song off the lock screen and out of the notification.
  Future<void> quit() => super.stop();

  @override
  Future<void> play() async => _to(const MediaCommand(MediaCommandKind.play));
  @override
  Future<void> pause() async => _to(const MediaCommand(MediaCommandKind.pause));
  @override
  Future<void> click([MediaButton button = MediaButton.media]) async => _to(MediaCommand(switch (button) {
        MediaButton.next => MediaCommandKind.next,
        MediaButton.previous => MediaCommandKind.previous,
        MediaButton.media => MediaCommandKind.toggle,
      }));
  @override
  Future<void> stop() async => _to(const MediaCommand(MediaCommandKind.stop));
  @override
  Future<void> skipToNext() async => _to(const MediaCommand(MediaCommandKind.next));
  @override
  Future<void> skipToPrevious() async => _to(const MediaCommand(MediaCommandKind.previous));
  @override
  Future<void> skipToQueueItem(int index) async => _to(MediaCommand(MediaCommandKind.jump, index: index));
  @override
  Future<void> seek(Duration position) async => _to(MediaCommand(MediaCommandKind.seek, position: position));
}

/// The player of this device: the system's own on Android, the iPhone and
/// the web (lock screen and notification); audioplayers on Windows.
AudioOut defaultAudioOut() {
  if (kIsWeb) return NativeAudioOut();
  return switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => NativeAudioOut(),
    _ => PluginAudioOut(),
  };
}
