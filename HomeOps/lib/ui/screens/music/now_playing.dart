import 'dart:async';
import 'dart:io' show File;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/users.dart' show Perm;
import '../../../services/music/music_service.dart';
import '../../../services/music/subsonic.dart';
import '../../../state/providers.dart';
import '../../neon/glass.dart';
import '../../shell/app_shell.dart' show AppSection, ShellController;
import '../../widgets/common.dart';
import 'music_screen.dart' show fmtClock, AlbumScreen, ArtistScreen;

/// A cover picture with a music-note stand-in while it loads or when there
/// is none.
class CoverArt extends StatelessWidget {
  const CoverArt({super.key, required this.url, required this.size, this.radius = 6, this.round = false, this.shadow = false});
  final Uri? url;
  final double size;
  final double radius;
  final bool round;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final r = round ? BorderRadius.circular(size / 2) : BorderRadius.circular(radius);
    final u = url;
    final cache = (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(32, 1200);
    final stand = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(colors: [scheme.primary.withValues(alpha: 0.35), scheme.tertiary.withValues(alpha: 0.25)], begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: Center(child: Icon(Icons.music_note, size: size * 0.42, color: scheme.onSurface.withValues(alpha: 0.6))),
    );
    final img = u == null
        ? stand
        // 1.8.0: the cover saved with a download (a file on this device).
        : u.isScheme('file')
            ? Image.file(
                File(u.toFilePath()),
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                cacheWidth: cache,
                errorBuilder: (_, _, _) => stand,
              )
            : Image.network(
                u.toString(),
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                cacheWidth: cache,
                errorBuilder: (_, _, _) => stand,
                frameBuilder: (_, child, frame, sync) => frame == null && !sync ? stand : child,
              );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: shadow ? [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 24, offset: const Offset(0, 10))] : null,
      ),
      child: ClipRRect(borderRadius: r, child: img),
    );
  }
}

/// The song now, above the tab bar (phones) or at the bottom of the page
/// (wide screens); tap opens [NowPlayingScreen].
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  /// Its height (the pages leave room for it).
  static const double height = 64;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final music = ref.watch(servicesProvider).music;
    return ValueListenableBuilder(
      valueListenable: music.player,
      builder: (context, p, _) {
        final song = p.current;
        if (song == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        final len = p.length;
        final progress = len > Duration.zero ? (p.position.inMilliseconds / len.inMilliseconds).clamp(0.0, 1.0) : 0.0;
        return SizedBox(
          height: height,
          child: GlassSurface(
            borderRadius: BorderRadius.circular(18),
            legible: true,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => openNowPlaying(context),
                child: Stack(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
                    child: Row(children: [
                      Hero(tag: 'music-cover', child: CoverArt(url: music.coverUrl(song.coverArt, size: 120), size: 46, radius: 8)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Semantics(
                          label: 'Now playing: ${song.title}${song.artist.isEmpty ? '' : ', ${song.artist}'}. Opens the player.',
                          excludeSemantics: true,
                          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                            Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                          ]),
                        ),
                      ),
                      if (p.loading)
                        const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)))
                      else
                        IconButton(
                          tooltip: p.playing ? 'Pause' : 'Play',
                          iconSize: 30,
                          icon: Icon(p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                          onPressed: () => unawaited(music.toggle()),
                        ),
                      IconButton(
                        tooltip: 'Next song',
                        iconSize: 28,
                        icon: const Icon(Icons.skip_next_rounded),
                        onPressed: p.index + 1 < p.queue.length || p.repeat == MusicRepeat.all ? () => unawaited(music.next()) : null,
                      ),
                    ]),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 2,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(value: progress, minHeight: 2, backgroundColor: Colors.transparent),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Whether [me] may use the music (the mini player and the Music page).
bool musicAllowed(WidgetRef ref) => ref.watch(currentUserProvider).can(Perm.music);

void openNowPlaying(BuildContext context) {
  // The album / artist links open in the Music page of the shell.
  final shell = ShellController.maybeOf(context);
  unawaited(Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    opaque: false,
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 320),
    reverseTransitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (_, _, _) => NowPlayingScreen(shell: shell),
    transitionsBuilder: (_, a, _, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
      child: child,
    ),
  )));
}

