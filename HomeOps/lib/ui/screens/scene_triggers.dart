import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/companion/companion_models.dart';
import '../../services/home/home_models.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../../core/formatters.dart';

/// When a scene runs (1.4.0, owner: "need a easy way to customize scenes
/// (time, or any other ways to trigger it)"): at a time or at sunrise /
/// sunset, on chosen days. At that time HomeOps either reminds you with a
/// Run button, or runs the scene by itself (only scenes that do not ask
/// first; HomeOps must be open on a device). A scene time is a message rule
/// that names the scene, so it is synced and also listed under Messages →
/// Rules (the old "Good morning" / "Good night" messages are such rules).

const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

bool isSceneTrigger(ReminderRule r, String sceneId) => r.kind == RuleKind.scheduled && r.paramText('scene', '') == sceneId;

String _days(List<int> days) {
  final s = days.toSet();
  if (s.length == 7) return 'every day';
  if (s.length == 5 && s.containsAll(const [1, 2, 3, 4, 5])) return 'weekdays';
  if (s.length == 2 && s.containsAll(const [6, 7])) return 'weekends';
  return (days.toList()..sort()).map((d) => _dayNames[d - 1]).join(' ');
}

/// "At 22:30, every day" / "15 min before sunset, weekdays".
String sceneTriggerWhen(ReminderRule r) {
  final sun = r.paramText('sun', '');
  String at;
  if (sun.isEmpty) {
    at = 'At ${r.times.map(Fmt.clockText).join(', ')}';
  } else {
    final o = r.param('offset', 0);
    at = o == 0 ? 'At $sun' : '${o.abs()} min ${o < 0 ? 'before' : 'after'} $sun';
  }
  return '$at, ${_days(r.days)}';
}

String sceneTriggerDoes(ReminderRule r, Scene scene) =>
    r.paramFlag('auto', false) && !scene.confirm ? 'Runs by itself (shows what it did, with Undo)' : 'Reminds you, with a Run button';

/// The "When it runs" part of the scene editor.
class SceneTriggersSection extends ConsumerWidget {
  const SceneTriggersSection({super.key, required this.scene});
  final Scene scene;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final rules = (ref.watch(reminderRulesProvider).value ?? services.companionRepo.rules()).where((r) => isSceneTrigger(r, scene.id)).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader(title: 'When it runs', icon: Icons.schedule, actions: [
        TextButton.icon(onPressed: () => editSceneTrigger(context, ref, scene, null), icon: const Icon(Icons.add, size: 18), label: const Text('Time')),
      ]),
      if (rules.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text('Only when you tap it. Add a time (or sunrise / sunset) to have it offered or run then.', style: Neon.muted(context, size: 13)),
        ),
      for (final r in rules)
        Card(
          child: ListTile(
            leading: Icon(r.paramText('sun', '') == 'sunrise' ? Icons.wb_twilight : (r.paramText('sun', '') == 'sunset' ? Icons.nights_stay_outlined : Icons.schedule), color: r.enabled ? Neon.cyan : AppColors.neutral),
            title: Text(sceneTriggerWhen(r)),
            subtitle: Text(sceneTriggerDoes(r, scene)),
            trailing: Switch(value: r.enabled, onChanged: (v) => services.companionRepo.upsertRule(r.copyWith(enabled: v))),
            onTap: () => editSceneTrigger(context, ref, scene, r),
          ),
        ),
      if (scene.confirm && rules.any((r) => r.paramFlag('auto', false)))
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text('This scene asks before it runs, so at that time HomeOps asks you; it never runs it by itself.', style: Neon.muted(context, size: 12.5)),
        ),
    ]);
  }
}

