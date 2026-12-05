import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/secret_store.dart';
import '../../services/home/home_models.dart';
import '../../services/home/home_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'home_screen.dart' show quickApps;
import 'light_sheet.dart';
import 'scene_sheet.dart';
import 'scene_triggers.dart';

/// Home Assistant connection, the devices shown, groups and scenes.
class HomeSettingsScreen extends ConsumerStatefulWidget {
  const HomeSettingsScreen({super.key});

  @override
  ConsumerState<HomeSettingsScreen> createState() => _HomeSettingsScreenState();
}

class _HomeSettingsScreenState extends ConsumerState<HomeSettingsScreen> {
  late final TextEditingController _home;
  late final TextEditingController _tail;
  final _token = TextEditingController();
  List<HomeTest>? _tests;
  bool _busy = false;
  bool _hasToken = false;

  @override
  void initState() {
    super.initState();
    final h = ref.read(servicesProvider).home;
    _home = TextEditingController(text: h.homeUrl);
    _tail = TextEditingController(text: h.tailscaleUrl);
    unawaited(h.hasToken().then((v) {
      if (mounted) setState(() => _hasToken = v);
    }));
  }

  @override
  void dispose() {
    _home.dispose();
    _tail.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    final h = ref.read(servicesProvider).home;
    var token = _token.text.trim();
    if (token.isEmpty && _hasToken) token = await ref.read(servicesProvider).secrets.read(SecretKeys.homeAssistantToken) ?? '';
    if (token.isEmpty) {
      if (mounted) showSnack(context, 'Paste the token first.', error: true);
      return;
    }
    setState(() {
      _busy = true;
      _tests = null;
    });
    final r = await h.test(home: _home.text, tailscale: _tail.text, token: token);
    if (mounted) {
      setState(() {
        _busy = false;
        _tests = r;
      });
    }
  }

