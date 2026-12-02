import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/companion_repository.dart' show SharedSettings;
import '../../data/medication_repository.dart';
import '../../services/companion/companion_models.dart' show ReminderRule, RuleKind;
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import '../../core/formatters.dart';

const _medColor = Neon.disk;

IconData slotIcon(DoseSlot s) => s == DoseSlot.morning ? Icons.wb_sunny_outlined : Icons.nights_stay_outlined;

void _openHistory(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MedicationHistoryScreen()));
void _openManage(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MedicationManageScreen()));

/// From when "Today" shows the doses of [slot] (`HH:mm`, synced).
String doseShowFrom(SharedSettings shared, DoseSlot slot) {
  final v = shared.get(doseShowKey(slot));
  return v != null && ReminderRule.isTime(v) ? v : doseShowFromDefaults[slot]!;
}

/// Shared setting with the show time of [slot]'s doses.
String doseShowKey(DoseSlot slot) => 'medicine.showFrom.${slot.name}';

/// The medicine log in one row (1.5.0: small, and part of the "Today" card):
/// a chip for each dose, morning first. Tap one to log it now, tap again to
/// undo. The calendar button opens the history, where earlier days can be
/// filled in or changed. Only a record: no advice.
///
/// 1.6.0 (owner): only the doses that are due show: a slot's doses from its
/// show time (morning 6 AM, night 7 PM by default) until they are logged; a
/// logged dose stays [doseLoggedShowFor] (to see it and undo it), then it
/// disappears. The medicine day ends at 2:00 AM. With nothing due the row
/// is not shown at all (the history is in More → Medicines).
class MedicineRow extends ConsumerStatefulWidget {
  const MedicineRow({super.key});

  @override
  ConsumerState<MedicineRow> createState() => _MedicineRowState();
}

class _MedicineRowState extends ConsumerState<MedicineRow> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Rebuilds at [at]: a logged dose leaves, a slot's time comes, the day ends.
  void _wakeAt(DateTime? at) {
    _timer?.cancel();
    _timer = null;
    if (at == null) return;
    final d = at.difference(DateTime.now());
    _timer = Timer(d.isNegative ? Duration.zero : d + const Duration(milliseconds: 50), () {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final meds = (ref.watch(medicationsProvider).value ?? const <Medication>[]).where((m) => m.active).toList();
    ref.watch(medicationLogTickProvider);
    ref.watch(sharedSettingsProvider);
    final services = ref.read(servicesProvider);
    final repo = services.medications;
    final now = DateTime.now();
    final today = MedicationRepository.doseDay(now);
    final dayDate = MedicationRepository.doseDate(now);
    final taken = repo.day(today);
    if (meds.isEmpty) {
      _wakeAt(null);
      return Row(children: [
        const Icon(Icons.medication_outlined, size: 18, color: _medColor),
        const SizedBox(width: 8),
        Expanded(child: Text('Medicine log: keep a record of the medicines you take.', style: Neon.muted(context, size: 13))),
        TextButton(onPressed: () => _openManage(context), child: const Text('Add')),
      ]);
    }
    final showFrom = {for (final s in DoseSlot.values) s: doseShowFrom(services.shared, s)};
    final shown = dosesShownAt(meds, taken, day: today, dayDate: dayDate, now: now, showFrom: showFrom);
    _wakeAt(nextDoseChange(meds, taken, day: today, dayDate: dayDate, now: now, showFrom: showFrom));
    if (shown.isEmpty) return const SizedBox.shrink();
    final doses = [
      for (final slot in DoseSlot.values)
        for (final m in meds)
          if (m.slots.contains(slot)) (m, slot),
    ];
    final done = doses.where((d) => taken.containsKey(DoseEntry.entryId(d.$1.id, today, d.$2))).length;
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Tooltip(message: 'Medicine log', child: Icon(Icons.medication_outlined, size: 18, color: done == doses.length ? _medColor : Neon.load)),
      const SizedBox(width: 8),
      Expanded(
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          for (final (m, slot) in shown)
            _DoseChip(
              medication: m,
              slot: slot,
              entry: taken[DoseEntry.entryId(m.id, today, slot)],
              onTap: () {
                if (taken.containsKey(DoseEntry.entryId(m.id, today, slot))) {
                  repo.unlogDose(m.id, slot, today);
                } else {
                  repo.logDose(m.id, slot, day: today);
                }
              },
            ),
        ]),
      ),
      const SizedBox(width: 4),
      Text('$done/${doses.length}', style: Neon.muted(context, size: 12)),
      IconButton(
        tooltip: 'Medicine history',
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.calendar_month_outlined, size: 18),
        onPressed: () => _openHistory(context),
      ),
    ]);
  }
}