/// Adds or changes a time of [scene] ([rule] null = new).
Future<void> editSceneTrigger(BuildContext context, WidgetRef ref, Scene scene, ReminderRule? rule) {
  final services = ref.read(servicesProvider);
  var sun = rule?.paramText('sun', '') ?? '';
  var offset = rule?.param('offset', 0) ?? 0;
  var time = (rule?.times.isNotEmpty ?? false) ? rule!.times.first : (scene.icon == 'night' ? '22:30' : (scene.icon == 'morning' ? '07:00' : '19:00'));
  final days = {...rule?.days ?? const [1, 2, 3, 4, 5, 6, 7]};
  var auto = rule?.paramFlag('auto', false) ?? false;
  final hasPlace = services.weather.main != null;
  return showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        Future<void> pickTime() async {
          final t = await showTimePicker(
            context: ctx,
            initialTime: TimeOfDay(hour: int.parse(time.substring(0, 2)), minute: int.parse(time.substring(3, 5))),
            builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: Fmt.use24h), child: child!),
          );
          if (t != null) setState(() => time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
        }

        void preset(List<int> d) => setState(() => days
          ..clear()
          ..addAll(d));
        final offsetText = offset == 0 ? 'At $sun' : '${offset.abs()} min ${offset < 0 ? 'before' : 'after'} $sun';
        return AlertDialog(
          title: Text('When to run ${scene.name}'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: '', label: Text('Time'), icon: Icon(Icons.schedule)),
                    ButtonSegment(value: 'sunrise', label: Text('Sunrise'), icon: Icon(Icons.wb_twilight)),
                    ButtonSegment(value: 'sunset', label: Text('Sunset'), icon: Icon(Icons.nights_stay_outlined)),
                  ],
                  selected: {sun},
                  onSelectionChanged: (v) => setState(() => sun = v.first),
                ),
                const SizedBox(height: 12),
                if (sun.isEmpty)
                  OutlinedButton.icon(onPressed: pickTime, icon: const Icon(Icons.access_time), label: Text('At ${Fmt.clockText(time)}', style: const TextStyle(fontSize: 16)))
                else ...[
                  Text(offsetText, style: Neon.heading(ctx, size: 14)),
                  Slider(value: offset.toDouble(), min: -120, max: 120, divisions: 48, label: offsetText, onChanged: (v) => setState(() => offset = v.round())),
                  Text(
                    hasPlace ? 'Uses the $sun time of your main weather place, which changes through the year.' : 'Add a weather place first (Weather → Places): the $sun time comes from there.',
                    style: TextStyle(fontSize: 12.5, color: hasPlace ? Theme.of(ctx).colorScheme.onSurfaceVariant : AppColors.warning),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  ChoiceChip(label: const Text('Every day'), selected: days.length == 7, onSelected: (_) => preset(const [1, 2, 3, 4, 5, 6, 7])),
                  ChoiceChip(label: const Text('Weekdays'), selected: _days(days.toList()) == 'weekdays', onSelected: (_) => preset(const [1, 2, 3, 4, 5])),
                  ChoiceChip(label: const Text('Weekends'), selected: _days(days.toList()) == 'weekends', onSelected: (_) => preset(const [6, 7])),
                ]),
                const SizedBox(height: 6),
                Wrap(spacing: 4, children: [
                  for (var d = 1; d <= 7; d++)
                    FilterChip(
                      label: Text(_dayLetters[d - 1]),
                      tooltip: _dayNames[d - 1],
                      showCheckmark: false,
                      selected: days.contains(d),
                      onSelected: (v) => setState(() => v ? days.add(d) : days.remove(d)),
                    ),
                ]),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Run it by itself'),
                  subtitle: Text(scene.confirm
                      ? 'This scene asks before it runs, so HomeOps asks you at that time.'
                      : (auto
                          ? 'At that time HomeOps runs it and shows what it did, with Undo. HomeOps must be open on one of your devices.'
                          : 'Off: HomeOps reminds you at that time, with a Run button.')),
                  value: auto && !scene.confirm,
                  onChanged: scene.confirm ? null : (v) => setState(() => auto = v),
                ),
              ]),
            ),
          ),
          actions: [
            if (rule != null)
              TextButton(
                onPressed: () {
                  services.companionRepo.deleteRule(rule.id);
                  Navigator.of(ctx).pop();
                },
                child: const Text('Delete', style: TextStyle(color: AppColors.danger)),
              ),
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (days.isEmpty) {
                  showSnack(ctx, 'Choose at least one day.', error: true);
                  return;
                }
                final params = <String, Object?>{
                  ...?rule?.params,
                  'scene': scene.id,
                  'auto': auto && !scene.confirm,
                };
                if (sun.isEmpty) {
                  params.remove('sun');
                  params.remove('offset');
                } else {
                  params['sun'] = sun;
                  params['offset'] = offset;
                }
                final now = DateTime.now();
                final sorted = days.toList()..sort();
                final r = rule?.copyWith(times: sun.isEmpty ? [time] : const [], days: sorted, params: params) ??
                    ReminderRule(
                      id: 'scene.${now.microsecondsSinceEpoch}',
                      kind: RuleKind.scheduled,
                      title: scene.name,
                      times: sun.isEmpty ? [time] : const [],
                      days: sorted,
                      params: params,
                      sortOrder: 900,
                      createdAt: now,
                      updatedAt: now,
                    );
                services.companionRepo.upsertRule(r);
                Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    ),
  );
}