  Future<void> _save() async {
    final h = ref.read(servicesProvider).home;
    if (_home.text.trim().isNotEmpty && HomeService.parseAddress(_home.text) == null || _tail.text.trim().isNotEmpty && HomeService.parseAddress(_tail.text) == null) {
      showSnack(context, 'An address is not valid. Use for example 192.168.1.20:8123.', error: true);
      return;
    }
    setState(() => _busy = true);
    await h.configure(home: _home.text, tailscale: _tail.text, token: _token.text.trim().isEmpty ? null : _token.text);
    final has = await h.hasToken();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hasToken = has;
      _token.clear();
    });
    final st = h.status.value;
    showSnack(context, st.connected ? 'Connected: ${st.label}' : '${st.label}. ${st.error ?? ''}', error: !st.connected);
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    final home = services.home;
    final devices = ref.watch(homeDevicesProvider).value ?? home.repo.devices();
    final groups = ref.watch(homeGroupsProvider).value ?? const <HomeGroup>[];
    final scenes = ref.watch(scenesProvider).value ?? const <Scene>[];
    return ListenableBuilder(
      listenable: Listenable.merge([home.status, home.tick]),
      builder: (context, _) {
        final st = home.status.value;
        return PageScaffold(
          scrollUnderBar: true,
          bell: false,
          title: 'Home settings',
          subtitle: st.label,
          body: ListView(
            padding: pagePadding(context),
            children: [
              NeonCard(
                title: 'Home Assistant',
                icon: Icons.home_outlined,
                color: st.connected ? AppColors.success : Theme.of(context).colorScheme.primary,
                subtitle: 'Runs on C1. HomeOps tries both addresses and uses the one that answers. Never open Home Assistant to the internet.',
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  TextField(controller: _home, decoration: const InputDecoration(labelText: 'Address on the home Wi-Fi', hintText: '192.168.1.20:8123')),
                  const SizedBox(height: 10),
                  TextField(controller: _tail, decoration: const InputDecoration(labelText: 'Tailscale address', hintText: '100.x.y.z:8123 or c1.your-tailnet.ts.net:8123')),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _token,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: _hasToken ? 'Token (saved – paste a new one to replace it)' : 'Long-lived token of the user "homeops"',
                      helperText: 'Kept in this device\'s secure storage and sent to your other devices only inside the encrypted sync.',
                      helperMaxLines: 2,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    FilledButton.icon(onPressed: _busy ? null : _save, icon: const Icon(Icons.save_outlined, size: 18), label: const Text('Save and connect')),
                    OutlinedButton.icon(onPressed: _busy ? null : _test, icon: const Icon(Icons.network_check, size: 18), label: const Text('Test')),
                    if (_hasToken)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () async {
                                final ok = await confirmAction(context, title: 'Remove the token?', message: 'HomeOps on this device stops showing Home Assistant.', confirmLabel: 'Remove', destructive: true);
                                if (!ok) return;
                                await home.forgetToken();
                                if (mounted) setState(() => _hasToken = false);
                              },
                        child: const Text('Remove token'),
                      ),
                    if (_busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
                  ]),
                  if (_tests != null) ...[
                    const SizedBox(height: 10),
                    if (_tests!.isEmpty) const Text('Enter at least one address.'),
                    for (final t in _tests!)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Icon(t.ok ? Icons.check_circle : Icons.error_outline, size: 18, color: t.ok ? AppColors.success : AppColors.danger),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(t.ok
                                ? '${t.via}: Home Assistant ${t.version ?? ''}, user "${t.user}"${t.admin ? ' (administrator – a non-admin user is safer)' : ''}, ${t.entities} entities'
                                : '${t.via} (${t.address}): ${t.message}'),
                          ),
                        ]),
                      ),
                  ],
                  if (st.error != null && !st.connected) ...[const SizedBox(height: 8), Text(st.error!, style: const TextStyle(color: AppColors.danger))],
                ]),
              ),
              const SizedBox(height: 16),
              NeonCard(
                title: 'Devices',
                icon: Icons.devices_other,
                color: AppColors.teal,
                subtitle: 'Shown on the Home page. Essential devices are never switched off by scenes, groups or "All off".',
                actions: [
                  TextButton.icon(
                    onPressed: st.connected ? () => _addDevices(context) : null,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add'),
                  ),
                ],
                child: Column(children: [
                  if (devices.isEmpty) Text(st.connected ? 'No devices yet. Press "Add".' : 'Connect Home Assistant to choose devices.', style: Neon.muted(context, size: 13)),
                  for (final d in devices)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(_kindIcon(d.kind), color: d.hidden ? AppColors.neutral : AppColors.teal),
                      title: Text(home.nameOf(d)),
                      subtitle: Text([
                        d.kind.label,
                        d.entityId,
                        if (d.essential) 'essential',
                        if (d.confirmOff) 'asks before off',
                        if (d.ping != null) 'network check ${d.ping}',
                        if (d.hidden) 'hidden',
                      ].join(' · ')),
                      trailing: const Icon(Icons.edit_outlined, size: 18),
                      onTap: () => _editDevice(context, d),
                    ),
                ]),
              ),
              const SizedBox(height: 16),
              NeonCard(
                title: 'Groups',
                icon: Icons.workspaces_outline,
                color: Theme.of(context).colorScheme.primary,
                subtitle: 'Switch several devices at once ("2 of 4 on").',
                actions: [
                  TextButton.icon(onPressed: devices.isEmpty ? null : () => _editGroup(context, null), icon: const Icon(Icons.add, size: 18), label: const Text('Group')),
                ],
                child: Column(children: [
                  if (groups.isEmpty) Text('No groups yet.', style: Neon.muted(context, size: 13)),
                  for (final g in groups)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(g.name),
                      subtitle: Text(g.entities.map((id) {
                        final d = devices.where((x) => x.entityId == id).firstOrNull;
                        return d == null ? id : home.nameOf(d);
                      }).join(', ')),
                      trailing: const Icon(Icons.edit_outlined, size: 18),
                      onTap: () => _editGroup(context, g),
                    ),
                ]),
              ),
              const SizedBox(height: 16),
              NeonCard(
                title: 'Scenes',
                icon: Icons.auto_awesome_outlined,
                color: AppColors.violet,
                subtitle: 'Each step shows waiting / confirmed / not confirmed while it runs; Undo for 30 seconds.',
                actions: [
                  TextButton.icon(
                    onPressed: () async {
                      final name = await promptText(context, title: 'New scene', label: 'Name');
                      if (name == null || name.trim().isEmpty || !context.mounted) return;
                      final s = home.repo.newScene(name.trim());
                      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SceneEditorScreen(sceneId: s.id)));
                    },
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Scene'),
                  ),
                ],
                child: Column(children: [
                  for (final s in scenes)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(sceneIcon(s.icon), color: sceneColor(s.icon)),
                      title: Text(s.name),
                      subtitle: Text('${s.steps.length} steps${s.confirm ? ' · asks first' : ''}${s.enabled ? '' : ' · off'}'),
                      trailing: const Icon(Icons.edit_outlined, size: 18),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SceneEditorScreen(sceneId: s.id))),
                    ),
                ]),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _addDevices(BuildContext context) async {
    final home = ref.read(servicesProvider).home;
    final have = {for (final d in home.repo.devices()) d.entityId};
    final candidates = [
      for (final e in home.entities)
        if (const {'switch', 'light', 'media_player'}.contains(e.domain) && !have.contains(e.entityId)) e,
    ];
    final picked = <String>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Add devices'),
          content: SizedBox(
            width: 460,
            height: 420,
            child: candidates.isEmpty
                ? const Text('Home Assistant has no other switches, lights or media players.')
                : ListView(children: [
                    for (final e in candidates)
                      CheckboxListTile(
                        value: picked.contains(e.entityId),
                        onChanged: (v) => setState(() => v == true ? picked.add(e.entityId) : picked.remove(e.entityId)),
                        title: Text(e.name),
                        subtitle: Text('${HomeDevice.guessKind(e.entityId, e.attributes).label} · ${e.entityId} · ${e.state}'),
                        dense: true,
                      ),
                  ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    var order = home.repo.nextDeviceOrder();
    for (final id in picked) {
      final e = home.entity(id);
      home.repo.saveDevice(HomeDevice(entityId: id, kind: HomeDevice.guessKind(id, e?.attributes ?? const {}), sortOrder: order++));
    }
  }

  Future<void> _editDevice(BuildContext context, HomeDevice d) async {
    final home = ref.read(servicesProvider).home;
    final name = TextEditingController(text: d.name);
    var kind = d.kind;
    var essential = d.essential;
    var confirmOff = d.confirmOff;
    var hidden = d.hidden;
    String? ping = d.ping;
    final pings = [for (final e in home.entities) if (e.domain == 'binary_sensor') e];
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(home.nameOf(d)),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: name, decoration: InputDecoration(labelText: 'Name in HomeOps', hintText: home.entity(d.entityId)?.name ?? d.entityId)),
                const SizedBox(height: 10),
                DropdownButtonFormField<DeviceKind>(
                  initialValue: kind,
                  decoration: const InputDecoration(labelText: 'Kind'),
                  items: [for (final k in DeviceKind.values) DropdownMenuItem(value: k, child: Text(k.label))],
                  onChanged: (k) => setState(() => kind = k ?? kind),
                ),
                if (kind.switchable) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: essential,
                    onChanged: (v) => setState(() => essential = v),
                    title: const Text('Essential'),
                    subtitle: const Text('Never switched off by scenes, groups or "All off"; asks before you switch it off.'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: confirmOff,
                    onChanged: (v) => setState(() => confirmOff = v),
                    title: const Text('Ask before switching off'),
                  ),
                ],
                if (kind == DeviceKind.echo || kind == DeviceKind.media)
                  DropdownButtonFormField<String>(
                    initialValue: pings.any((e) => e.entityId == ping) ? ping : '',
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Network check (Home Assistant Ping sensor)'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('None')),
                      for (final e in pings) DropdownMenuItem(value: e.entityId, child: Text('${e.name} (${e.entityId})', overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => setState(() => ping = v == null || v.isEmpty ? null : v),
                  ),
                SwitchListTile(contentPadding: EdgeInsets.zero, value: hidden, onChanged: (v) => setState(() => hidden = v), title: const Text('Hide on the Home page')),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop('remove'), child: const Text('Remove', style: TextStyle(color: AppColors.danger))),
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop('save'), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (result == 'remove') {
      home.repo.removeDevice(d.entityId);
    } else if (result == 'save') {
      final extra = {...d.extra}..remove('ping');
      if (ping != null) extra['ping'] = ping;
      home.repo.saveDevice(d.copyWith(name: name.text.trim(), kind: kind, essential: essential, confirmOff: confirmOff, hidden: hidden, extra: extra));
    }
    name.dispose();
  }

  Future<void> _editGroup(BuildContext context, HomeGroup? g) async {
    final home = ref.read(servicesProvider).home;
    final devices = [for (final d in home.repo.devices()) if (d.kind.switchable) d];
    final name = TextEditingController(text: g?.name ?? '');
    final members = {...?g?.entities};
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(g == null ? 'New group' : 'Group'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
                for (final d in devices)
                  CheckboxListTile(
                    dense: true,
                    value: members.contains(d.entityId),
                    onChanged: (v) => setState(() => v == true ? members.add(d.entityId) : members.remove(d.entityId)),
                    title: Text(home.nameOf(d)),
                  ),
              ]),
            ),
          ),
          actions: [
            if (g != null) TextButton(onPressed: () => Navigator.of(ctx).pop('remove'), child: const Text('Remove', style: TextStyle(color: AppColors.danger))),
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop('save'), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (result == 'remove' && g != null) home.repo.removeGroup(g.id);
    if (result == 'save' && name.text.trim().isNotEmpty) home.repo.saveGroup(id: g?.id, name: name.text.trim(), entities: [for (final d in devices) if (members.contains(d.entityId)) d.entityId]);
    name.dispose();
  }
}

