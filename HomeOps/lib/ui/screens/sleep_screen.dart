import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../data/medication_repository.dart';
import '../../services/health/health_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import '../widgets/page.dart';

/// Colours of the sleep stages (as in Apple Health: awake orange, REM light
/// blue, core blue, deep indigo).
const sleepAwake = Color(0xFFFF8A3D);
const sleepRem = Color(0xFF5AC8FA);
const sleepCore = Color(0xFF3F86FF);
const sleepDeep = Color(0xFF5E4BD8);

/// "7 h 12 min".
String sleepLength(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  return h == 0 ? '$m min' : (m == 0 ? '$h h' : '$h h $m min');
}

/// One night's stages as a thin bar (awake, REM, core, deep in proportion).
class SleepStageBar extends StatelessWidget {
  const SleepStageBar({super.key, required this.night, this.height = 6});
  final SleepNight night;
  final double height;

  @override
  Widget build(BuildContext context) {
    final parts = [(night.awake, sleepAwake), (night.rem, sleepRem), (night.core, sleepCore), (night.deep, sleepDeep)].where((p) => p.$1 > 0).toList();
    if (parts.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: SizedBox(
        height: height,
        child: Row(children: [for (final p in parts) Expanded(flex: math.max(1, p.$1), child: ColoredBox(color: p.$2))]),
      ),
    );
  }
}

/// Last night in one line of the "Today" card (1.5.0; from Apple Health on
/// the iPhone, shared with the other devices by sync).
class SleepRow extends ConsumerWidget {
  const SleepRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(sharedSettingsProvider);
    final n = ref.read(servicesProvider).health.lastNight();
    if (n == null) return const SizedBox.shrink();
    final text = '${sleepLength(n.asleep)} asleep · ${Fmt.clock(n.start)} – ${Fmt.clock(n.end)}';
    return Semantics(
      button: true,
      label: 'Sleep last night: $text',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SleepScreen())),
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            const Icon(Icons.bedtime_outlined, size: 18, color: sleepRem),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(text, style: Neon.muted(context, size: 13), maxLines: 1, overflow: TextOverflow.ellipsis),
                if (n.staged) Padding(padding: const EdgeInsets.only(top: 4, right: 40), child: SleepStageBar(night: n, height: 5)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Sleep (1.5.0): last night with its stages, and the last two weeks.
class SleepScreen extends ConsumerWidget {
  const SleepScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(sharedSettingsProvider);
    final health = ref.read(servicesProvider).health;
    final nights = health.nights();
    final last = nights.firstOrNull;
    final now = DateTime.now();
    final days = [for (var i = 13; i >= 0; i--) DateTime(now.year, now.month, now.day - i)];
    final byDay = {for (final n in nights) n.day: n};
    final recent = [for (final d in days) ?byDay[MedicationRepository.dayOf(d)]];
    final avg = recent.isEmpty ? null : recent.fold<int>(0, (a, n) => a + n.asleep) ~/ recent.length;
    final most = math.max(9 * 60, recent.fold<int>(0, (a, n) => math.max(a, n.asleep)));
    return PageScaffold(
      scrollUnderBar: true,
      title: 'Sleep',
      subtitle: 'From Apple Health on your iPhone',
      body: ListView(
        padding: pagePadding(context),
        children: [
          if (last == null)
            NeonCard(
              color: sleepRem,
              tint: 0.05,
              child: Text(
                'No sleep recorded yet. Sleep comes from Apple Health on your iPhone: there, open HomeOps → Settings → Accounts → '
                'Apple Health → Connect. Your nights then show here and on your other devices.',
                style: const TextStyle(fontSize: 13.5),
              ),
            )
          else ...[
            NeonCard(
              title: DateFormat('EEEE d MMMM').format(DateTime.parse(last.day)),
              icon: Icons.bedtime_outlined,
              color: sleepRem,
              tint: 0.05,
              titleSize: 15,
              value: sleepLength(last.asleep),
              subtitle: '${Fmt.clock(last.start)} – ${Fmt.clock(last.end)}${last.inBed > 0 ? ' · in bed ${sleepLength(last.inBed)}' : ''}',
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (last.staged) ...[
                  SleepStageBar(night: last, height: 10),
                  const SizedBox(height: 10),
                  for (final (label, minutes, color) in [('Awake', last.awake, sleepAwake), ('REM', last.rem, sleepRem), ('Core', last.core, sleepCore), ('Deep', last.deep, sleepDeep)])
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(children: [
                        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
                        const SizedBox(width: 8),
                        SizedBox(width: 60, child: Text(label, style: const TextStyle(fontSize: 13))),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(value: last.asleep + last.awake == 0 ? 0 : minutes / (last.asleep + last.awake), minHeight: 6, color: color, backgroundColor: Colors.white10),
                          ),
                        ),
                        SizedBox(width: 76, child: Text(sleepLength(minutes), textAlign: TextAlign.right, style: Neon.muted(context, size: 12.5))),
                      ]),
                    ),
                ] else
                  Text('No sleep stages for this night (they come from an Apple Watch).', style: Neon.muted(context, size: 12.5)),
              ]),
            ),
            const SizedBox(height: 12),
            NeonCard(
              title: 'Last 14 nights',
              icon: Icons.insights,
              color: sleepCore,
              tint: 0.04,
              titleSize: 15,
              value: avg == null ? null : 'Ø ${sleepLength(avg)}',
              child: SizedBox(
                height: 150,
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  for (final d in days)
                    Expanded(
                      child: Builder(builder: (context) {
                        final n = byDay[MedicationRepository.dayOf(d)];
                        final h = n == null ? 0.0 : (n.asleep / most).clamp(0.0, 1.0);
                        return Semantics(
                          label: '${DateFormat('EEEE d MMMM').format(d)}: ${n == null ? 'no record' : sleepLength(n.asleep)}',
                          excludeSemantics: true,
                          child: Tooltip(
                            message: '${DateFormat('EEE d MMM').format(d)}: ${n == null ? 'no record' : sleepLength(n.asleep)}',
                            child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: FractionallySizedBox(
                                    heightFactor: math.max(h, n == null ? 0.0 : 0.04),
                                    child: Container(
                                      margin: const EdgeInsets.symmetric(horizontal: 3),
                                      decoration: BoxDecoration(color: n == null ? Colors.transparent : sleepCore, borderRadius: BorderRadius.circular(4)),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(DateFormat('E').format(d).substring(0, 1), style: Neon.muted(context, size: 11)),
                            ]),
                          ),
                        );
                      }),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 8),
            Text('HomeOps only shows what Apple Health recorded; it is not medical advice.', style: Neon.muted(context, size: 12)),
          ],
        ],
      ),
    );
  }
}

