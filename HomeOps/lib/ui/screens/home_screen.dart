import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/users.dart' show Perm;
import '../../services/home/ha_client.dart';
import '../../services/home/home_models.dart';
import '../../services/home/home_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/op_line.dart';
import '../widgets/page.dart';
import 'apple_tv_remote.dart';
import 'home_settings_screen.dart';
import 'light_sheet.dart';
import 'scene_sheet.dart';
import '../../core/formatters.dart';

export 'apple_tv_remote.dart' show showAppleTvRemote;
export 'light_sheet.dart' show showLightSheet;

/// Apps offered first on the Apple TV (when it has them installed).
const quickApps = ['Neptune', 'YouTube', 'Netflix'];

/// Smart home: scenes, sockets and the bulb, groups, Echo and Apple TV,
/// through Home Assistant.
/// The Home page's parts that can be arranged (1.6.0), in their default
/// order, with their names for Settings → Layout.
const homeParts = {
  'scenes': 'Scenes',
  'devices': 'Devices (sockets, bulbs)',
  'groups': 'Groups',
  'echo': 'Echo',
  'appletv': 'Apple TV',
};

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    // 1.6.0: the owner's order, and only the parts this user may see.
    final me = ref.watch(currentUserProvider);
    const partPerm = {'scenes': Perm.scenes, 'devices': Perm.devices, 'groups': Perm.groups, 'echo': Perm.echo, 'appletv': Perm.appleTv};
    final order = [for (final id in ref.watch(layoutProvider).visible('home', homeParts.keys.toList())) if (me.can(partPerm[id]!)) id];
    final settingsAllowed = me.can(Perm.homeSettings);
    final home = services.home;
    final devices = (ref.watch(homeDevicesProvider).value ?? home.repo.devices()).where((d) => !d.hidden).toList();
    final groups = ref.watch(homeGroupsProvider).value ?? const <HomeGroup>[];
    return ListenableBuilder(
      listenable: Listenable.merge([home.status, home.tick]),
      builder: (context, _) {
        final st = home.status.value;
        final switches = [for (final d in devices) if (d.kind.switchable) d];
        final sockets = [for (final d in devices) if (d.kind == DeviceKind.socket) d];
        final echos = [for (final d in devices) if (d.kind == DeviceKind.echo || d.kind == DeviceKind.media) d];
        final tvs = [for (final d in devices) if (d.kind == DeviceKind.appletv) d];
        return PageScaffold(
          scrollUnderBar: true,
          title: 'Home',
          subtitle: st.label,
          actions: [
            if (settingsAllowed)
              IconButton(
                tooltip: 'Home settings',
                icon: const Icon(Icons.tune),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HomeSettingsScreen())),
              ),
          ],
          body: ListView(
            padding: pagePadding(context),
            children: [
              _StatusBanner(status: st),
              if (st.phase == HomePhase.notSetUp)
                EmptyState(
                  icon: Icons.home_outlined,
                  title: 'Connect Home Assistant',
                  message: 'HomeOps shows your sockets, the bulb, the Echos and the Apple TV through Home Assistant on C1. '
                      'Scenes already work for HomeOps itself (night mode, night clock, morning view).',
                  action: FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HomeSettingsScreen())),
                    icon: const Icon(Icons.link),
                    label: const Text('Set up'),
                  ),
                )
              else if (devices.isEmpty)
                EmptyState(
                  icon: Icons.add_home_outlined,
                  title: 'Choose your devices',
                  message: 'Pick the sockets, the bulb, the Echos and the Apple TV that Home Assistant knows.',
                  action: FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HomeSettingsScreen())),
                    icon: const Icon(Icons.add),
                    label: const Text('Choose devices'),
                  ),
                ),
              // 1.6.0: the parts in the owner's order (Settings → Layout).
              for (final id in order) ...switch (id) {
                'scenes' => [
                    const SectionHeader(title: 'Scenes', icon: Icons.auto_awesome_outlined),
                    const SceneButtons(),
                    const SizedBox(height: 20),
                  ],
                'devices' when switches.isNotEmpty => [
                    const SectionHeader(
                      title: 'Devices',
                      icon: Icons.power_outlined,
                      subtitle: 'Green = on · red = off · grey = unavailable. A change shows only after the device confirmed it.',
                    ),
                    if (sockets.length > 1)
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: _GroupSummary(name: 'All sockets', ids: [for (final d in sockets) d.entityId])),
                    Wrap(spacing: 10, runSpacing: 10, children: [for (final d in switches) DeviceTile(device: d)]),
                    const SizedBox(height: 20),
                  ],
                'groups' when groups.isNotEmpty => [
                    const SectionHeader(title: 'Groups', icon: Icons.workspaces_outline),
                    for (final g in groups)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: NeonCard(
                          color: Theme.of(context).colorScheme.primary,
                          tint: 0.03,
                          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(g.name, style: Neon.heading(context, size: 14)),
                            _GroupSummary(name: '', ids: g.entities),
                          ]),
                        ),
                      ),
                    const SizedBox(height: 12),
                  ],
                'echo' when echos.isNotEmpty => [
                    const SectionHeader(title: 'Echo', icon: Icons.speaker_outlined),
                    for (final d in echos) Padding(padding: const EdgeInsets.only(bottom: 10), child: EchoCard(device: d)),
                    const SizedBox(height: 10),
                  ],
                'appletv' when tvs.isNotEmpty => [
                    const SectionHeader(title: 'Apple TV', icon: Icons.tv_outlined),
                    for (final d in tvs) Padding(padding: const EdgeInsets.only(bottom: 10), child: AppleTvCard(device: d)),
                    const SizedBox(height: 10),
                  ],
                _ => const <Widget>[],
              },
            ],
          ),
        );
      },
    );
  }
}

