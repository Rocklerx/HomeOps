import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/home/ha_client.dart';
import '../../services/home/home_models.dart';
import '../../services/home/home_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import '../widgets/common.dart' show confirmAction;
import '../widgets/op_line.dart';

/// "1:02:03" / "4:05" for [seconds].
String mediaClock(double seconds) {
  final s = seconds.round();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}' : '$m:${sec.toString().padLeft(2, '0')}';
}

/// The second line of what plays on an Apple TV: "Series · S2E5 · App".
String appleTvSubtitle(HaEntity e) {
  final show = e.mediaSeries;
  final ep = [if (e.mediaSeason != null) 'S${e.mediaSeason}', if (e.mediaEpisode != null) 'E${e.mediaEpisode}'].join();
  return [
    ?show,
    if (ep.isNotEmpty) ep,
    if (show == null && e.mediaArtist != null) e.mediaArtist!,
    if (e.appName != null && e.appName != e.mediaTitle) e.appName!,
  ].join(' · ');
}

/// Whether the Apple TV reports something playing (or paused).
bool appleTvHasMedia(HaEntity? e) => e != null && !e.unavailable && (e.mediaTitle != null || e.playing || e.paused);

/// Now playing on the Apple TV (1.5.0, like the Echo card): artwork, title,
/// series / episode or artist, the app, progress, the transport buttons and
/// the volume. Only buttons Home Assistant (or the remote) can do.
class AppleTvNowPlaying extends ConsumerStatefulWidget {
  const AppleTvNowPlaying({super.key, required this.device, this.compact = false});
  final HomeDevice device;

  /// One line with play / pause (the "Today" card).
  final bool compact;

  @override
  ConsumerState<AppleTvNowPlaying> createState() => _AppleTvNowPlayingState();
}

class _AppleTvNowPlayingState extends ConsumerState<AppleTvNowPlaying> {
  Timer? _timer;
  ValueListenable<TickerModeData>? _ticking;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticking = TickerMode.getValuesNotifier(context);
  }

  @override
  void initState() {
    super.initState();
    // The progress runs on between the Apple TV's reports (only while this
    // page is on screen and something plays).
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !(_ticking?.value.enabled ?? true)) return;
      final e = ref.read(servicesProvider).home.entity(widget.device.entityId);
      if (e != null && e.playing && e.mediaDuration != null) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.read(servicesProvider).home;
    final id = widget.device.entityId;
    final e = home.entity(id);
    if (!appleTvHasMedia(e)) {
      return widget.compact ? const SizedBox.shrink() : Text('Nothing playing', style: Neon.muted(context, size: 12.5));
    }
    final pic = e!.entityPicture;
    final base = home.status.value.base;
    final art = pic == null || base == null ? null : (pic.startsWith('http') ? Uri.parse(pic) : base.resolve(pic));
    final title = e.mediaTitle ?? e.appName ?? 'Playing';
    final sub = appleTvSubtitle(e);
    final dur = e.mediaDuration;
    final pos = e.positionAt(DateTime.now());
    bool can(int f) => e.supports(f);
    final hasRemote = home.remoteFor(id) != null;
    void key(String k) => unawaited(home.tvKeys(id, [k]));
    final playPause = IconButton(
      tooltip: e.playing ? 'Pause' : 'Play',
      icon: Icon(e.playing ? Icons.pause_circle_outline : Icons.play_circle_outline),
      onPressed: (can(MediaFeature.pause) || can(MediaFeature.play))
          ? () => unawaited(home.media(id, e.playing ? 'pause' : 'play'))
          : (hasRemote ? () => key('play_pause') : null),
    );
    Widget artwork(double size) => ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: size,
            height: size,
            child: art == null
                ? ColoredBox(color: Colors.white10, child: Icon(Icons.movie_outlined, size: size * 0.45, color: Theme.of(context).colorScheme.onSurfaceVariant))
                : Image.network(art.toString(), fit: BoxFit.cover, errorBuilder: (_, _, _) => const ColoredBox(color: Colors.white10, child: Icon(Icons.movie_outlined))),
          ),
        );
    if (widget.compact) {
      return Row(children: [
        artwork(34),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Neon.heading(context, size: 13), maxLines: 1, overflow: TextOverflow.ellipsis),
            if (sub.isNotEmpty) Text(sub, style: Neon.muted(context, size: 11.5), maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
        playPause,
      ]);
    }
    final volumeSet = can(MediaFeature.volumeSet) && e.volume != null;
    final volumeKeys = can(MediaFeature.volumeStep) || hasRemote;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        artwork(64),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: Neon.heading(context, size: 14.5), maxLines: 2, overflow: TextOverflow.ellipsis),
            if (sub.isNotEmpty) Text(sub, style: Neon.muted(context, size: 12.5), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(e.playing ? 'Playing' : (e.paused ? 'Paused' : e.state), style: Neon.muted(context, size: 11.5)),
          ]),
        ),
      ]),
      if (dur != null && dur > 0 && pos != null) ...[
        const SizedBox(height: 8),
        Semantics(
          label: 'Position ${mediaClock(pos)} of ${mediaClock(dur)}',
          excludeSemantics: true,
          child: Row(children: [
            Text(mediaClock(pos), style: Neon.muted(context, size: 11)),
            const SizedBox(width: 8),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(value: (pos / dur).clamp(0.0, 1.0), minHeight: 4, color: Neon.cyan, backgroundColor: Colors.white12),
              ),
            ),
            const SizedBox(width: 8),
            Text(mediaClock(dur), style: Neon.muted(context, size: 11)),
          ]),
        ),
      ],
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (hasRemote) IconButton(tooltip: 'Back 10 seconds', icon: const Icon(Icons.replay_10), onPressed: () => key('skip_backward')),
        if (can(MediaFeature.previousTrack) || hasRemote)
          IconButton(
            tooltip: 'Previous',
            icon: const Icon(Icons.skip_previous),
            onPressed: () => can(MediaFeature.previousTrack) ? unawaited(home.media(id, 'previous')) : key('previous'),
          ),
        playPause,
        if (can(MediaFeature.nextTrack) || hasRemote)
          IconButton(tooltip: 'Next', icon: const Icon(Icons.skip_next), onPressed: () => can(MediaFeature.nextTrack) ? unawaited(home.media(id, 'next')) : key('next')),
        if (hasRemote) IconButton(tooltip: 'Forward 10 seconds', icon: const Icon(Icons.forward_10), onPressed: () => key('skip_forward')),
      ]),
      if (volumeSet || volumeKeys) AppleTvVolume(device: widget.device),
    ]);
  }
}