/// The full player, Apple Music style: the cover over a blur of its own
/// colours, the song, the progress, the controls, the volume, the speaker
/// and Up Next. Swipe down to close.
class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key, this.shell});

  /// Where "Go to the album / artist" opens (null: over everything).
  final ShellController? shell;

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  double? _dragging;
  double? _volume;
  double _pull = 0;
  bool _queue = false;

  @override
  Widget build(BuildContext context) {
    final music = ref.watch(servicesProvider).music;
    return ValueListenableBuilder(
      valueListenable: music.player,
      builder: (context, p, _) {
        final song = p.current;
        if (song == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
          });
          return const SizedBox.shrink();
        }
        final size = MediaQuery.sizeOf(context);
        final wide = size.width > size.height && size.width >= 700;
        final cover = music.coverUrl(song.coverArt, size: 600);
        final body = wide
            ? Row(children: [
                Expanded(child: Center(child: _artwork(music, song, p, size.height * 0.62))),
                const SizedBox(width: 24),
                Expanded(child: _queue ? _UpNext(music: music, state: p) : _controls(context, music, song, p)),
              ])
            : Column(children: [
                Expanded(
                  child: _queue
                      ? _UpNext(music: music, state: p)
                      : Center(child: _artwork(music, song, p, (size.width - 48).clamp(120.0, 420.0))),
                ),
                if (_queue) _compactSong(context, song, p) else const SizedBox(height: 8),
                _controls(context, music, song, p, compact: _queue),
              ]);
        return GestureDetector(
          onVerticalDragUpdate: (d) => setState(() => _pull = (_pull + d.delta.dy).clamp(0.0, 400.0)),
          onVerticalDragEnd: (d) {
            if (_pull > 120 || (d.primaryVelocity ?? 0) > 900) {
              Navigator.of(context).pop();
            } else {
              setState(() => _pull = 0);
            }
          },
          child: Transform.translate(
            offset: Offset(0, _pull),
            child: Material(
              color: Colors.black,
              clipBehavior: Clip.antiAlias,
              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
              child: Theme(
                data: ThemeData(brightness: Brightness.dark, colorSchemeSeed: Theme.of(context).colorScheme.primary, useMaterial3: true),
                // Found on the Android emulator (Impeller on OpenGL ES): the
                // player's background was not drawn and the page behind
                // showed through. Now a plain black fill, the blur only over
                // a cover that has loaded, and a plain darkening instead of
                // a gradient (that GPU cannot run Impeller's gradient shader).
                child: Stack(fit: StackFit.expand, children: [
                  const ColoredBox(color: Colors.black),
                  // The cover's colours, blurred, behind everything.
                  if (cover != null)
                    Image.network(
                      cover.toString(),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      frameBuilder: (_, child, frame, _) => frame == null ? const SizedBox.shrink() : ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: 60, sigmaY: 60, tileMode: TileMode.mirror), child: child),
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  const ColoredBox(color: Color(0xB3000000)),
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                      child: Column(children: [
                        Center(
                          // Its own node: without `container` the label went
                          // to the whole player (seen on the emulator, where
                          // "Close the player" covered the screen).
                          child: Semantics(
                            container: true,
                            button: true,
                            label: 'Close the player',
                            excludeSemantics: true,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => Navigator.of(context).pop(),
                              // A finger-sized target around the small grabber.
                              child: SizedBox(
                                width: 96,
                                height: 32,
                                child: Center(child: Container(width: 40, height: 5, decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(3)))),
                              ),
                            ),
                          ),
                        ),
                        Expanded(child: body),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _artwork(MusicService music, MusicSong song, MusicPlayerState p, double size) => AnimatedScale(
        scale: p.playing ? 1 : 0.82,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutBack,
        child: Hero(tag: 'music-cover', child: CoverArt(url: music.coverUrl(song.coverArt, size: 600), size: size, radius: 14, shadow: true)),
      );

  Widget _compactSong(BuildContext context, MusicSong song, MusicPlayerState p) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(children: [
          CoverArt(url: ref.read(servicesProvider).music.coverUrl(song.coverArt, size: 120), size: 44, radius: 6),
          const SizedBox(width: 10),
          Expanded(child: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
      );

  Widget _controls(BuildContext context, MusicService music, MusicSong song, MusicPlayerState p, {bool compact = false}) {
    final theme = Theme.of(context);
    final len = p.length;
    final pos = _dragging != null ? Duration(milliseconds: (_dragging! * len.inMilliseconds).round()) : p.position;
    final value = len > Duration.zero ? (pos.inMilliseconds / len.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    const white = Colors.white;
    final dim = Colors.white.withValues(alpha: 0.6);
    final rows = <Widget>[
      if (!compact) ...[
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: white)),
              GestureDetector(
                onTap: song.artistId == null
                    ? null
                    : () {
                        _openFromPlayer(context, widget.shell, ArtistScreen(artistId: song.artistId!, name: song.artist));
                        Navigator.of(context).pop();
                      },
                child: Text(song.artist.isEmpty ? song.album : song.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, color: dim)),
              ),
            ]),
          ),
          IconButton(
            tooltip: song.starred ? 'Remove from favourites' : 'Add to favourites',
            icon: Icon(song.starred ? Icons.favorite : Icons.favorite_border, color: white),
            onPressed: () async {
              final err = await music.toggleStar(song);
              if (err != null && context.mounted) showSnack(context, err, error: true);
            },
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            icon: const Icon(Icons.more_horiz, color: white),
            onSelected: (v) {
              if (v == 'album' && song.albumId != null) {
                _openFromPlayer(context, widget.shell, AlbumScreen(albumId: song.albumId!, name: song.album));
                Navigator.of(context).pop();
              }
            },
            itemBuilder: (_) => [
              if (song.albumId != null) const PopupMenuItem(value: 'album', child: ListTile(leading: Icon(Icons.album_outlined), title: Text('Go to the album'))),
            ],
          ),
        ]),
        const SizedBox(height: 10),
      ],
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 4,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          activeTrackColor: white,
          inactiveTrackColor: Colors.white24,
          thumbColor: white,
        ),
        child: Slider(
          value: value,
          semanticFormatterCallback: (_) => '${fmtClock(pos)} of ${fmtClock(len)}',
          onChanged: len > Duration.zero ? (v) => setState(() => _dragging = v) : null,
          onChangeEnd: (v) {
            setState(() => _dragging = null);
            unawaited(music.seek(Duration(milliseconds: (v * len.inMilliseconds).round())));
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(children: [
          Text(fmtClock(pos), style: TextStyle(color: dim, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()])),
          const Spacer(),
          if (song.suffix != null) Text('${song.suffix!.toUpperCase()}${song.bitRate == null ? '' : ' ${song.bitRate} kbit/s'}', style: TextStyle(color: dim, fontSize: 11)),
          const Spacer(),
          Text(len > Duration.zero ? '-${fmtClock(len - pos)}' : '', style: TextStyle(color: dim, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      ),
      SizedBox(height: compact ? 4 : 12),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        IconButton(
          tooltip: p.shuffle ? 'Shuffle is on' : 'Shuffle is off',
          isSelected: p.shuffle,
          icon: Icon(Icons.shuffle, color: p.shuffle ? white : dim),
          style: IconButton.styleFrom(backgroundColor: p.shuffle ? Colors.white24 : null),
          onPressed: () => music.setShuffle(!p.shuffle),
        ),
        IconButton(tooltip: 'Previous song', iconSize: 44, icon: const Icon(Icons.skip_previous_rounded, color: white), onPressed: () => unawaited(music.previous())),
        p.loading
            ? const SizedBox(width: 72, height: 72, child: Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator(color: white)))
            : IconButton(
                tooltip: p.playing ? 'Pause' : 'Play',
                iconSize: 64,
                icon: Icon(p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: white),
                onPressed: () => unawaited(music.toggle()),
              ),
        IconButton(
          tooltip: 'Next song',
          iconSize: 44,
          icon: Icon(Icons.skip_next_rounded, color: p.index + 1 < p.queue.length || p.repeat == MusicRepeat.all ? white : dim),
          onPressed: () => unawaited(music.next()),
        ),
        IconButton(
          tooltip: switch (p.repeat) {
            MusicRepeat.off => 'Repeat is off',
            MusicRepeat.all => 'Repeat all',
            MusicRepeat.one => 'Repeat this song',
          },
          icon: Icon(p.repeat == MusicRepeat.one ? Icons.repeat_one : Icons.repeat, color: p.repeat == MusicRepeat.off ? dim : white),
          style: IconButton.styleFrom(backgroundColor: p.repeat == MusicRepeat.off ? null : Colors.white24),
          onPressed: music.cycleRepeat,
        ),
      ]),
      if (p.error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(p.error!, textAlign: TextAlign.center, style: TextStyle(color: theme.colorScheme.error))),
      SizedBox(height: compact ? 2 : 10),
      Row(children: [
        Icon(Icons.volume_mute, color: dim, size: 18),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(trackHeight: 4, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5), activeTrackColor: white, inactiveTrackColor: Colors.white24, thumbColor: white),
            child: Slider(
              value: _volume ?? p.volume,
              semanticFormatterCallback: (v) => 'Volume ${(v * 100).round()} %',
              onChanged: (v) => setState(() => _volume = v),
              onChangeEnd: (v) {
                setState(() => _volume = null);
                unawaited(music.setVolume(v));
              },
            ),
          ),
        ),
        Icon(Icons.volume_up, color: dim, size: 18),
      ]),
      const SizedBox(height: 4),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        SpeakerButton(music: music, color: dim, activeColor: theme.colorScheme.primary),
        SleepTimerButton(music: music, color: dim, activeColor: theme.colorScheme.primary),
        IconButton(
          tooltip: _queue ? 'Hide Up Next' : 'Up Next',
          isSelected: _queue,
          icon: Icon(Icons.queue_music, color: _queue ? white : dim),
          style: IconButton.styleFrom(backgroundColor: _queue ? Colors.white24 : null),
          onPressed: () => setState(() => _queue = !_queue),
        ),
      ]),
    ];
    return SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: rows));
  }
}