class _StatusBanner extends ConsumerWidget {
  const _StatusBanner({required this.status});
  final HomeStatus status;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.read(servicesProvider).home;
    switch (status.phase) {
      case HomePhase.connected:
        if (!status.admin) return const SizedBox.shrink();
        return const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: StaleBanner(
            icon: Icons.admin_panel_settings_outlined,
            color: AppColors.warning,
            message: 'This token belongs to a Home Assistant administrator. Safer: a separate non-admin user "homeops" (see the setup guide).',
          ),
        );
      case HomePhase.offline:
      case HomePhase.authFailed:
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: StaleBanner(
            icon: status.phase == HomePhase.authFailed ? Icons.key_off : Icons.cloud_off,
            color: AppColors.danger,
            message: '${status.label}. ${status.error ?? ''} Device states are not shown while HomeOps cannot reach it.',
            action: TextButton(onPressed: () => unawaited(home.reconnect()), child: const Text('Retry')),
          ),
        );
      case HomePhase.connecting:
        return const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator(minHeight: 2));
      case HomePhase.notSetUp:
        return const SizedBox.shrink();
    }
  }
}

/// "2 of 4 on [On] [Off]" for a set of devices.
class _GroupSummary extends ConsumerStatefulWidget {
  const _GroupSummary({required this.name, required this.ids});
  final String name;
  final List<String> ids;

  @override
  ConsumerState<_GroupSummary> createState() => _GroupSummaryState();
}

class _GroupSummaryState extends ConsumerState<_GroupSummary> {
  bool _busy = false;
  String? _result;