IconData _kindIcon(DeviceKind k) => switch (k) {
      DeviceKind.socket => Icons.power_outlined,
      DeviceKind.light => Icons.lightbulb_outline,
      DeviceKind.echo => Icons.speaker_outlined,
      DeviceKind.appletv => Icons.tv,
      DeviceKind.media => Icons.speaker_group_outlined,
      DeviceKind.other => Icons.toggle_on_outlined,
    };

/// Changes a scene: name, ask first, and its steps.
class SceneEditorScreen extends ConsumerWidget {
  const SceneEditorScreen({super.key, required this.sceneId});
  final String sceneId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final repo = services.homeRepo;
    ref.watch(scenesProvider);
    final scene = repo.scene(sceneId);
    if (scene == null) return const PageScaffold(title: 'Scene', bell: false, body: EmptyState(icon: Icons.auto_awesome_outlined, title: 'Scene not found'));
    void save(Scene s) => repo.saveScene(s);
    return PageScaffold(
      scrollUnderBar: true,
      bell: false,
      title: scene.name,
      subtitle: 'Scene',
      actions: [
        IconButton(
          tooltip: 'Run now',
          icon: const Icon(Icons.play_arrow),
          onPressed: () => runScene(context, ref, scene),
        ),
        PopupMenuButton<String>(
          onSelected: (v) async {
            if (v == 'rename') {
              final n = await promptText(context, title: 'Rename', initial: scene.name);
              if (n != null && n.trim().isNotEmpty) save(scene.copyWith(name: n.trim()));
            } else if (v == 'delete') {
              final ok = await confirmAction(context, title: 'Delete ${scene.name}?', message: 'The scene is removed on all your devices.', confirmLabel: 'Delete', destructive: true);
              if (ok) {
                repo.removeScene(scene.id);
                if (context.mounted) Navigator.of(context).pop();
              }
            }
          },
          itemBuilder: (_) => const [PopupMenuItem(value: 'rename', child: Text('Rename')), PopupMenuItem(value: 'delete', child: Text('Delete'))],
        ),
      ],
      body: ListView(
        padding: pagePadding(context),
        children: [
          SwitchListTile(value: scene.confirm, onChanged: (v) => save(scene.copyWith(confirm: v)), title: const Text('Ask before running'), subtitle: const Text('Lists what it will do first.')),
          SwitchListTile(value: scene.enabled, onChanged: (v) => save(scene.copyWith(enabled: v)), title: const Text('Show on the Home page')),
          const SizedBox(height: 8),
          SceneTriggersSection(scene: scene),
          const SizedBox(height: 8),
          SectionHeader(title: 'Steps', actions: [
            PopupMenuButton<StepAction>(
              tooltip: 'Add a step',
              onSelected: (a) async {
                final s = await editStep(context, ref, SceneStep(action: a, target: a == StepAction.app ? 'kind:appletv' : (a == StepAction.media ? 'kind:echo' : ''), on: a == StepAction.power ? false : (a == StepAction.light ? true : null), level: a == StepAction.light ? 80 : null, night: a == StepAction.mode ? true : null, page: a == StepAction.page ? 'status' : null, seconds: a == StepAction.wait ? 2 : null, cmd: a == StepAction.media ? 'pause' : null, app: a == StepAction.app ? 'Neptune' : null));
                if (s != null) save(scene.copyWith(steps: [...scene.steps, s]));
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: StepAction.power, child: Text('Switch devices on or off')),
                PopupMenuItem(value: StepAction.light, child: Text('Light: brightness and colour')),
                PopupMenuItem(value: StepAction.app, child: Text('Open an app on the Apple TV')),
                PopupMenuItem(value: StepAction.media, child: Text('Pause or play an Echo')),
                PopupMenuItem(value: StepAction.mode, child: Text('HomeOps colour mode')),
                PopupMenuItem(value: StepAction.page, child: Text('Show a page')),
                PopupMenuItem(value: StepAction.wait, child: Text('Wait')),
              ],
              child: const Padding(padding: EdgeInsets.all(8), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.add, size: 18), SizedBox(width: 4), Text('Step')])),
            ),
          ]),
          for (var i = 0; i < scene.steps.length; i++)
            Card(
              child: ListTile(
                leading: CircleAvatar(radius: 13, child: Text('${i + 1}', style: const TextStyle(fontSize: 12))),
                title: Text(_stepText(scene.steps[i], services.home)),
                subtitle: _stepNote(scene.steps[i]),
                onTap: () async {
                  final s = await editStep(context, ref, scene.steps[i]);
                  if (s != null) save(scene.copyWith(steps: [...scene.steps]..[i] = s));
                },
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (i > 0)
                    IconButton(
                      tooltip: 'Move up',
                      icon: const Icon(Icons.arrow_upward, size: 18),
                      onPressed: () {
                        final l = [...scene.steps];
                        final x = l.removeAt(i);
                        l.insert(i - 1, x);
                        save(scene.copyWith(steps: l));
                      },
                    ),
                  IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline, size: 18), onPressed: () => save(scene.copyWith(steps: [...scene.steps]..removeAt(i)))),
                ]),
              ),
            ),
        ],
      ),
    );
  }

  static String _stepText(SceneStep s, HomeService home) {
    String target(String t) {
      if (t.isEmpty) return s.label ?? '(choose a device)';
      if (t == 'all') return 'all devices';
      if (t.startsWith('kind:')) return 'all ${DeviceKind.parse(t.substring(5)).label.toLowerCase()}s';
      final d = home.repo.device(t);
      return d == null ? t : home.nameOf(d);
    }

    return switch (s.action) {
      StepAction.power => '${s.on == false ? 'Switch off' : 'Switch on'} ${target(s.target)}',
      StepAction.light => s.on == false ? 'Switch off ${target(s.target)}' : '${target(s.target)}: ${s.level ?? 100} %${s.color == null ? '' : ', ${LightColor.label(s.color).toLowerCase()}'}',
      StepAction.app => 'Open ${s.app ?? '?'} on ${target(s.target)}',
      StepAction.media => '${s.cmd == 'play' ? 'Play' : 'Pause'} ${target(s.target)}',
      StepAction.mode => s.night == true ? 'Red night mode' : 'Full colour',
      StepAction.page => const {'morning': 'Show the morning view', 'night_clock': 'Show the night clock', 'appletv': 'Show the Apple TV', 'status': 'Show the status page'}[s.page] ?? 'Show ${s.page}',
      StepAction.wait => 'Wait ${s.seconds ?? 2} s',
    };
  }

  static Widget? _stepNote(SceneStep s) {
    if (s.needsTarget && s.target.isEmpty) return const Text('Not set up yet: tap to choose the device', style: TextStyle(color: AppColors.warning));
    return null;
  }
}