/// Opens [page] on the Music page, after the player has closed.
void _openFromPlayer(BuildContext context, ShellController? shell, Widget page) {
  final root = Navigator.of(context, rootNavigator: true);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (shell != null) {
      shell.select(AppSection.music);
      unawaited(shell.push<void>(page, section: AppSection.music));
    } else {
      unawaited(root.push(MaterialPageRoute<void>(builder: (_) => page)));
    }
  });
}

class _UpNext extends StatelessWidget {
  const _UpNext({required this.music, required this.state});
  final MusicService music;
  final MusicPlayerState state;

  @override
  Widget build(BuildContext context) {
    final p = state;
    final start = p.index + 1;
    final next = p.upNext;
    final dim = Colors.white.withValues(alpha: 0.6);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Expanded(child: Text('Up Next', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Colors.white))),
        Text('${next.length} song${next.length == 1 ? '' : 's'}', style: TextStyle(color: dim)),
      ]),
      const SizedBox(height: 6),
      Expanded(
        child: next.isEmpty
            ? Center(child: Text('Nothing after this song.', style: TextStyle(color: dim)))
            : ReorderableListView.builder(
                buildDefaultDragHandles: false,
                itemCount: next.length,
                onReorderItem: (from, to) => music.move(start + from, start + to),
                itemBuilder: (context, i) {
                  final s = next[i];
                  return Dismissible(
                    key: ValueKey('q${start + i}:${s.id}'),
                    direction: DismissDirection.endToStart,
                    background: Container(alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 16), color: Colors.red.withValues(alpha: 0.5), child: const Icon(Icons.delete_outline, color: Colors.white)),
                    onDismissed: (_) => music.removeAt(start + i),
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CoverArt(url: music.coverUrl(s.coverArt, size: 120), size: 42, radius: 5),
                      title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
                      subtitle: Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: dim)),
                      trailing: ReorderableDragStartListener(index: i, child: Padding(padding: const EdgeInsets.all(8), child: Icon(Icons.drag_handle, color: dim))),
                      onTap: () => unawaited(music.jumpTo(start + i)),
                    ),
                  );
                },
              ),
      ),
    ]);
  }
}