  Future<void> _switch(bool on) async {
    final services = ref.read(servicesProvider);
    final home = services.home;
    final devices = {for (final d in home.repo.devices()) d.entityId: d};
    if (!on) {
      final ask = [for (final id in widget.ids) if (devices[id]?.confirmOff ?? false) home.nameOf(devices[id]!)];
      if (ask.isNotEmpty) {
        final ok = await confirmAction(context, title: 'Switch off?', message: 'These ask before switching off: ${ask.join(', ')}.', confirmLabel: 'Switch off');
        if (!ok) return;
      }
    }
    setState(() {
      _busy = true;
      _result = null;
    });
    final r = await home.setMany(widget.ids, on);
    if (!mounted) return;
    final bad = r.values.where((x) => x.outcome == OpOutcome.notConfirmed || x.outcome == OpOutcome.failed).length;
    final skipped = r.values.where((x) => x.outcome == OpOutcome.skipped).length;
    setState(() {
      _busy = false;
      _result = bad == 0 ? '✓ confirmed${skipped > 0 ? ' · $skipped essential left on' : ''}' : '✗ $bad not confirmed';
    });
    Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _result = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.read(servicesProvider).home;
    final known = [for (final id in widget.ids) ?home.entity(id)];
    final on = known.where((e) => e.isOn).length;
    final enabled = home.status.value.connected && !_busy;
    final title = widget.name.isEmpty ? '' : '${widget.name}: ';
    // Wraps on narrow phones instead of overflowing.
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
      Text('$title$on of ${widget.ids.length} on', style: Neon.muted(context, size: 12.5)),
      if (_result != null) Text(_result!, style: TextStyle(fontSize: 12, color: _result!.startsWith('✓') ? AppColors.success : AppColors.danger)),
      if (_busy) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      TextButton(
        onPressed: enabled ? () => _switch(true) : null,
        child: Semantics(label: widget.name.isEmpty ? 'All on' : '${widget.name} on', excludeSemantics: true, child: const Text('On')),
      ),
      TextButton(
        onPressed: enabled ? () => _switch(false) : null,
        child: Semantics(label: widget.name.isEmpty ? 'All off' : '${widget.name} off', excludeSemantics: true, child: const Text('Off')),
      ),
    ]);
  }
}

/// Diagonal hatching for "unavailable / unknown".
class _Hatch extends CustomPainter {
  const _Hatch(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (double x = -size.height; x < size.width; x += 9) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), p);
    }
  }

  @override
  bool shouldRepaint(covariant _Hatch old) => old.color != color;
}

/// A socket or light: green when Home Assistant reports ON, red for OFF,
/// grey hatched when unavailable or unknown. A tap switches it and shows
/// "Switching…" until the device confirmed.
class DeviceTile extends ConsumerWidget {
  const DeviceTile({super.key, required this.device});
  final HomeDevice device;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.read(servicesProvider).home;
    final e = home.entity(device.entityId);
    final op = home.op(device.entityId);
    final connected = home.status.value.connected;
    final noState = e == null || e.noState || !connected;
    final color = noState ? AppColors.neutral : (e.isOn ? AppColors.success : AppColors.danger);
    final stateText = !connected
        ? 'No connection'
        : e == null
            ? 'Not in Home Assistant'
            : e.unavailable
                ? 'Unavailable'
                : e.unknown
                    ? 'Unknown'
                    : e.isOn
                        ? (device.kind == DeviceKind.light && e.brightnessPct != null ? 'ON · ${e.brightnessPct} %' : 'ON')
                        : 'OFF';
    Future<void> toggle() async {
      if (e == null || op?.pending == true || !connected) return;
      final turnOn = !e.isOn;
      if (!turnOn && (device.essential || device.confirmOff)) {
        final ok = await confirmAction(
          context,
          title: 'Switch off ${home.nameOf(device)}?',
          message: device.essential ? 'This device is marked essential.' : 'This device asks before it is switched off.',
          confirmLabel: 'Switch off',
        );
        if (!ok) return;
      }
      await home.setPower(device.entityId, turnOn);
    }

