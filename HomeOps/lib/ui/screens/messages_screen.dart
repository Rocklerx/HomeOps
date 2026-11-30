import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/companion/companion_models.dart';
import '../../services/companion/notifier.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'scene_sheet.dart';
import 'scene_triggers.dart';
import 'server_detail_screen.dart' show ServerTab;

IconData messageIcon(RuleKind k) => switch (k) {
      RuleKind.scheduled => Icons.wb_twilight,
      RuleKind.medicine => Icons.medication_outlined,
      RuleKind.breaks => Icons.self_improvement,
      RuleKind.tasks => Icons.checklist,
      RuleKind.event => Icons.event,
      RuleKind.rain => Icons.umbrella,
      RuleKind.serverOffline => Icons.cloud_off,
      RuleKind.backup => Icons.backup_outlined,
      RuleKind.disk => Icons.usb,
    };

Color messageColor(AppMessage m) => m.important ? Neon.thermal : (m.kind == RuleKind.rain ? Neon.network : Neon.cyan);

String stateLabel(AppMessage m) => switch (m.state) {
      MessageState.active => 'Waiting',
      MessageState.snoozed => 'Snoozed until ${DateFormat.Hm().format(m.snoozeUntil ?? m.dueAt)}',
      MessageState.done => 'Done ${DateFormat.Hm().format(m.stateAt ?? m.dueAt)}',
      MessageState.skipped => 'Skipped',
      MessageState.dismissed => 'Seen',
      MessageState.resolved => (m.action['why'] as String?) ?? 'No longer needed',
    };

/// The bell in the top bar: how many messages wait for an answer.
class MessagesBell extends ConsumerWidget {
  const MessagesBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final companion = ref.watch(servicesProvider).companion;
    return ValueListenableBuilder<List<AppMessage>>(
      valueListenable: companion.open,
      builder: (context, open, _) {
        final n = open.where((m) => m.state == MessageState.active).length;
        final tip = n == 0 ? 'Messages' : '$n message${n == 1 ? '' : 's'} waiting';
        return IconButton(
          tooltip: tip,
          onPressed: () {
            final shell = ShellController.maybeOf(context);
            if (shell != null) {
              shell.select(AppSection.messages);
            } else {
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MessagesScreen()));
            }
          },
          // Screen readers say "1 message waiting", not just the badge's "1".
          icon: Semantics(
            label: tip,
            excludeSemantics: true,
            child: Badge(
              isLabelVisible: n > 0,
              label: Text('$n'),
              backgroundColor: open.any((m) => m.important && m.state == MessageState.active) ? AppColors.danger : AppColors.primary,
              child: Icon(n > 0 ? Icons.notifications_active_outlined : Icons.notifications_none),
            ),
          ),
        );
      },
    );
  }
}

/// Messages: what needs you, what is coming today, history.
class MessagesScreen extends ConsumerStatefulWidget {
  const MessagesScreen({super.key});

