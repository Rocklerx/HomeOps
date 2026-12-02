import 'dart:async';
import 'dart:ui' as ui;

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
    final stand = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(colors: [scheme.primary.withValues(alpha: 0.35), scheme.tertiary.withValues(alpha: 0.25)], begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: Center(child: Icon(Icons.music_note, size: size * 0.42, color: scheme.onSurface.withValues(alpha: 0.6))),
    );
    final img = url == null
        ? stand
        : Image.network(
            url.toString(),
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(32, 1200),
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
                              p.output.kind == OutputKind.device ? song.artist : '${song.artist.isEmpty ? '' : '${song.artist} · '}${p.output.name}',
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
      if (p.note != null && p.error == null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(p.note!, textAlign: TextAlign.center, style: TextStyle(color: dim, fontSize: 12))),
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
        TextButton.icon(
          onPressed: () => unawaited(showSpeakerPicker(context, music)),
          icon: Icon(_outputIcon(p.output.kind), color: p.output.kind == OutputKind.device ? dim : theme.colorScheme.primary),
          label: Text(p.output.name, style: TextStyle(color: p.output.kind == OutputKind.device ? dim : theme.colorScheme.primary)),
        ),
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

IconData _outputIcon(OutputKind k) => switch (k) {
      OutputKind.device => Icons.phone_iphone,
      OutputKind.speaker => Icons.speaker_group_outlined,
      OutputKind.echoBluetooth => Icons.bluetooth_audio,
    };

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

/// Where the music plays: this device, an Apple TV or another speaker in
/// Home Assistant, or an Echo by Bluetooth.
Future<void> showSpeakerPicker(BuildContext context, MusicService music) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _SpeakerPicker(music: music),
    );

class _SpeakerPicker extends StatefulWidget {
  const _SpeakerPicker({required this.music});
  final MusicService music;

  @override
  State<_SpeakerPicker> createState() => _SpeakerPickerState();
}

class _SpeakerPickerState extends State<_SpeakerPicker> {
  String? _busy;
  String? _error;

  Future<void> _pick(MusicOutput o) async {
    final m = widget.music;
    if (o.kind == OutputKind.echoBluetooth && m.echoBluetoothName(o.id) == null) {
      final name = await _askBluetoothName(o);
      if (name == null) return;
      m.setEchoBluetoothName(o.id, name);
    }
    setState(() {
      _busy = o.id;
      _error = null;
    });
    final err = await m.setOutput(o);
    if (!mounted) return;
    setState(() {
      _busy = null;
      _error = err;
    });
    if (err == null) Navigator.of(context).pop();
  }

  Future<String?> _askBluetoothName(MusicOutput o) async {
    final choices = widget.music.echoBluetoothChoices(o.id);
    return showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('This device on ${o.name}'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              choices.isEmpty
                  ? 'The Echo knows no Bluetooth devices yet. Pair this device with the Echo once (in the Alexa app: Devices → the Echo → Bluetooth devices → Pair a new device), then try again.'
                  : 'Echos cannot play a link, so HomeOps plays here and the Echo plays it by Bluetooth. Which of these is this device? (Pair it in the Alexa app first if it is not listed.)',
            ),
          ),
          for (final n in choices) SimpleDialogOption(onPressed: () => Navigator.of(c).pop(n), child: Text(n)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.music;
    final outs = m.outputs();
    final current = m.player.value.output;
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Play on', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final o in outs)
            ListTile(
              leading: Icon(_outputIcon(o.kind)),
              title: Text(o.name),
              subtitle: Text(switch (o.kind) {
                OutputKind.device => 'Here',
                OutputKind.speaker => 'Through Home Assistant',
                OutputKind.echoBluetooth => m.echoBluetoothName(o.id) == null ? 'By Bluetooth from this device (set up once)' : 'By Bluetooth from "${m.echoBluetoothName(o.id)}"',
              }),
              trailing: _busy == o.id
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : (o == current ? Icon(Icons.check_circle, color: theme.colorScheme.primary) : null),
              onTap: _busy != null ? null : () => unawaited(_pick(o)),
              onLongPress: o.kind == OutputKind.echoBluetooth
                  ? () async {
                      final name = await _askBluetoothName(o);
                      if (name != null) {
                        m.setEchoBluetoothName(o.id, name);
                        setState(() {});
                      }
                    }
                  : null,
            ),
          if (outs.length == 1)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text('Speakers come from Home Assistant: connect it on the Home page, and pick your Echos and Apple TV there.', style: theme.textTheme.bodySmall),
            ),
          if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, style: TextStyle(color: theme.colorScheme.error))),
        ]),
      ),
    );
  }
}