    final theme = Theme.of(context);
    final result = op?.result;
    // One button per device for screen readers: name, real state, and what
    // is going on ("Switching on…", "On (confirmed)").
    final spoken = [
      home.nameOf(device),
      stateText,
      if (device.essential) 'essential',
      if (op != null && op.pending) op.label else if (result != null) result.message,
    ].join(', ');
    return SizedBox(
      width: 156,
      height: 112,
      child: Stack(children: [
        Positioned.fill(
          child: Semantics(
            container: true,
            button: true,
            enabled: !noState,
            label: spoken,
            excludeSemantics: true,
            onTap: noState ? null : toggle,
            child: NeonCard(
              color: color,
              tint: noState ? 0.02 : (e.isOn ? 0.12 : 0.05),
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
              onTap: noState ? null : toggle,
              child: const SizedBox.shrink(),
            ),
          ),
        ),
        if (noState) Positioned.fill(child: IgnorePointer(child: ClipRRect(borderRadius: BorderRadius.circular(10), child: CustomPaint(painter: _Hatch(AppColors.neutral.withValues(alpha: 0.16)))))),
        Positioned.fill(
          child: IgnorePointer(
            // Already part of the button's label.
            child: ExcludeSemantics(
              child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(device.kind == DeviceKind.light ? Icons.lightbulb_outline : Icons.power_outlined, size: 18, color: color),
                  const SizedBox(width: 6),
                  Expanded(child: Text(home.nameOf(device), style: Neon.heading(context, size: 13.5), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (device.essential) Tooltip(message: 'Essential', child: Icon(Icons.shield_outlined, size: 14, color: theme.colorScheme.onSurfaceVariant)),
                ]),
                const Spacer(),
                if (op != null && op.pending)
                  Row(children: [
                    const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6)),
                    const SizedBox(width: 6),
                    Expanded(child: Text(op.label, style: Neon.muted(context, size: 11.5), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ])
                else if (result != null)
                  Text(
                    result.line,
                    style: TextStyle(fontSize: 11.5, color: opColor(result)),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                Text(stateText, style: Neon.value(context, size: 15, color: color)),
              ]),
            ),
            ),
          ),
        ),
        if (device.kind == DeviceKind.light && e != null && !noState && e.dimmable)
          Positioned(
            right: 2,
            bottom: 2,
            child: IconButton(
              tooltip: 'Brightness and colour',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.tune, size: 18),
              onPressed: () => showLightSheet(context, ref, device),
            ),
          ),
      ]),
    );
  }
}

String _since(DateTime? t) {
  if (t == null) return '';
  final now = DateTime.now();
  final sameDay = t.year == now.year && t.month == now.month && t.day == now.day;
  return ' since ${sameDay ? Fmt.clock(t) : Fmt.dateClock('d MMM,', t)}';
}

/// An Echo: online from the network check (Ping), "now playing" from
/// Alexa, and only the buttons Home Assistant says it supports.
class EchoCard extends ConsumerWidget {
  const EchoCard({super.key, required this.device});
  final HomeDevice device;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.read(servicesProvider).home;
    final connected = home.status.value.connected;
    final e = home.entity(device.entityId);
    final ping = device.ping == null ? null : home.entity(device.ping!);
    final op = home.op(device.entityId);
    final bool? online = !connected ? null : (ping != null ? (ping.noState ? null : ping.isOn) : (e == null ? null : !e.unavailable));
    final dotColor = online == null ? AppColors.neutral : (online ? AppColors.success : AppColors.danger);
    final onlineText = !connected
        ? 'No connection to Home Assistant'
        : online == null
            ? 'Online state unknown'
            : online
                ? 'Online${ping == null ? ' (Alexa answers)' : ''}'
                : 'Offline${_since(ping?.lastChanged ?? e?.lastChanged)}';
    final alexa = e == null
        ? 'Not in Home Assistant'
        : e.unavailable
            ? 'Alexa is not answering right now'
            : switch (e.state) { 'playing' => 'Playing', 'paused' => 'Paused', 'idle' => 'Idle', 'off' => 'Off', 'standby' => 'Standby', _ => e.state };
    final pic = e?.entityPicture;
    final base = home.status.value.base;
    final art = pic == null || base == null ? null : (pic.startsWith('http') ? Uri.parse(pic) : base.resolve(pic));
    final media = e != null && (e.mediaTitle != null || e.playing || e.paused);
    bool can(int f) => e != null && !e.unavailable && e.supports(f);
    return NeonCard(
      color: dotColor,
      tint: 0.04,
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.circle, size: 10, color: dotColor),
          const SizedBox(width: 8),
          Expanded(child: Text(home.nameOf(device), style: Neon.heading(context, size: 15))),
          Text(onlineText, style: Neon.muted(context, size: 12)),
        ]),
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 56,
              height: 56,
              child: art == null || !media
                  ? ColoredBox(color: Colors.white10, child: Icon(Icons.music_note, color: Theme.of(context).colorScheme.onSurfaceVariant))
                  : Image.network(
                      art.toString(),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const ColoredBox(color: Colors.white10, child: Icon(Icons.music_note)),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(media ? (e.mediaTitle ?? '(no title)') : 'Nothing playing', style: Neon.heading(context, size: 14), maxLines: 1, overflow: TextOverflow.ellipsis),
              if (media && (e.mediaArtist ?? e.mediaChannel ?? e.source) != null)
                Text((e.mediaArtist ?? e.mediaChannel ?? e.source)!, style: Neon.muted(context, size: 12.5), maxLines: 1, overflow: TextOverflow.ellipsis),
              Text('$alexa · on ${home.nameOf(device)}', style: Neon.muted(context, size: 11.5)),
              if (op != null)
                Text(op.pending ? op.label : op.result!.line, style: TextStyle(fontSize: 11.5, color: op.pending ? AppColors.info : opColor(op.result!))),
            ]),
          ),
        ]),
        if (e != null && !e.unavailable && (can(MediaFeature.pause) || can(MediaFeature.play) || can(MediaFeature.nextTrack) || can(MediaFeature.previousTrack)))
          Row(children: [
            if (can(MediaFeature.previousTrack))
              IconButton(tooltip: 'Previous', icon: const Icon(Icons.skip_previous), onPressed: () => unawaited(home.media(device.entityId, 'previous'))),
            if (can(MediaFeature.pause) || can(MediaFeature.play))
              IconButton(
                tooltip: e.playing ? 'Pause' : 'Play',
                icon: Icon(e.playing ? Icons.pause_circle_outline : Icons.play_circle_outline),
                onPressed: () => unawaited(home.media(device.entityId, e.playing ? 'pause' : 'play')),
              ),
            if (can(MediaFeature.nextTrack)) IconButton(tooltip: 'Next', icon: const Icon(Icons.skip_next), onPressed: () => unawaited(home.media(device.entityId, 'next'))),
            if (can(MediaFeature.volumeSet) && e.volume != null) ...[
              const SizedBox(width: 8),
              const Icon(Icons.volume_down, size: 18),
              Expanded(
                child: _VolumeSlider(value: e.volume!, onDone: (v) => unawaited(home.setVolume(device.entityId, v))),
              ),
            ],
          ]),
      ]),
    );
  }
}