  @override
  ConsumerState<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends ConsumerState<MessagesScreen> {
  RuleKind? _filter;

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    ref.watch(liveTickProvider);
    final companion = services.companion;
    return ValueListenableBuilder<List<AppMessage>>(
      valueListenable: companion.open,
      builder: (context, open, _) {
        final upcoming = companion.upcomingToday();
        final history = services.companionRepo
            .history(since: DateTime.now().subtract(const Duration(days: 90)))
            .where((m) => !m.state.open && (_filter == null || m.kind == _filter))
            .toList();
        return PageScaffold(
          scrollUnderBar: true,
          bell: false,
          title: 'Messages',
          subtitle: 'Reminders and what HomeOps noticed',
          actions: [
            TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MessageRulesScreen())),
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('Rules'),
            ),
          ],
          body: ListView(
            padding: pagePadding(context),
            children: [
              SectionHeader(title: 'Needs you', icon: Icons.notifications_active_outlined, subtitle: open.isEmpty ? 'Nothing waiting' : null),
              for (final m in open) Padding(padding: const EdgeInsets.only(bottom: 8), child: MessageCard(message: m)),
              const SizedBox(height: 8),
              SectionHeader(title: 'Upcoming today', icon: Icons.schedule, subtitle: upcoming.isEmpty ? 'Nothing more today' : null),
              for (final p in upcoming.take(20))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(messageIcon(p.rule.kind), color: p.important ? Neon.thermal : Neon.cyan),
                  title: Text(p.title),
                  subtitle: p.body.isEmpty ? null : Text(p.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: Text(DateFormat.Hm().format(p.dueAt), style: Neon.value(context, size: 14, weight: FontWeight.w600)),
                ),
              const SizedBox(height: 8),
              SectionHeader(title: 'History', icon: Icons.history, subtitle: 'Last 90 days'),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ChoiceChip(label: const Text('All'), selected: _filter == null, onSelected: (_) => setState(() => _filter = null)),
                  for (final k in RuleKind.values)
                    ChoiceChip(label: Text(k.label), selected: _filter == k, onSelected: (_) => setState(() => _filter = k)),
                ],
              ),
              const SizedBox(height: 6),
              if (history.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('No messages yet.', style: Neon.muted(context, size: 13))),
              for (final m in history.take(300))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(messageIcon(m.kind), size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  title: Text(m.title),
                  subtitle: Text([DateFormat('EEE d MMM, HH:mm').format(m.dueAt), stateLabel(m), if (m.body.isNotEmpty) m.body].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// One waiting message with its answers.
class MessageCard extends ConsumerWidget {
  const MessageCard({super.key, required this.message, this.compact = false});
  final AppMessage message;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.read(servicesProvider);
    final m = message;
    final c = messageColor(m);
    Future<void> snooze() async {
      final minutes = await showMenu<int>(
        context: context,
        position: const RelativeRect.fromLTRB(200, 200, 200, 200),
        items: const [
          PopupMenuItem(value: 10, child: Text('10 minutes')),
          PopupMenuItem(value: 30, child: Text('30 minutes')),
          PopupMenuItem(value: 60, child: Text('1 hour')),
        ],
      );
      if (minutes != null) await services.companion.answer(m.id, NoteActions.snooze, snooze: Duration(minutes: minutes));
    }

    final open = m.action['open'];
    final scene = m.action['scene'];
    return NeonCard(
      color: c,
      tint: 0.05,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(messageIcon(m.kind), color: c),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.title, style: Neon.heading(context, size: 15)),
                    if (m.body.isNotEmpty) Text(m.body, style: Neon.muted(context, size: 13), maxLines: compact ? 2 : 4, overflow: TextOverflow.ellipsis),
                    Text('${DateFormat.Hm().format(m.dueAt)} · ${stateLabel(m)}', style: Neon.muted(context, size: 11.5)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              FilledButton.tonal(onPressed: () => services.companion.answer(m.id, NoteActions.done), child: const Text('Done')),
              OutlinedButton(onPressed: snooze, child: const Text('Snooze')),
              TextButton(
                onPressed: () => m.important ? services.companion.answer(m.id, NoteActions.skip) : services.companion.dismiss(m.id),
                child: Text(m.important ? 'Skip' : 'Dismiss'),
              ),
              if (scene is String && services.homeRepo.scene(scene) != null)
                TextButton.icon(
                  onPressed: () {
                    final s = services.homeRepo.scene(scene);
                    if (s != null) unawaited(runScene(context, ref, s));
                  },
                  icon: Icon(sceneIcon(services.homeRepo.scene(scene)!.icon), size: 16),
                  label: Text(services.homeRepo.scene(scene)!.name),
                ),
              if (open == 'weather' || open == 'medicines' || open == 'today' || open == 'overview' || m.action['server'] is String)
                TextButton.icon(
                  onPressed: () {
                    final shell = ShellController.maybeOf(context);
                    if (shell == null) return;
                    final server = m.action['server'];
                    if (open == 'weather') {
                      shell.select(AppSection.weather);
                    } else if (server is String) {
                      shell.openServer(server, tab: open == 'backups' ? ServerTab.backups : ServerTab.overview);
                    } else {
                      shell.select(AppSection.overview);
                    }
                  },
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Open'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Rules, quiet hours and notifications of this device.
class MessageRulesScreen extends ConsumerWidget {
  const MessageRulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final rules = ref.watch(reminderRulesProvider).value ?? services.companionRepo.rules();
    ref.watch(sharedSettingsProvider);
    final settings = ref.watch(settingsProvider);
    final quiet = services.shared.quietHours;
    Future<String?> pickTime(String current) async {
      final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: int.parse(current.substring(0, 2)), minute: int.parse(current.substring(3, 5))),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
      );
      return t == null ? null : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    }

    return PageScaffold(
      scrollUnderBar: true,
      bell: false,
      title: 'Message rules',
      subtitle: 'Same on all your devices (synced)',
      actions: [
        FilledButton.icon(
          onPressed: () => showRuleEditor(context, ref, null),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Message'),
        ),
      ],
      body: ListView(
        padding: pagePadding(context),
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SectionHeader(title: 'Quiet hours', icon: Icons.bedtime_outlined),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('From ${quiet.start} to ${quiet.end}'),
                  subtitle: const Text('Messages wait until the end. Important ones too, unless their rule says otherwise.'),
                  value: quiet.enabled,
                  onChanged: (v) => services.shared.quietHours = QuietHours(enabled: v, start: quiet.start, end: quiet.end),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () async {
                        final t = await pickTime(quiet.start);
                        if (t != null) services.shared.quietHours = QuietHours(enabled: quiet.enabled, start: t, end: quiet.end);
                      },
                      child: Text('Start ${quiet.start}'),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        final t = await pickTime(quiet.end);
                        if (t != null) services.shared.quietHours = QuietHours(enabled: quiet.enabled, start: quiet.start, end: t);
                      },
                      child: Text('End ${quiet.end}'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('Snooze for', style: Theme.of(context).textTheme.titleSmall),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final m in [5, 10, 15, 30, 60])
                      ChoiceChip(label: Text('$m min'), selected: services.shared.snoozeMinutes == m, onSelected: (_) => services.shared.snoozeMinutes = m),
                  ],
                ),
                const SizedBox(height: 12),
                Text('Notifications on this device', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'auto', label: Text('Automatic')),
                    ButtonSegment(value: 'on', label: Text('On')),
                    ButtonSegment(value: 'off', label: Text('Off')),
                  ],
                  selected: {settings.notifyHere},
                  onSelectionChanged: (v) async {
                    ref.read(settingsProvider.notifier).save(settings.copyWith(notifyHere: v.first));
                    if (v.first != 'off') await services.companion.notifier.requestPermission();
                    await services.companion.run();
                  },
                ),
                const SizedBox(height: 4),
                Text(
                  'Automatic: phones ring, tablets and computers only show messages in HomeOps. '
                  'This device ${services.ringsHere ? 'rings' : 'stays quiet'}.',
                  style: Neon.muted(context, size: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          for (final r in rules)
            Builder(builder: (context) {
              // A scene time (1.4.0) names its scene; one at sunrise / sunset
              // is changed in the scene's own editor.
              final sceneId = r.kind == RuleKind.scheduled ? r.paramText('scene', '') : '';
              final scene = sceneId.isEmpty ? null : services.homeRepo.scene(sceneId);
              final sun = r.paramText('sun', '').isNotEmpty;
              return Card(
                child: ListTile(
                  leading: Icon(messageIcon(r.kind), color: r.important ? Neon.thermal : Neon.cyan),
                  title: Text(r.title),
                  subtitle: Text([
                    ruleSummary(r),
                    if (scene != null) r.paramFlag('auto', false) && !scene.confirm ? 'runs ${scene.name}' : 'offers ${scene.name}',
                  ].join(' · ')),
                  trailing: Switch(value: r.enabled, onChanged: (v) => services.companionRepo.upsertRule(r.copyWith(enabled: v))),
                  onTap: () => scene != null && sun ? editSceneTrigger(context, ref, scene, r) : showRuleEditor(context, ref, r),
                ),
              );
            }),
        ],
      ),
    );
  }
}