/// The sleep timer (1.8.0, owner: "sleep timer for music"; "if the timer
/// ends let it wait till the currently playing song complete and turn
/// off"): a time, or the end of this song; it shows what is left.
class SleepTimerButton extends StatefulWidget {
  const SleepTimerButton({super.key, required this.music, required this.color, required this.activeColor});
  final MusicService music;
  final Color color;
  final Color activeColor;

  /// The times offered, in minutes.
  static const minutes = [15, 30, 45, 60, 90];

  /// "23 min", "1 h 05 min" (rounded up to the minute).
  static String leftText(Duration d) {
    final m = (d.inSeconds / 60).ceil().clamp(1, 24 * 60);
    if (m < 60) return '$m min';
    return '${m ~/ 60} h ${(m % 60).toString().padLeft(2, '0')} min';
  }

  @override
  State<SleepTimerButton> createState() => _SleepTimerButtonState();
}

class _SleepTimerButtonState extends State<SleepTimerButton> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // The minutes left go down while the player is open.
    _tick = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && widget.music.sleep.value != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _choose(SleepTimer? now) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Sleep timer', style: Theme.of(c).textTheme.titleLarge),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'When the time is up, the song that is playing still plays to its end, then the music stops.',
                style: Theme.of(c).textTheme.bodyMedium?.copyWith(color: Theme.of(c).colorScheme.onSurfaceVariant),
              ),
            ),
            for (final m in SleepTimerButton.minutes)
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text(m < 60 ? '$m minutes' : (m == 60 ? '1 hour' : '1 hour 30 minutes')),
                onTap: () => Navigator.of(c).pop('$m'),
              ),
            ListTile(
              leading: const Icon(Icons.music_note_outlined),
              title: const Text('End of this song'),
              onTap: () => Navigator.of(c).pop('song'),
            ),
            if (now != null)
              ListTile(
                leading: const Icon(Icons.timer_off_outlined),
                title: const Text('Turn off the sleep timer'),
                onTap: () => Navigator.of(c).pop('off'),
              ),
          ]),
        ),
      ),
    );
    if (choice == null) return;
    final music = widget.music;
    switch (choice) {
      case 'off':
        music.cancelSleepTimer();
      case 'song':
        music.sleepAfterThisSong();
      default:
        music.setSleepTimer(Duration(minutes: int.parse(choice)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SleepTimer?>(
      valueListenable: widget.music.sleep,
      builder: (context, t, _) {
        final on = t != null;
        final c = on ? widget.activeColor : widget.color;
        final label = t == null ? null : (t.afterSong ? 'After this song' : SleepTimerButton.leftText(t.left(DateTime.now())));
        return Semantics(
          button: true,
          label: t == null
              ? 'Sleep timer: off. Stops the music after a time.'
              : (t.afterSong ? 'Sleep timer: the music stops after this song.' : 'Sleep timer: $label left, then the music stops after the song.'),
          excludeSemantics: true,
          child: on
              ? TextButton.icon(
                  onPressed: () => unawaited(_choose(t)),
                  icon: Icon(Icons.bedtime, color: c),
                  label: Text(label!, style: TextStyle(color: c)),
                )
              : IconButton(
                  tooltip: 'Sleep timer',
                  icon: Icon(Icons.bedtime_outlined, color: c),
                  onPressed: () => unawaited(_choose(t)),
                ),
        );
      },
    );
  }
}

/// The speaker button (1.7.0, owner: "route it just like the native player
/// do"): opens the system's own choice of speakers (AirPlay and Bluetooth on
/// the iPhone, the output switcher on Android, the sound settings on
/// Windows) and shows where the sound goes now.
class SpeakerButton extends StatefulWidget {
  const SpeakerButton({super.key, required this.music, required this.color, required this.activeColor});
  final MusicService music;
  final Color color;
  final Color activeColor;

  @override
  State<SpeakerButton> createState() => _SpeakerButtonState();
}

class _SpeakerButtonState extends State<SpeakerButton> with WidgetsBindingObserver {
  String? _route;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
    // The picker is the system's: look again now and then (a Bluetooth
    // speaker may also connect by itself).
    _tick = Timer.periodic(const Duration(seconds: 4), (_) => unawaited(_refresh()));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  @override
  void dispose() {
    _tick?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refresh() async {
    final r = await widget.music.speakerName();
    if (mounted && r != _route) setState(() => _route = r);
  }

  Future<void> _open() async {
    final shown = await widget.music.showSpeakers();
    if (!mounted) return;
    if (!shown) {
      // A dialog: a message bar would sit behind the full player.
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Speakers'),
          content: Text(kIsWeb
              ? 'The browser plays through the speaker this device uses: pick it in the device\'s own sound settings.'
              : 'This device has no speaker picker: pick the speaker in its sound settings.'),
          actions: [TextButton(onPressed: () => Navigator.of(c).pop(), child: const Text('OK'))],
        ),
      );
      if (!mounted) return;
    }
    // The choice is made in the system's own window.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final elsewhere = _route != null;
    final apple = defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS;
    final c = elsewhere ? widget.activeColor : widget.color;
    return Semantics(
      button: true,
      label: 'Speaker: ${_route ?? 'this device'}. Opens the system\'s choice of speakers.',
      excludeSemantics: true,
      child: TextButton.icon(
        onPressed: () => unawaited(_open()),
        icon: Icon(apple ? Icons.airplay : (elsewhere ? Icons.speaker_group : Icons.speaker_group_outlined), color: c),
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: Text(_route ?? 'This device', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c)),
        ),
      ),
    );
  }
}
