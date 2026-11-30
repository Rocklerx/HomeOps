import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/medication_repository.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';

const _medColor = Neon.disk;

/// Start-page card: tap a medicine to log that it was taken this morning or
/// tonight, tap again to undo. Only a record: no reminders, no advice.
class MedicationCard extends ConsumerWidget {
  const MedicationCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meds = (ref.watch(medicationsProvider).value ?? const <Medication>[]).where((m) => m.active).toList();
    ref.watch(medicationLogTickProvider);
    final repo = ref.read(servicesProvider).medications;
    final now = DateTime.now();
    final today = MedicationRepository.dayOf(now);
    final taken = repo.day(today);
    final total = [for (final m in meds) ...m.slots].length;
    final done = taken.values.where((e) => meds.any((m) => m.id == e.medicationId && m.slots.contains(e.slot))).length;

    void openHistory() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MedicationHistoryScreen()));
    void openManage() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MedicationManageScreen()));

    return NeonCard(
      title: 'Medicine log',
      icon: Icons.medication_outlined,
      color: _medColor,
      tint: 0.05,
      titleSize: 15,
      value: total == 0 ? null : '$done / $total',
      actions: [
        IconButton(tooltip: 'History', icon: const Icon(Icons.calendar_month_outlined, size: 20), onPressed: openHistory),
        IconButton(tooltip: 'Medicines', icon: const Icon(Icons.edit_note, size: 22), onPressed: openManage),
      ],
      subtitle: DateFormat('EEEE d MMMM').format(now),
      child: meds.isEmpty
          ? Row(
              children: [
                Expanded(
                  child: Text('Keep a record of the medicines you take in the morning and at night.', style: Neon.muted(context)),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(onPressed: openManage, icon: const Icon(Icons.add, size: 18), label: const Text('Add')),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final slot in DoseSlot.values)
                  if (meds.any((m) => m.slots.contains(slot)))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(slot == DoseSlot.morning ? Icons.wb_sunny_outlined : Icons.nights_stay_outlined, size: 16, color: Neon.load),
                              const SizedBox(width: 5),
                              Flexible(child: Text(slot.label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                            ],
                          ),
                          const SizedBox(height: 5),
                          SizedBox(
                            width: double.infinity,
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final m in meds.where((m) => m.slots.contains(slot)))
                                  _DoseChip(
                                    medication: m,
                                    entry: taken[DoseEntry.entryId(m.id, today, slot)],
                                    onTap: () {
                                      if (taken.containsKey(DoseEntry.entryId(m.id, today, slot))) {
                                        repo.unlogDose(m.id, slot, today);
                                      } else {
                                        repo.logDose(m.id, slot);
                                      }
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
    );
  }
}

class _DoseChip extends StatelessWidget {
  const _DoseChip({required this.medication, required this.entry, required this.onTap});
  final Medication medication;
  final DoseEntry? entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final done = entry != null;
    final c = done ? _medColor : Theme.of(context).colorScheme.onSurfaceVariant;
    // Its own semantics node: screen readers (and UI tests) see one button per
    // dose instead of the whole card as a single button.
    return Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      label: '${medication.title}, ${done ? 'taken at ${DateFormat.Hm().format(entry!.takenAt)}' : 'not logged yet'}',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: done ? _medColor.withValues(alpha: 0.16) : Colors.transparent,
            border: Border.all(color: c.withValues(alpha: done ? 0.9 : 0.45)),
            boxShadow: done ? [BoxShadow(color: _medColor.withValues(alpha: 0.35), blurRadius: 8)] : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(done ? Icons.check_circle : Icons.radio_button_unchecked, size: 16, color: c),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  medication.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: done ? null : c),
                ),
              ),
              if (done) ...[
                const SizedBox(width: 6),
                Text(DateFormat.Hm().format(entry!.takenAt), style: Neon.muted(context, size: 11.5)),
              ],
            ],
          ),
        ),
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
    final days = [for (var i = 0; i < 30; i++) DateTime(now.year, now.month, now.day - i)];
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
      subtitle: 'Last 30 days',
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
                    Padding(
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
                        ],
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
          done ? '$text ${DateFormat.Hm().format(entry!.takenAt)}' : '$text: not logged',
          style: TextStyle(fontSize: 12, color: done ? null : Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ],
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