/// The medicine log as a card of its own: only when the "Today" card is
/// turned off (otherwise it is part of it).
class MedicationCard extends ConsumerWidget {
  const MedicationCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return NeonCard(
      color: _medColor,
      tint: 0.05,
      padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      child: const MedicineRow(),
    );
  }
}

class _DoseChip extends StatelessWidget {
  const _DoseChip({required this.medication, required this.slot, required this.entry, required this.onTap});
  final Medication medication;
  final DoseSlot slot;
  final DoseEntry? entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final done = entry != null;
    final c = done ? _medColor : Theme.of(context).colorScheme.onSurfaceVariant;
    final what = '${medication.title}, ${slot.label.toLowerCase()}';
    // Its own semantics node: screen readers (and UI tests) see one button per
    // dose instead of the whole card as a single button.
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: '$what, ${done ? 'taken at ${Fmt.clock(entry!.takenAt)}' : 'not logged yet'}',
      child: Tooltip(
        message: done ? '$what: taken at ${Fmt.clock(entry!.takenAt)}. Tap to undo.' : '$what: tap when taken',
        excludeFromSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: done ? _medColor.withValues(alpha: 0.16) : Colors.transparent,
              border: Border.all(color: c.withValues(alpha: done ? 0.9 : 0.45)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(done ? Icons.check_circle : slotIcon(slot), size: 14, color: done ? _medColor : Neon.load),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    medication.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, color: done ? null : c),
                  ),
                ),
                if (done) ...[
                  const SizedBox(width: 4),
                  Text(Fmt.clock(entry!.takenAt), style: Neon.muted(context, size: 11)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The usual time of a dose: the medicine reminder's time for that slot,
/// else 9:00 AM / 9:00 PM.
DateTime usualDoseTime(List<ReminderRule> rules, DoseSlot slot, DateTime day) {
  final r = rules.where((r) => r.kind == RuleKind.medicine && r.paramText('slot', 'morning') == slot.name && r.times.isNotEmpty).firstOrNull;
  final t = (r?.times.first ?? (slot == DoseSlot.morning ? '09:00' : '21:00')).split(':');
  return DateTime(day.year, day.month, day.day, int.tryParse(t.first) ?? 9, int.tryParse(t.length > 1 ? t[1] : '0') ?? 0);
}

/// Fill in or change one day of the log (1.5.0): tick what was taken, and
/// set the time it was taken.
Future<void> showDoseDayEditor(BuildContext context, DateTime day) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _DoseDayEditor(day: DateTime(day.year, day.month, day.day)),
    );

class _DoseDayEditor extends ConsumerWidget {
  const _DoseDayEditor({required this.day});
  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.read(servicesProvider);
    final all = ref.watch(medicationsProvider).value ?? const <Medication>[];
    ref.watch(medicationLogTickProvider);
    final repo = services.medications;
    final id = MedicationRepository.dayOf(day);
    final taken = repo.day(id);
    final now = DateTime.now();
    // 1.6.0: the medicine day starts at 2:00 AM.
    final isToday = MedicationRepository.doseDay(now) == id;
    // Paused medicines only where that day has a dose of them.
    final meds = [for (final m in all) if (m.active || taken.values.any((e) => e.medicationId == m.id)) m];

    Future<void> setTime(Medication m, DoseSlot slot, DoseEntry e) async {
      final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(e.takenAt),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: Fmt.use24h), child: child!),
      );
      if (t == null) return;
      // A time before 2:00 AM is the night after (a late night dose).
      final after = t.hour < MedicationRepository.dayStartHour ? 1 : 0;
      repo.logDose(m.id, slot, at: DateTime(day.year, day.month, day.day + after, t.hour, t.minute), day: id);
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(isToday ? 'Today' : DateFormat('EEEE d MMMM y').format(day), style: Neon.heading(context, size: 17)),
          Text('Tick what was taken. Tap a time to change it.', style: Neon.muted(context, size: 12.5)),
          const SizedBox(height: 8),
          if (meds.isEmpty) Text('No medicines yet.', style: Neon.muted(context)),
          for (final slot in DoseSlot.values)
            if (meds.any((m) => m.slots.contains(slot) || taken.containsKey(DoseEntry.entryId(m.id, id, slot)))) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 2),
                child: Row(children: [
                  Icon(slotIcon(slot), size: 16, color: Neon.load),
                  const SizedBox(width: 6),
                  Text(slot.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                ]),
              ),
              for (final m in meds.where((m) => m.slots.contains(slot) || taken.containsKey(DoseEntry.entryId(m.id, id, slot))))
                Builder(builder: (context) {
                  final e = taken[DoseEntry.entryId(m.id, id, slot)];
                  return Row(children: [
                    Checkbox(
                      value: e != null,
                      onChanged: (v) {
                        if (v == true) {
                          repo.logDose(m.id, slot, at: isToday ? now : usualDoseTime(services.companionRepo.rules(), slot, day), day: id);
                        } else {
                          repo.unlogDose(m.id, slot, id);
                        }
                      },
                    ),
                    Expanded(child: Text(m.title, semanticsLabel: '${m.title}, ${slot.label.toLowerCase()}')),
                    if (e != null)
                      TextButton(
                        onPressed: () => setTime(m, slot, e),
                        child: Text(Fmt.clock(e.takenAt), semanticsLabel: 'Taken at ${Fmt.clock(e.takenAt)}, change'),
                      ),
                  ]);
                }),
            ],
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done'))),
        ]),
      ),
    );
  }
}