class _VolumeSlider extends StatefulWidget {
  const _VolumeSlider({required this.value, required this.onDone});
  final double value;
  final ValueChanged<double> onDone;
  @override
  State<_VolumeSlider> createState() => _VolumeSliderState();
}

class _VolumeSliderState extends State<_VolumeSlider> {
  double? _drag;
  @override
  Widget build(BuildContext context) => Slider(
        value: (_drag ?? widget.value).clamp(0, 1),
        onChanged: (v) => setState(() => _drag = v),
        onChangeEnd: (v) {
          widget.onDone(v);
          setState(() => _drag = null);
        },
      );
}

/// Apple TV: reachable or not, what plays, quick launch of the apps it
/// reports as installed. An app launch is "sent" (accepted) unless the
/// Apple TV reports the app (it does only when the app plays something).
class AppleTvCard extends ConsumerWidget {
  const AppleTvCard({super.key, required this.device, this.compact = false});
  final HomeDevice device;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.read(servicesProvider).home;
    final connected = home.status.value.connected;
    final e = home.entity(device.entityId);
    final op = home.op(device.entityId);
    final reachable = connected && e != null && !e.unavailable;
    final app = e?.appName ?? e?.source;
    final apps = e?.sourceList ?? const <String>[];
    String? installed(String name) => apps.where((a) => a.toLowerCase() == name.toLowerCase()).firstOrNull;
    final quick = [for (final q in quickApps) ?installed(q)];
    final others = [for (final a in apps) if (!quick.contains(a)) a];
    final color = reachable ? AppColors.success : AppColors.neutral;
    final status = !connected
        ? 'No connection to Home Assistant'
        : e == null
            ? 'Not in Home Assistant'
            : e.unavailable
                ? 'Not reachable'
                // 1.5.1: Home Assistant's app of an Apple TV is the one that
                // last PLAYED something (old on the Home screen, kept in
                // standby), so it is named only while something plays or is
                // paused; asleep wins over it.
                : 'Available · ${HomeService.tvAsleep(e) ? 'asleep' : (app != null && (e.playing || e.paused) ? '$app ${e.playing ? 'playing' : 'paused'}' : 'on')}';
    final busy = op?.pending ?? false;
    // On / off: shown as on only when the Apple TV reported it is awake.
    final awake = e != null && HomeService.tvAwake(e);
    final powerLabel = awake ? 'Turn off the Apple TV' : 'Turn on the Apple TV';
    final onPower = reachable && !busy ? () => unawaited(home.setTvPower(device.entityId, !awake)) : null;
    final power = compact
        ? IconButton.filledTonal(tooltip: powerLabel, onPressed: onPower, icon: Icon(Icons.power_settings_new, size: 20, color: reachable ? (awake ? AppColors.success : null) : null))
        : IconButton(tooltip: powerLabel, onPressed: onPower, icon: Icon(Icons.power_settings_new, color: reachable ? (awake ? AppColors.success : AppColors.neutral) : null));
    final hasRemote = home.remoteFor(device.entityId) != null;
    final bluetooth = home.tvBluetoothPath(device.entityId).isNotEmpty;
    // 1.5.0: the remote, and one tap to the Bluetooth settings (once its way
    // is recorded in the remote).
    final remote = compact
        ? IconButton.filledTonal(tooltip: 'Remote', onPressed: reachable && hasRemote ? () => unawaited(showAppleTvRemote(context, device)) : null, icon: const Icon(Icons.settings_remote_outlined, size: 20))
        : FilledButton.tonalIcon(
            onPressed: reachable && hasRemote ? () => unawaited(showAppleTvRemote(context, device)) : null,
            icon: const Icon(Icons.settings_remote_outlined, size: 18),
            label: const Text('Remote'),
          );
    final bt = !bluetooth
        ? null
        : (compact
            ? IconButton.filledTonal(
                tooltip: 'Bluetooth settings on the Apple TV',
                onPressed: reachable && !busy ? () => unawaited(home.openTvBluetooth(device.entityId)) : null,
                icon: const Icon(Icons.bluetooth, size: 20),
              )
            : FilledButton.tonalIcon(
                onPressed: reachable && !busy ? () => unawaited(home.openTvBluetooth(device.entityId)) : null,
                icon: const Icon(Icons.bluetooth, size: 18),
                label: const Text('Bluetooth'),
              ));
    final buttons = Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (compact) power,
      if (compact) remote,
      if (compact) ?bt,
      for (final q in quick)
        FilledButton.tonalIcon(
          onPressed: reachable && !busy ? () => unawaited(home.launchApp(device.entityId, q)) : null,
          icon: Icon(q == 'YouTube' ? Icons.smart_display_outlined : (q == 'Netflix' ? Icons.movie_outlined : Icons.video_library_outlined), size: 18),
          label: Text(q),
        ),
      if (others.isNotEmpty && !compact)
        PopupMenuButton<String>(
          enabled: reachable && !busy,
          tooltip: 'More apps',
          onSelected: (a) => unawaited(home.launchApp(device.entityId, a)),
          itemBuilder: (_) => [for (final a in others) PopupMenuItem(value: a, child: Text(a))],
          child: const Padding(padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.apps, size: 18), SizedBox(width: 6), Text('More apps')])),
        ),
    ]);
    final feedback = op == null
        ? null
        : Text(op.pending ? op.label : op.result!.line, style: TextStyle(fontSize: 12, color: op.pending ? AppColors.info : opColor(op.result!)));
    final playing = reachable && appleTvHasMedia(e);
    if (compact) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (playing) Padding(padding: const EdgeInsets.only(bottom: 6), child: AppleTvNowPlaying(device: device, compact: true)),
        buttons,
        ?feedback,
      ]);
    }
    return NeonCard(
      color: color,
      tint: 0.04,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.tv, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(home.nameOf(device), style: Neon.heading(context, size: 15))),
          Flexible(child: Text(status, style: Neon.muted(context, size: 12), textAlign: TextAlign.end)),
          power,
        ]),
        if (reachable && awake) ...[const SizedBox(height: 8), AppleTvNowPlaying(device: device)],
        const SizedBox(height: 6),
        if (reachable && apps.isEmpty)
          Text('The Apple TV has not reported its apps yet.', style: Neon.muted(context, size: 12.5))
        else if (reachable && quick.isEmpty)
          Text('None of ${quickApps.join(', ')} is installed (as reported by the Apple TV).', style: Neon.muted(context, size: 12.5)),
        buttons,
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [remote, ?bt]),
        if (feedback != null) ...[const SizedBox(height: 6), feedback],
      ]),
    );
  }
}