/// Volume of an Apple TV: a slider when it reports its volume (a HomePod,
/// or speakers it controls), else - / + (HDMI-CEC volume of the TV or the
/// sound bar).
class AppleTvVolume extends ConsumerStatefulWidget {
  const AppleTvVolume({super.key, required this.device});
  final HomeDevice device;

  @override
  ConsumerState<AppleTvVolume> createState() => _AppleTvVolumeState();
}

class _AppleTvVolumeState extends ConsumerState<AppleTvVolume> {
  double? _drag;
  String? _error;

  Future<void> _step(bool up) async {
    unawaited(HapticFeedback.selectionClick());
    final r = await ref.read(servicesProvider).home.volumeStep(widget.device.entityId, up);
    if (mounted) setState(() => _error = r.outcome == OpOutcome.failed ? r.message : null);
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.read(servicesProvider).home;
    final e = home.entity(widget.device.entityId);
    final slider = e != null && e.supports(MediaFeature.volumeSet) && e.volume != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        IconButton(tooltip: 'Volume down', icon: const Icon(Icons.volume_down), onPressed: () => _step(false)),
        if (slider)
          Expanded(
            child: Slider(
              value: (_drag ?? e.volume!).clamp(0, 1),
              onChanged: (v) => setState(() => _drag = v),
              onChangeEnd: (v) {
                unawaited(home.setVolume(widget.device.entityId, v));
                setState(() => _drag = null);
              },
            ),
          )
        else
          Expanded(child: Text('Volume', textAlign: TextAlign.center, style: Neon.muted(context, size: 12.5))),
        IconButton(tooltip: 'Volume up', icon: const Icon(Icons.volume_up), onPressed: () => _step(true)),
      ]),
      if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 12)),
    ]);
  }
}

/// Opens the remote for an Apple TV.
Future<void> showAppleTvRemote(BuildContext context, HomeDevice device) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => AppleTvRemote(device: device),
    );