/// The last 30 days: what was logged when.
class MedicationHistoryScreen extends ConsumerWidget {
  const MedicationHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meds = ref.watch(medicationsProvider).value ?? const <Medication>[];
    ref.watch(medicationLogTickProvider);
    final repo = ref.read(servicesProvider).medications;
    final now = DateTime.now();
    // 1.6.0: medicine days (they start at 2:00 AM).
    final today = MedicationRepository.doseDate(now);
    final days = [for (var i = 0; i < 30; i++) DateTime(today.year, today.month, today.day - i)];
    final from = MedicationRepository.dayOf(days.last);
    final to = MedicationRepository.dayOf(days.first);
    final entries = {for (final e in repo.entries(fromDay: from, toDay: to)) e.id: e};
    final byId = {for (final m in meds) m.id: m};

    // Per medicine: logged doses / expected doses since it was added (max 30 days).
    final stats = <(Medication, int, int)>[];
    for (final m in meds.where((m) => m.slots.isNotEmpty)) {
      var expected = 0, logged = 0;
      for (final d in days) {
        if (d.isBefore(DateTime(m.createdAt.year, m.createdAt.month, m.createdAt.day))) continue;
        final day = MedicationRepository.dayOf(d);
        for (final s in m.slots) {
          expected++;
          if (entries.containsKey(DoseEntry.entryId(m.id, day, s))) logged++;
        }
      }
      stats.add((m, logged, expected));
    }