const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String ruleSummary(ReminderRule r) {
  final days = r.days.length == 7 ? 'every day' : (r.days.toSet().containsAll([1, 2, 3, 4, 5]) && r.days.length == 5 ? 'weekdays' : r.days.map((d) => _dayNames[d - 1]).join(' '));
  final what = switch (r.kind) {
    RuleKind.scheduled when r.paramText('sun', '').isNotEmpty => sceneTriggerWhen(r),
    RuleKind.scheduled || RuleKind.tasks => '${r.times.join(', ')} · $days',
    RuleKind.medicine => '${r.times.join(', ')} · ${r.paramText('slot', 'morning')} dose · ${r.important ? 'repeats every ${r.param('repeat', 15)} min' : 'once'}',
    RuleKind.breaks => 'every ${r.param('every', 120)} min, ${r.paramText('from', '10:00')}–${r.paramText('to', '18:00')} · $days',
    RuleKind.event => '${r.param('before', 15)} min before each event',
    RuleKind.rain => 'chance ${r.param('chance', 60)} % within ${r.param('within', 60)} min',
    RuleKind.serverOffline => 'after ${r.param('after', 10)} min offline',
    RuleKind.backup => 'failed or overdue backup jobs',
    RuleKind.disk => 'not connected, or ${r.param('full', 90)} % full',
  };
  return '${r.kind.label} · $what${r.important ? ' · important' : ''}';
}