/// The remote (1.5.0): arrows and OK (hold for more), Back, TV, Control
/// Center, play / pause, skipping, volume and power; and the Bluetooth
/// shortcut, whose way the owner records here once.
class AppleTvRemote extends ConsumerStatefulWidget {
  const AppleTvRemote({super.key, required this.device});
  final HomeDevice device;

  @override
  ConsumerState<AppleTvRemote> createState() => _AppleTvRemoteState();
}

class _AppleTvRemoteState extends ConsumerState<AppleTvRemote> {
  /// The way to Bluetooth while it is being recorded.
  List<String>? _recording;
  bool _preparing = false;
  String? _error;

  String get _id => widget.device.entityId;

  Future<void> _key(String k, {int repeats = 1, double? hold}) async {
    final home = ref.read(servicesProvider).home;
    unawaited(HapticFeedback.selectionClick());
    if (_recording != null && repeats == 1 && hold == null && HomeService.pathKeys.contains(k)) setState(() => _recording!.add(k));
    final r = await home.tvKeys(_id, [k], repeats: repeats, holdSecs: hold);
    if (mounted) setState(() => _error = r.outcome == OpOutcome.failed ? r.message : null);
  }

  Future<void> _startRecording() async {
    final home = ref.read(servicesProvider).home;
    setState(() {
      _preparing = true;
      _error = null;
    });
    final r = await home.openTvSettingsTop(_id);
    if (!mounted) return;
    setState(() {
      _preparing = false;
      // 1.5.1: "sent" is the best the Apple TV can say (it does not report
      // its screen); the owner sees Settings on the TV.
      if (r.accepted) {
        _recording = [];
      } else {
        _error = r.message;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.read(servicesProvider).home;
    return ListenableBuilder(
      listenable: Listenable.merge([home.status, home.tick]),
      builder: (context, _) {
        final e = home.entity(_id);
        final reachable = home.status.value.connected && e != null && !e.unavailable;
        final hasRemote = home.remoteFor(_id) != null;
        final awake = e != null && HomeService.tvAwake(e);
        final op = home.op(_id);
        final path = home.tvBluetoothPath(_id);
        final enabled = reachable && hasRemote && !_preparing;
        Widget round(String key, IconData icon, String tip, {double? hold}) => _RoundKey(
              icon: icon,
              tooltip: tip,
              onTap: enabled ? () => _key(key) : null,
              onLongPress: enabled && hold != null ? () => _key(key, hold: hold) : null,
            );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Icon(Icons.tv, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(home.nameOf(widget.device), style: Neon.heading(context, size: 16))),
                IconButton.filledTonal(
                  tooltip: awake ? 'Turn off the Apple TV' : 'Turn on the Apple TV',
                  onPressed: reachable ? () => unawaited(home.setTvPower(_id, !awake)) : null,
                  icon: Icon(Icons.power_settings_new, color: awake ? AppColors.success : null),
                ),
              ]),
              if (!reachable)
                Text(home.status.value.connected ? 'The Apple TV is not reachable.' : 'No connection to Home Assistant.', style: Neon.muted(context, size: 12.5))
              else if (!hasRemote)
                Text('Home Assistant has no remote for this Apple TV (remote.… entity).', style: Neon.muted(context, size: 12.5)),
              if (appleTvHasMedia(e)) ...[const SizedBox(height: 6), AppleTvNowPlaying(device: widget.device, compact: true)],
              const SizedBox(height: 12),
              Center(
                child: _DPad(
                  enabled: enabled,
                  onKey: (k) => _key(k),
                  // Hold an arrow: it repeats (scrolls fast); hold OK: the
                  // long press of the Apple remote (menus of the item).
                  onLongKey: (k) => k == 'select' ? _key(k, hold: 1) : _key(k, repeats: 5),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(alignment: WrapAlignment.center, spacing: 14, runSpacing: 10, children: [
                round('menu', Icons.arrow_back, 'Back (Menu)', hold: 1),
                round('home', Icons.tv_outlined, 'TV / Home', hold: 1),
                round('control_center', Icons.toggle_on_outlined, 'Control Center'),
                round('play_pause', Icons.play_arrow_outlined, 'Play / Pause'),
              ]),
              const SizedBox(height: 10),
              Wrap(alignment: WrapAlignment.center, spacing: 14, runSpacing: 10, children: [
                round('skip_backward', Icons.replay_10, 'Back 10 seconds'),
                round('previous', Icons.skip_previous, 'Previous'),
                round('next', Icons.skip_next, 'Next'),
                round('skip_forward', Icons.forward_10, 'Forward 10 seconds'),
                round('top_menu', Icons.home_outlined, 'Top menu'),
              ]),
              const SizedBox(height: 8),
              if (reachable) AppleTvVolume(device: widget.device),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 12.5))),
              if (op != null && op.entityId == _id)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(op.pending ? op.label : op.result!.line, style: TextStyle(fontSize: 12, color: op.pending ? AppColors.info : opColor(op.result!))),
                ),
              const Divider(height: 28),
              _BluetoothSection(
                path: path,
                recording: _recording,
                preparing: _preparing,
                enabled: reachable && hasRemote,
                onOpen: () => unawaited(home.openTvBluetooth(_id)),
                onRecord: _startRecording,
                onUndo: () => setState(() => _recording!.removeLast()),
                onStartHere: () => setState(() => _recording = []),
                onCancel: () => setState(() => _recording = null),
                onSave: () {
                  // 1.7.0: a way that cannot be saved stays in the recorder
                  // with the reason (1.6.0 dropped it and kept the old one).
                  final why = home.saveTvBluetoothPath(_id, _recording!);
                  setState(() {
                    _error = why;
                    if (why == null) _recording = null;
                  });
                },
                onReset: () async {
                  final ok = await confirmAction(
                    context,
                    title: 'Delete the recorded way?',
                    message: 'The Bluetooth button goes until you record the way again (on all your devices).',
                    confirmLabel: 'Delete',
                    destructive: true,
                  );
                  if (!ok || !mounted) return;
                  home.resetTvBluetoothPath(_id);
                  setState(() => _error = null);
                },
              ),
            ]),
          ),
        );
      },
    );
  }
}