    return PageScaffold(
      scrollUnderBar: true,
      title: 'Medicine history',
      subtitle: 'Last 30 days · tap a day to fill it in or change it',
      actions: [
        if (meds.isNotEmpty)
          TextButton.icon(
            onPressed: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: DateTime(now.year, now.month, now.day - 1),
                firstDate: DateTime(now.year - 2, now.month, now.day),
                lastDate: now,
                helpText: 'Which day?',
              );
              if (d != null && context.mounted) await showDoseDayEditor(context, d);
            },
            icon: const Icon(Icons.edit_calendar_outlined, size: 18),
            label: const Text('Another day'),
          ),
        IconButton(tooltip: 'Medicines', icon: const Icon(Icons.edit_note), onPressed: () => _openManage(context)),
      ],
      body: ListView(
        padding: pagePadding(context),
        children: [
          if (meds.isEmpty)
            const EmptyState(icon: Icons.medication_outlined, title: 'No medicines yet', message: 'Add your medicines on the start page.')
          else ...[
            NeonCard(
              title: 'Logged doses',
              icon: Icons.insights,
              color: _medColor,
              tint: 0.04,
              titleSize: 15,
              child: Column(
                children: [
                  for (final (m, logged, expected) in stats)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: UsageBar(
                        percent: expected == 0 ? null : logged * 100 / expected,
                        label: m.title,
                        trailing: '$logged of $expected logged',
                        color: _medColor,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            NeonCard(
              title: 'Day by day',
              icon: Icons.calendar_month_outlined,
              color: Neon.cyan,
              tint: 0.02,
              titleSize: 15,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final d in days)
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => showDoseDayEditor(context, d),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 96,
                              child: Text(DateFormat('EEE d MMM').format(d), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                            ),
                            Expanded(
                              child: Wrap(
                                spacing: 10,
                                runSpacing: 4,
                                children: [
                                  for (final s in DoseSlot.values)
                                    for (final m in meds.where((m) => m.slots.contains(s)))
                                      _HistoryMark(
                                        text: '${s.label} · ${m.name}',
                                        entry: entries[DoseEntry.entryId(m.id, MedicationRepository.dayOf(d), s)],
                                        known: byId.containsKey(m.id),
                                      ),
                                ],
                              ),
                            ),
                            Icon(Icons.edit_outlined, size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HistoryMark extends StatelessWidget {
  const _HistoryMark({required this.text, required this.entry, required this.known});
  final String text;
  final DoseEntry? entry;
  final bool known;

  @override
  Widget build(BuildContext context) {
    final done = entry != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(done ? Icons.check_circle : Icons.remove_circle_outline, size: 14, color: done ? _medColor : Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(width: 4),
        Text(
          done ? '$text ${Fmt.clock(entry!.takenAt)}' : '$text: not logged',
          style: TextStyle(fontSize: 12, color: done ? null : Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// When the doses show on the start page (1.6.0, synced): from the time of
/// each slot until they are logged; the day ends at 2:00 AM.
class _ShowTimesCard extends ConsumerWidget {
  const _ShowTimesCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(sharedSettingsProvider);
    final shared = ref.read(servicesProvider).shared;
    Future<void> pick(DoseSlot slot) async {
      final now = doseShowTime(DateTime(2000), doseShowFrom(shared, slot));
      final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: now.hour, minute: now.minute),
        helpText: '${slot.label} doses show from',
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: Fmt.use24h), child: child!),
      );
      if (t == null) return;
      shared.set(doseShowKey(slot), '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
    }

    return NeonCard(
      color: _medColor,
      tint: 0.03,
      title: 'On the start page',
      icon: Icons.schedule,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          'A dose shows in "Today" from this time until you log it; a few seconds after logging it goes. '
          'The medicine day ends at 2:00 AM, so a late night dose still counts for the evening before.',
          style: Neon.muted(context, size: 12.5),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final slot in DoseSlot.values)
            OutlinedButton.icon(
              onPressed: () => pick(slot),
              icon: Icon(slotIcon(slot), size: 16),
              label: Text('${slot.label} from ${Fmt.clockText(doseShowFrom(shared, slot))}'),
            ),
        ]),
      ]),
    );
  }
}

/// Add, change and remove medicines.
class MedicationManageScreen extends ConsumerWidget {
  const MedicationManageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meds = ref.watch(medicationsProvider).value ?? const <Medication>[];
    final repo = ref.read(servicesProvider).medications;
    return PageScaffold(
      scrollUnderBar: true,
      title: 'Medicines',
      subtitle: 'What you log on the start page',
      actions: [
        FilledButton.icon(
          onPressed: () => _edit(context, repo, null),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add'),
        ),
      ],
      body: ListView(
        padding: pagePadding(context),
        children: [
          Text(
            'HomeOps only records what you log. It does not remind you and gives no medical advice. '
            'The list and the log stay on your devices (and in your encrypted Google sync, if you use it).',
            style: Neon.muted(context),
          ),
          const SizedBox(height: 12),
          const _ShowTimesCard(),
          const SizedBox(height: 12),
          if (meds.isEmpty)
            const EmptyState(icon: Icons.medication_outlined, title: 'No medicines yet', message: 'Tap Add to start.')
          else
            for (final m in meds)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: NeonCard(
                  color: m.active ? _medColor : Neon.cyan,
                  tint: 0.03,
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(m.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text(
                              [m.slots.map((s) => s.label).join(' and '), if (!m.active) 'paused'].where((s) => s.isNotEmpty).join(' · '),
                              style: Neon.muted(context),
                            ),
                          ],
                        ),
                      ),
                      IconButton(tooltip: 'Change', icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(context, repo, m)),
                      IconButton(
                        tooltip: 'Remove',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          final ok = await confirmAction(
                            context,
                            title: 'Remove ${m.name}?',
                            message: 'Its log is removed too.',
                            confirmLabel: 'Remove',
                            destructive: true,
                          );
                          if (ok) repo.delete(m.id);
                        },
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  static Future<void> _edit(BuildContext context, MedicationRepository repo, Medication? m) async {
    final name = TextEditingController(text: m?.name ?? '');
    final dose = TextEditingController(text: m?.dose ?? '');
    final slots = <DoseSlot>{...?m?.slots};
    if (m == null) slots.add(DoseSlot.morning);
    var active = m?.active ?? true;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(m == null ? 'Add a medicine' : 'Change ${m.name}'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: name,
                  autofocus: m == null,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                const SizedBox(height: 10),
                TextField(controller: dose, decoration: const InputDecoration(labelText: 'Dose (optional)', hintText: 'for example 1 tablet')),
                const SizedBox(height: 10),
                for (final s in DoseSlot.values)
                  CheckboxListTile(
                    value: slots.contains(s),
                    title: Text(s.label),
                    contentPadding: EdgeInsets.zero,
                    onChanged: (v) => setState(() => v == true ? slots.add(s) : slots.remove(s)),
                  ),
                if (m != null)
                  SwitchListTile(
                    value: active,
                    title: const Text('Show on the start page'),
                    contentPadding: EdgeInsets.zero,
                    onChanged: (v) => setState(() => active = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            FilledButton(
              onPressed: name.text.trim().isEmpty || slots.isEmpty ? null : () => Navigator.of(ctx).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    final ordered = [for (final s in DoseSlot.values) if (slots.contains(s)) s];
    if (m == null) {
      repo.create(name: name.text, dose: dose.text, slots: ordered);
    } else {
      repo.upsert(m.copyWith(name: name.text.trim(), dose: dose.text.trim(), slots: ordered, active: active));
    }
  }
}