/// Edits [rule] (or a new "message at set times" when null).
Future<void> showRuleEditor(BuildContext context, WidgetRef ref, ReminderRule? rule) {
  return showDialog<void>(context: context, builder: (_) => _RuleEditor(rule: rule, ref: ref));
}

class _RuleEditor extends StatefulWidget {
  const _RuleEditor({required this.rule, required this.ref});
  final ReminderRule? rule;
  final WidgetRef ref;

  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final _title = TextEditingController(text: widget.rule?.title ?? '');
  late final _body = TextEditingController(text: widget.rule?.body ?? '');
  late List<String> _times = [...?widget.rule?.times];
  late final Set<int> _days = {...widget.rule?.days ?? const [1, 2, 3, 4, 5, 6, 7]};
  late bool _important = widget.rule?.important ?? false;
  late final Map<String, Object?> _params = {...?widget.rule?.params};

  RuleKind get _kind => widget.rule?.kind ?? RuleKind.scheduled;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _addTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 9, minute: 0),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null) return;
    final s = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() => _times = {..._times, s}.toList()..sort());
  }

  Widget _number(String key, String label, int def, {int min = 1, int max = 1440}) {
    final v = _params[key] is num ? (_params[key]! as num).toInt() : def;
    return Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(onPressed: v > min ? () => setState(() => _params[key] = (v - (v > 30 ? 5 : 1)).clamp(min, max)) : null, icon: const Icon(Icons.remove)),
        SizedBox(width: 48, child: Text('$v', textAlign: TextAlign.center)),
        IconButton(onPressed: v < max ? () => setState(() => _params[key] = (v + (v >= 30 ? 5 : 1)).clamp(min, max)) : null, icon: const Icon(Icons.add)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final services = widget.ref.read(servicesProvider);
    final usesTimes = const {RuleKind.scheduled, RuleKind.medicine, RuleKind.tasks}.contains(_kind);
    final usesDays = const {RuleKind.scheduled, RuleKind.medicine, RuleKind.tasks, RuleKind.breaks}.contains(_kind);
    return AlertDialog(
      title: Text(widget.rule == null ? 'New message' : _kind.label),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(controller: _title, decoration: const InputDecoration(labelText: 'Title'), maxLength: 80),
              if (_kind == RuleKind.scheduled) TextField(controller: _body, decoration: const InputDecoration(labelText: 'Text (empty = automatic)'), maxLength: 200),
              if (usesTimes) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final t in _times) InputChip(label: Text(t), onDeleted: () => setState(() => _times.remove(t))),
                    ActionChip(avatar: const Icon(Icons.add, size: 16), label: const Text('Time'), onPressed: _addTime),
                  ],
                ),
              ],
              if (usesDays) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  children: [
                    for (var d = 1; d <= 7; d++)
                      FilterChip(
                        label: Text(_dayNames[d - 1]),
                        selected: _days.contains(d),
                        onSelected: (v) => setState(() => v ? _days.add(d) : _days.remove(d)),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              if (_kind == RuleKind.medicine && _important) _number('repeat', 'Ring again every (minutes)', 15, min: 5, max: 120),
              if (_kind == RuleKind.breaks) ...[
                _number('every', 'Every (minutes)', 120, min: 15, max: 480),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final k in ['from', 'to'])
                      OutlinedButton(
                        onPressed: () async {
                          final cur = _params[k] is String ? _params[k]! as String : (k == 'from' ? '10:00' : '18:00');
                          final t = await showTimePicker(
                            context: context,
                            initialTime: TimeOfDay(hour: int.parse(cur.substring(0, 2)), minute: int.parse(cur.substring(3, 5))),
                            builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: child!),
                          );
                          if (t != null) setState(() => _params[k] = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
                        },
                        child: Text('${k == 'from' ? 'From' : 'Until'} ${_params[k] ?? (k == 'from' ? '10:00' : '18:00')}'),
                      ),
                  ],
                ),
              ],
              if (_kind == RuleKind.event) _number('before', 'Minutes before the event', 15, max: 240),
              if (_kind == RuleKind.rain) ...[
                _number('chance', 'Rain chance at least (%)', 60, min: 10, max: 100),
                _number('within', 'Within the next (minutes)', 60, min: 15, max: 120),
              ],
              if (_kind == RuleKind.serverOffline) _number('after', 'Offline for at least (minutes)', 10, max: 240),
              if (_kind == RuleKind.disk) _number('full', 'Warn when full (%)', 90, min: 50, max: 99),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Important'),
                subtitle: const Text('Stays until Done or Skip'),
                value: _important,
                onChanged: (v) => setState(() => _important = v),
              ),
              if (_important)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('May ring during quiet hours'),
                  value: _params['quiet'] == true,
                  onChanged: (v) => setState(() => _params['quiet'] = v),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.rule != null)
          TextButton(
            onPressed: () {
              services.companionRepo.deleteRule(widget.rule!.id);
              Navigator.of(context).pop();
            },
            child: const Text('Delete', style: TextStyle(color: AppColors.danger)),
          ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final title = _title.text.trim();
            if (title.isEmpty || (usesTimes && _times.isEmpty) || (usesDays && _days.isEmpty)) {
              showSnack(context, 'Give it a title${usesTimes ? ', a time' : ''}${usesDays ? ' and a day' : ''}.', error: true);
              return;
            }
            final now = DateTime.now();
            final r = widget.rule?.copyWith(title: title, body: _body.text.trim(), times: _times, days: _days.toList()..sort(), important: _important, params: _params) ??
                ReminderRule(
                  id: 'custom.${now.microsecondsSinceEpoch}',
                  kind: RuleKind.scheduled,
                  title: title,
                  body: _body.text.trim(),
                  times: _times,
                  days: _days.toList()..sort(),
                  important: _important,
                  params: _params,
                  sortOrder: 1000,
                  createdAt: now,
                  updatedAt: now,
                );
            services.companionRepo.upsertRule(r);
            Navigator.of(context).pop();
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