const _keyNames = {'up': '↑', 'down': '↓', 'left': '←', 'right': '→', 'select': 'OK', 'menu': 'Back', 'home': 'Home', 'top_menu': 'Top menu'};

/// The steps of a way in arrows: "↓ ↓ OK ↓ OK".
String pathText(List<String> keys) => keys.map((k) => _keyNames[k] ?? k).join(' ');

class _BluetoothSection extends StatelessWidget {
  const _BluetoothSection({
    required this.path,
    required this.recording,
    required this.preparing,
    required this.enabled,
    required this.onOpen,
    required this.onRecord,
    required this.onUndo,
    required this.onStartHere,
    required this.onCancel,
    required this.onSave,
    required this.onReset,
  });
  final List<String> path;
  final List<String>? recording;
  final bool preparing;
  final bool enabled;
  final VoidCallback onOpen;
  final VoidCallback onRecord;
  final VoidCallback onUndo;

  /// Forgets the steps so far: the way starts from what the TV shows now.
  final VoidCallback onStartHere;
  final VoidCallback onCancel;
  final VoidCallback onSave;

  /// Deletes the recorded way (1.7.0).
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final rec = recording;
    final title = Row(children: [
      const Icon(Icons.bluetooth, size: 18, color: Neon.cyan),
      const SizedBox(width: 8),
      Text('Bluetooth shortcut', style: Neon.heading(context, size: 14.5)),
    ]);
    if (preparing) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title,
        const SizedBox(height: 6),
        Row(children: [
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Expanded(child: Text('Opening Settings and moving to the top on the Apple TV…', style: Neon.muted(context, size: 12.5))),
        ]),
      ]);
    }
    if (rec != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title,
        const SizedBox(height: 6),
        // 1.6.0 (owner): only two moves before recording; he records the rest.
        Text(
          'Recording. HomeOps opened Settings and moved to the top, nothing else. Now do every step yourself with the arrows, '
          'OK, Back and TV / Home above, as you would with the Apple remote (for example Remotes and Devices, then Bluetooth). '
          'Then press Save. When the way plays, HomeOps waits a second after every OK, Back and Home.',
          style: const TextStyle(fontSize: 13),
        ),
        const SizedBox(height: 4),
        // The Apple TV does not say what it shows, so the owner checks.
        Text(
          'Settings opened on another page? Record the Back presses too, or get to where you want to start and tap Start here.',
          style: Neon.muted(context, size: 12),
        ),
        const SizedBox(height: 6),
        Text(rec.isEmpty ? 'No steps yet' : 'Steps: ${pathText(rec)}', style: Neon.value(context, size: 13, color: Neon.cyan)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          FilledButton.icon(onPressed: rec.isEmpty ? null : onSave, icon: const Icon(Icons.check, size: 18), label: const Text('Save')),
          OutlinedButton(onPressed: rec.isEmpty ? null : onUndo, child: const Text('Undo last step')),
          OutlinedButton(onPressed: rec.isEmpty ? null : onStartHere, child: const Text('Start here')),
          TextButton(onPressed: onCancel, child: const Text('Cancel')),
        ]),
        Text('Undo removes the step from the recording only; press the opposite arrow to move back on the TV too.', style: Neon.muted(context, size: 11.5)),
      ]);
    }
    if (path.isEmpty) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        title,
        const SizedBox(height: 6),
        Text(
          'One tap to the Apple TV\'s Bluetooth settings (to reconnect a sound bar). Record the way once: '
          'HomeOps opens Settings and moves to the top, you do every step with this remote, HomeOps remembers the steps.',
          style: Neon.muted(context, size: 12.5),
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(onPressed: enabled ? onRecord : null, icon: const Icon(Icons.fiber_manual_record, size: 16), label: const Text('Record the way')),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      title,
      const SizedBox(height: 6),
      Text('Way: Settings, then ${pathText(path)}', style: Neon.muted(context, size: 12.5)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: [
        FilledButton.icon(onPressed: enabled ? onOpen : null, icon: const Icon(Icons.bluetooth_searching, size: 18), label: const Text('Open Bluetooth settings')),
        TextButton(onPressed: enabled ? onRecord : null, child: const Text('Record again')),
        TextButton.icon(onPressed: onReset, icon: const Icon(Icons.delete_outline, size: 18), label: const Text('Reset')),
      ]),
    ]);
  }
}