/// Edits one step; null when cancelled.
Future<SceneStep?> editStep(BuildContext context, WidgetRef ref, SceneStep step) async {
  final home = ref.read(servicesProvider).home;
  final devices = home.repo.devices();
  var s = step;
  var colourRound = 0;
  final targets = <(String, String)>[
    if (s.action == StepAction.power || s.action == StepAction.light) ...[
      if (s.action == StepAction.power) ('all', 'All devices (not essential ones when switching off)'),
      ('kind:socket', 'All sockets'),
      ('kind:light', 'All lights'),
      if (s.action == StepAction.power && devices.any((d) => d.kind == DeviceKind.appletv)) ('kind:appletv', 'Every Apple TV'),
      for (final d in devices)
        if (d.kind.switchable || (s.action == StepAction.power && d.kind == DeviceKind.appletv)) (d.entityId, home.nameOf(d)),
    ],
    if (s.action == StepAction.app) ...[('kind:appletv', 'Every Apple TV'), for (final d in devices) if (d.kind == DeviceKind.appletv) (d.entityId, home.nameOf(d))],
    if (s.action == StepAction.media) ...[('kind:echo', 'Every Echo'), for (final d in devices) if (d.kind == DeviceKind.echo || d.kind == DeviceKind.media) (d.entityId, home.nameOf(d))],
  ];
  final tvs = [for (final d in devices) if (d.kind == DeviceKind.appletv) ?home.entity(d.entityId)];
  final appNames = <String>{...quickApps, for (final e in tvs) ...e.sourceList};
  final appCtl = TextEditingController(text: s.app ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('Step'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (s.needsTarget)
                DropdownButtonFormField<String>(
                  initialValue: targets.any((t) => t.$1 == s.target) ? s.target : null,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: s.label ?? 'Device'),
                  items: [for (final t in targets) DropdownMenuItem(value: t.$1, child: Text(t.$2, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => s = s.copyWith(target: v ?? '')),
                ),
              if (s.action == StepAction.power || s.action == StepAction.light)
                SwitchListTile(contentPadding: EdgeInsets.zero, value: s.on ?? true, onChanged: (v) => setState(() => s = s.copyWith(on: v)), title: Text((s.on ?? true) ? 'On' : 'Off')),
              if (s.action == StepAction.light && s.on != false) ...[
                Row(children: [
                  const Text('Brightness'),
                  Expanded(child: Slider(value: (s.level ?? 80).toDouble(), min: 1, max: 100, divisions: 99, onChanged: (v) => setState(() => s = s.copyWith(level: v.round())))),
                  Text('${s.level ?? 80} %'),
                ]),
                Builder(builder: (_) {
                  // Keep, the whites, the colours, your own colours, and the
                  // step's colour if it is none of those.
                  final options = <(String, String)>[
                    ('', 'Keep the colour'),
                    for (final w in LightColor.whites) (w.spec, w.name),
                    for (final c in LightColor.colours) (c.spec, c.name),
                    for (final c in home.customColors) (c, 'Mine: ${LightColor.label(c)}'),
                  ];
                  final current = s.color ?? '';
                  if (!options.any((o) => o.$1 == current)) options.insert(1, (current, LightColor.label(current)));
                  final seen = <String>{};
                  return DropdownButtonFormField<String>(
                    // A new field after "Other colour…", so it shows the
                    // chosen colour (or the old one when cancelled).
                    key: ValueKey('colour-$colourRound'),
                    initialValue: current,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Colour'),
                    items: [
                      for (final o in options)
                        if (seen.add(o.$1))
                          DropdownMenuItem(
                            value: o.$1,
                            child: Row(children: [
                              if (o.$1.isEmpty)
                                const Icon(Icons.block, size: 18)
                              else
                                Container(width: 18, height: 18, decoration: BoxDecoration(color: lightSpecColor(o.$1), shape: BoxShape.circle)),
                              const SizedBox(width: 10),
                              Expanded(child: Text(o.$2, overflow: TextOverflow.ellipsis)),
                            ]),
                          ),
                      const DropdownMenuItem(value: '+', child: Row(children: [Icon(Icons.add, size: 18), SizedBox(width: 10), Text('Other colour…')])),
                    ],
                    onChanged: (v) async {
                      var c = v;
                      if (c == '+') {
                        c = await pickLightColor(ctx, initial: s.color);
                        colourRound++;
                        if (c == null) {
                          setState(() {});
                          return;
                        }
                        home.saveCustomColor(c);
                      }
                      setState(() => s = SceneStep(action: s.action, target: s.target, on: s.on, level: s.level, color: c == null || c.isEmpty ? null : c, label: s.label));
                    },
                  );
                }),
              ],
              if (s.action == StepAction.app)
                Autocomplete<String>(
                  initialValue: TextEditingValue(text: appCtl.text),
                  optionsBuilder: (v) => appNames.where((a) => a.toLowerCase().contains(v.text.toLowerCase())),
                  onSelected: (v) => appCtl.text = v,
                  fieldViewBuilder: (c, ctl, focus, submit) => TextField(
                    controller: ctl,
                    focusNode: focus,
                    decoration: const InputDecoration(labelText: 'App (as the Apple TV names it)'),
                    onChanged: (v) => appCtl.text = v,
                  ),
                ),
              if (s.action == StepAction.media)
                DropdownButtonFormField<String>(
                  initialValue: s.cmd ?? 'pause',
                  decoration: const InputDecoration(labelText: 'Do'),
                  items: const [DropdownMenuItem(value: 'pause', child: Text('Pause')), DropdownMenuItem(value: 'play', child: Text('Play'))],
                  onChanged: (v) => setState(() => s = SceneStep(action: s.action, target: s.target, cmd: v)),
                ),
              if (s.action == StepAction.mode)
                DropdownButtonFormField<bool>(
                  initialValue: s.night ?? true,
                  decoration: const InputDecoration(labelText: 'Colour mode'),
                  items: const [DropdownMenuItem(value: true, child: Text('Red night mode')), DropdownMenuItem(value: false, child: Text('Full colour'))],
                  onChanged: (v) => setState(() => s = SceneStep(action: StepAction.mode, night: v)),
                ),
              if (s.action == StepAction.page)
                DropdownButtonFormField<String>(
                  initialValue: s.page ?? 'status',
                  decoration: const InputDecoration(labelText: 'Page'),
                  items: const [
                    DropdownMenuItem(value: 'morning', child: Text('Morning view')),
                    DropdownMenuItem(value: 'night_clock', child: Text('Night clock')),
                    DropdownMenuItem(value: 'appletv', child: Text('Apple TV (Home page)')),
                    DropdownMenuItem(value: 'status', child: Text('Status of servers and devices')),
                  ],
                  onChanged: (v) => setState(() => s = SceneStep(action: StepAction.page, page: v)),
                ),
              if (s.action == StepAction.wait)
                Row(children: [
                  const Text('Seconds'),
                  Expanded(child: Slider(value: (s.seconds ?? 2).toDouble(), min: 1, max: 30, divisions: 29, onChanged: (v) => setState(() => s = SceneStep(action: StepAction.wait, seconds: v.round())))),
                  Text('${s.seconds ?? 2} s'),
                ]),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('OK')),
        ],
      ),
    ),
  );
  final app = appCtl.text.trim();
  appCtl.dispose();
  if (ok != true) return null;
  if (s.action == StepAction.app) s = s.copyWith(app: app.isEmpty ? 'Neptune' : app);
  return s;
}