/// Settings → Accounts: Apple Health (connect on the iPhone; which Health
/// medicine is which HomeOps medicine).
class HealthPanel extends ConsumerWidget {
  const HealthPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(sharedSettingsProvider);
    final services = ref.watch(servicesProvider);
    final health = services.health;
    final meds = ref.watch(medicationsProvider).value ?? const <Medication>[];
    return ValueListenableBuilder<HealthStatus>(
      valueListenable: health.status,
      builder: (context, s, _) {
        final theme = Theme.of(context);
        final names = health.healthNames();
        final map = health.medMap();
        final nights = health.nights();
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Icon(Icons.favorite_border, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text('Apple Health (experimental)', style: theme.textTheme.titleMedium)),
              ]),
              const SizedBox(height: 4),
              Text(
                'On the iPhone, HomeOps can read your sleep and the doses you log in the Health app\'s Medications (iOS 26). '
                'Read only. Nights and doses then reach your other devices with the sync; the doses go into HomeOps\' medicine log.',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              if (!s.supported)
                Text(nights.isEmpty ? 'Connect it in HomeOps on your iPhone.' : 'Sleep from your iPhone: ${nights.length} nights, last ${DateFormat('EEE d MMM').format(DateTime.parse(nights.first.day))}.')
              else ...[
                Text(!s.available
                    ? 'Apple Health is not available here.'
                    : (!s.on ? 'Not connected on this iPhone.' : 'Connected${s.lastRead == null ? '' : ' · read ${Fmt.relative(s.lastRead)}'}${s.medications ? '' : ' · Medications need iOS 26'}')),
                // 1.5.1: known before Connect is tapped. 1.6.0: from the
                // signature iOS runs this copy with (the owner had installed
                // the -health-test file, and 1.5.1 told him to install it).
                if (s.available && s.entitled == 'no' && !s.on)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Sideloadly signed this copy without the Apple Health permission, although the "-health-test" file asks for it: '
                      'with a free Apple ID it may leave it out. You can still try Connect; Apple Health then answers itself. '
                      'Everything else works without it.',
                      style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning),
                    ),
                  ),
                if (s.available && s.signing != null && s.entitled != 'yes')
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('Checked on this iPhone: ${s.signing}', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ),
                if (s.on && s.medications && s.skipMedications)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('Medications are left out on this iPhone; sleep is read.', style: theme.textTheme.bodySmall),
                  ),
                if (s.error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(s.error!, style: const TextStyle(color: AppColors.danger))),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  if (s.available && !s.on)
                    FilledButton.icon(
                      onPressed: s.busy ? null : health.connect,
                      icon: const Icon(Icons.link, size: 18),
                      label: Text(s.entitled == 'no' ? 'Try Connect anyway' : 'Connect'),
                    ),
                  if (s.on) OutlinedButton.icon(onPressed: s.busy ? null : health.refresh, icon: const Icon(Icons.refresh, size: 18), label: const Text('Read now')),
                  if (s.on && s.medications && !s.skipMedications) TextButton(onPressed: s.busy ? null : () => health.connect(), child: const Text('Choose medicines again')),
                  if (s.medications && s.skipMedications) TextButton(onPressed: s.busy ? null : () => health.retryMedications(), child: const Text('Try medications again')),
                  if (s.on) TextButton(onPressed: s.busy ? null : health.disconnect, child: const Text('Stop on this iPhone')),
                  if (s.busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
                ]),
              ],
              if (names.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Health medicines → HomeOps medicines', style: theme.textTheme.titleSmall),
                Text('Only linked medicines are logged. A dose before 3 PM counts as morning, later as night.', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                for (final n in names)
                  Row(children: [
                    Expanded(child: Text(n, overflow: TextOverflow.ellipsis)),
                    DropdownButton<String?>(
                      value: meds.any((m) => m.id == map[n]) ? map[n] : null,
                      underline: const SizedBox.shrink(),
                      hint: const Text('Not logged'),
                      onChanged: (id) async {
                        if (id == '+') {
                          final m = services.medications.create(name: n, slots: const [DoseSlot.morning]);
                          health.link(n, m.id);
                        } else {
                          health.link(n, id);
                        }
                        if (health.status.value.on) await health.refresh();
                      },
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('Not logged')),
                        for (final m in meds) DropdownMenuItem<String?>(value: m.id, child: Text(m.title, overflow: TextOverflow.ellipsis)),
                        const DropdownMenuItem<String?>(value: '+', child: Text('Add as a new medicine')),
                      ],
                    ),
                  ]),
              ],
            ]),
          ),
        );
      },
    );
  }
}