class _RoundKey extends StatelessWidget {
  const _RoundKey({required this.icon, required this.tooltip, required this.onTap, this.onLongPress});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: onTap != null,
        label: tooltip,
        excludeSemantics: true,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Material(
          color: theme.colorScheme.surfaceContainerHighest,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            onLongPress: onLongPress,
            child: SizedBox(width: 54, height: 54, child: Icon(icon, color: onTap == null ? theme.disabledColor : null)),
          ),
        ),
      ),
    );
  }
}

/// Arrows around OK, like the Apple remote's click pad.
class _DPad extends StatelessWidget {
  const _DPad({required this.enabled, required this.onKey, required this.onLongKey});
  final bool enabled;
  final ValueChanged<String> onKey;
  final ValueChanged<String> onLongKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget arrow(String key, IconData icon, String tip, Alignment a) => Align(
          alignment: a,
          child: Tooltip(
            message: tip,
            child: Semantics(
              button: true,
              label: tip,
              excludeSemantics: true,
              onTap: enabled ? () => onKey(key) : null,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: enabled ? () => onKey(key) : null,
                onLongPress: enabled ? () => onLongKey(key) : null,
                child: SizedBox(width: 64, height: 64, child: Icon(icon, size: 34, color: enabled ? null : theme.disabledColor)),
              ),
            ),
          ),
        );
    return SizedBox(
      width: 230,
      height: 230,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: theme.colorScheme.surfaceContainerHigh,
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Stack(children: [
          arrow('up', Icons.keyboard_arrow_up, 'Up', Alignment.topCenter),
          arrow('down', Icons.keyboard_arrow_down, 'Down', Alignment.bottomCenter),
          arrow('left', Icons.keyboard_arrow_left, 'Left', Alignment.centerLeft),
          arrow('right', Icons.keyboard_arrow_right, 'Right', Alignment.centerRight),
          Center(
            child: Semantics(
              button: true,
              label: 'OK (Select)',
              excludeSemantics: true,
              onTap: enabled ? () => onKey('select') : null,
              child: Material(
                color: theme.colorScheme.surfaceContainerHighest,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: enabled ? () => onKey('select') : null,
                  onLongPress: enabled ? () => onLongKey('select') : null,
                  child: SizedBox(width: 92, height: 92, child: Center(child: Text('OK', style: Neon.heading(context, size: 18, color: enabled ? null : theme.disabledColor)))),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
