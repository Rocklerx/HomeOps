import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/users.dart' show Perm;
import '../../services/companion/companion_engine.dart' show CompanionEngine;
import '../../services/companion/companion_models.dart';
import '../../services/companion/notifier.dart';
import '../../services/storage/drive_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/drive_actions.dart';
import '../widgets/page.dart';
import 'calendar_screen.dart' show openCalendar;
import 'medication_screen.dart' show MedicationHistoryScreen;
import 'scene_sheet.dart';
import 'scene_triggers.dart';
import 'server_detail_screen.dart' show ServerTab;
import '../../core/formatters.dart';

IconData messageIcon(RuleKind k) => switch (k) {
      RuleKind.scheduled => Icons.wb_twilight,
      RuleKind.medicine => Icons.medication_outlined,
      RuleKind.breaks => Icons.self_improvement,
      RuleKind.tasks => Icons.checklist,
      RuleKind.event => Icons.event,
      RuleKind.rain => Icons.umbrella,
      RuleKind.serverOffline => Icons.cloud_off,
      RuleKind.homeDevice => Icons.sensors_off,
      RuleKind.backup => Icons.backup_outlined,
      RuleKind.disk => Icons.usb,
    };

Color messageColor(AppMessage m) => m.important ? Neon.thermal : (m.kind == RuleKind.rain ? Neon.network : Neon.cyan);

/// (server id, mount point) of a "drive not connected" message, else null.
/// Messages from before 1.5.0 carry the mount point only in their key
/// (`disk:nc:<server>:<mount>:<day>`).
(String, String)? driveOf(AppMessage m) {
  if (m.kind != RuleKind.disk || !m.id.startsWith('disk:nc:')) return null;
  final server = m.action['server'];
  if (server is! String) return null;
  var mount = m.action['mount'];
  if (mount is! String) {
    final rest = m.id.substring('disk:nc:'.length);
    if (!rest.startsWith('$server:')) return null;
    final inner = rest.substring(server.length + 1);
    final cut = inner.lastIndexOf(':');
    if (cut <= 0) return null;
    mount = inner.substring(0, cut);
  }
  return DriveService.validMount(mount) ? (server, mount) : null;
}

String stateLabel(AppMessage m) => switch (m.state) {
      MessageState.active => 'Waiting',
      MessageState.snoozed => 'Snoozed until ${Fmt.clock(m.snoozeUntil ?? m.dueAt)}',
      MessageState.done => 'Done ${Fmt.clock(m.stateAt ?? m.dueAt)}',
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
    // 1.6.0: a user without messages sees no bell.
    if (!canDo(ref, Perm.messages)) return const SizedBox.shrink();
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
              backgroundColor: open.any((m) => m.important && m.state == MessageState.active) ? AppColors.danger : Theme.of(context).colorScheme.primary,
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

/// History periods in the "Show" menu, in days.
const historyPeriods = {1: 'Today', 7: 'Last 7 days', 30: 'Last 30 days', 90: 'Last 90 days'};

/// "Today", "Yesterday" or "Saturday 28 November" for [t].
String dayHeading(DateTime t, DateTime now) {
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return DateFormat(t.year == now.year ? 'EEEE d MMMM' : 'EEEE d MMMM y').format(t);
}

class _MessagesScreenState extends ConsumerState<MessagesScreen> {
  RuleKind? _filter;
  int _days = 7;

  // Folded away until asked for (1.5.0: a calmer page).
  bool _upcoming = false;
  bool _history = false;

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    ref.watch(liveTickProvider);
    final companion = services.companion;
    return ValueListenableBuilder<List<AppMessage>>(
      valueListenable: companion.open,
      builder: (context, open, _) {
        final now = DateTime.now();
        final upcoming = companion.upcomingToday();
        final since = _days == 1 ? DateTime(now.year, now.month, now.day) : now.subtract(Duration(days: _days));
        final history = services.companionRepo.history(since: since).where((m) => !m.state.open && (_filter == null || m.kind == _filter)).toList();
        final next = upcoming.firstOrNull;
        final shown = history.take(300).toList();
        return PageScaffold(
          scrollUnderBar: true,
          bell: false,
          leading: hiddenPageBack(context),
          title: 'Messages',
          subtitle: open.isEmpty ? 'Nothing waiting' : '${open.length} waiting',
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
              if (open.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(children: [
                    const Icon(Icons.check_circle_outline, color: Neon.cyan),
                    const SizedBox(width: 10),
                    Expanded(child: Text('All clear: nothing needs you right now.', style: Neon.muted(context, size: 14))),
                  ]),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('Swipe a message sideways to ${open.any((m) => m.important) ? 'dismiss or skip' : 'dismiss'} it.', style: Neon.muted(context, size: 12)),
                ),
                SwipeableMessages(messages: open),
              ],
              const SizedBox(height: 8),
              FoldHeader(
                icon: Icons.schedule,
                title: 'Upcoming today',
                count: upcoming.length,
                summary: next == null ? 'Nothing more today' : 'Next: ${next.title} at ${Fmt.clock(next.dueAt)}',
                open: _upcoming,
                onTap: upcoming.isEmpty ? null : () => setState(() => _upcoming = !_upcoming),
              ),
              if (_upcoming)
                for (final p in upcoming.take(20))
                  ListTile(
                    contentPadding: const EdgeInsets.only(left: 8),
                    dense: true,
                    leading: Icon(messageIcon(p.rule.kind), size: 20, color: p.important ? Neon.thermal : Neon.cyan),
                    title: Text(p.title),
                    subtitle: p.body.isEmpty ? null : Text(p.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: Text(Fmt.clock(p.dueAt), style: Neon.value(context, size: 13.5, weight: FontWeight.w600)),
                  ),
              const SizedBox(height: 4),
              FoldHeader(
                icon: Icons.history,
                title: 'History',
                count: history.length,
                summary: '${historyPeriods[_days]}${_filter == null ? '' : ' · ${_filter!.label}'}',
                open: _history,
                onTap: () => setState(() => _history = !_history),
              ),
              if (_history) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 0, 4),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      DropdownButton<RuleKind?>(
                        value: _filter,
                        underline: const SizedBox.shrink(),
                        onChanged: (k) => setState(() => _filter = k),
                        items: [
                          const DropdownMenuItem(value: null, child: Text('All messages')),
                          for (final k in RuleKind.values) DropdownMenuItem(value: k, child: Text(k.label)),
                        ],
                      ),
                      DropdownButton<int>(
                        value: _days,
                        underline: const SizedBox.shrink(),
                        onChanged: (d) => setState(() => _days = d ?? _days),
                        items: [for (final e in historyPeriods.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                      ),
                    ],
                  ),
                ),
                if (shown.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('No messages in this time.', style: Neon.muted(context, size: 13))),
                for (var i = 0; i < shown.length; i++) ...[
                  if (i == 0 || dayHeading(shown[i].dueAt, now) != dayHeading(shown[i - 1].dueAt, now))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 10, 0, 2),
                      child: Text(dayHeading(shown[i].dueAt, now), style: Neon.heading(context, size: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ),
                  ListTile(
                    contentPadding: const EdgeInsets.only(left: 8),
                    dense: true,
                    leading: Icon(messageIcon(shown[i].kind), size: 20, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    title: Text(shown[i].title),
                    subtitle: Text([Fmt.clock(shown[i].dueAt), stateLabel(shown[i]), if (shown[i].body.isNotEmpty) shown[i].body].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }
}

/// A section title that folds its list open and closed (Upcoming, History).
class FoldHeader extends StatelessWidget {
  const FoldHeader({super.key, required this.icon, required this.title, required this.count, required this.summary, required this.open, this.onTap});
  final IconData icon;
  final String title;
  final int count;
  final String summary;
  final bool open;

  /// Null: nothing to show (no arrow).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: onTap != null,
      expanded: onTap == null ? null : open,
      label: '$title, $count. $summary',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(children: [
            Icon(icon, size: 20, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  if (count > 0) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
                      child: Text('$count', style: theme.textTheme.labelSmall),
                    ),
                  ],
                ]),
                Text(summary, style: Neon.muted(context, size: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            if (onTap != null) AnimatedRotation(turns: open ? 0.5 : 0, duration: const Duration(milliseconds: 180), child: const Icon(Icons.expand_more)),
          ]),
        ),
      ),
    );
  }
}

/// The waiting messages. Swipe one sideways to close it: Dismiss, or Skip
/// for an important one, with Undo (1.5.0).
class SwipeableMessages extends ConsumerStatefulWidget {
  const SwipeableMessages({super.key, required this.messages});
  final List<AppMessage> messages;

  @override
  ConsumerState<SwipeableMessages> createState() => _SwipeableMessagesState();
}

class _SwipeableMessagesState extends ConsumerState<SwipeableMessages> {
  /// Swiped away; hidden at once (a swiped card must leave the list in the
  /// same frame) until the list itself no longer has them.
  final Set<String> _gone = {};

  Future<void> _swiped(AppMessage m) async {
    final companion = ref.read(servicesProvider).companion;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _gone.add(m.id));
    if (m.important) {
      await companion.answer(m.id, NoteActions.skip);
    } else {
      await companion.dismiss(m.id);
    }
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        persist: false,
        duration: const Duration(seconds: 6),
        content: Text('${m.important ? 'Skipped' : 'Dismissed'}: ${m.title}', maxLines: 2, overflow: TextOverflow.ellipsis),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (mounted) setState(() => _gone.remove(m.id));
            unawaited(companion.restore(m));
          },
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final ids = {for (final m in widget.messages) m.id};
    _gone.retainWhere(ids.contains);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final m in widget.messages)
          if (!_gone.contains(m.id))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Dismissible(
                key: ValueKey('message-${m.id}'),
                background: _SwipeBackground(message: m, alignment: Alignment.centerLeft),
                secondaryBackground: _SwipeBackground(message: m, alignment: Alignment.centerRight),
                onDismissed: (_) => unawaited(_swiped(m)),
                child: MessageCard(message: m),
              ),
            ),
      ],
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({required this.message, required this.alignment});
  final AppMessage message;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final c = messageColor(message);
    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(message.important ? Icons.skip_next_rounded : Icons.close_rounded, color: c),
        const SizedBox(width: 6),
        Text(message.important ? 'Skip' : 'Dismiss', style: Neon.heading(context, size: 14, color: c)),
      ]),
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
    // 1.5.0: "drive not connected" offers to mount it.
    final drive = driveOf(m);
    final driveServer = drive == null ? null : services.servers.get(drive.$1);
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
                    Text('${Fmt.clock(m.dueAt)} · ${stateLabel(m)}', style: Neon.muted(context, size: 11.5)),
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
              if (drive != null && driveServer != null)
                FilledButton.icon(
                  onPressed: () => showDriveMountSheet(context, driveServer, drive.$2),
                  icon: const Icon(Icons.usb, size: 18),
                  label: const Text('Mount'),
                ),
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
              if (const {'weather', 'medicines', 'today', 'overview', 'tasks', 'calendar'}.contains(open) || m.action['server'] is String)
                TextButton.icon(
                  onPressed: () {
                    final shell = ShellController.maybeOf(context);
                    if (shell == null) return;
                    final server = m.action['server'];
                    if (open == 'weather') {
                      shell.select(AppSection.weather);
                    } else if (open == 'tasks' || open == 'calendar') {
                      // 1.6.0: a task reminder opens the tasks.
                      openCalendar(context, tasks: open == 'tasks');
                    } else if (open == 'medicines') {
                      unawaited(shell.push(const MedicationHistoryScreen(), section: AppSection.overview));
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
/// 1.8.0 (owner: "notifications are coming in silence, it must have a
/// sound"): whether this phone lets HomeOps' notifications ring, a test
/// notification, and the phone's own settings for them (only the person
/// can turn a silenced app's sound on again).
class NotificationSoundCheck extends StatefulWidget {
  const NotificationSoundCheck({super.key, required this.notifier});
  final MessageNotifier notifier;

  @override
  State<NotificationSoundCheck> createState() => _NotificationSoundCheckState();
}

class _NotificationSoundCheckState extends State<NotificationSoundCheck> with WidgetsBindingObserver {
  NoteSound? _state;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from the phone's settings: look again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void> _load() async {
    final s = await widget.notifier.soundState();
    if (mounted) setState(() => _state = s);
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    if (s == null || s == NoteSound.unknown) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final (icon, color, text) = switch (s) {
      NoteSound.on => (Icons.volume_up_outlined, AppColors.success, 'Notifications on this phone come with a sound.'),
      NoteSound.silent => (
          Icons.volume_off_outlined,
          AppColors.warning,
          'This phone keeps HomeOps\' notifications silent. Turn the sound on in the phone\'s settings for HomeOps (Notifications).',
        ),
      NoteSound.blocked => (Icons.notifications_off_outlined, AppColors.danger, 'This phone does not allow HomeOps\' notifications. Allow them in the phone\'s settings.'),
      NoteSound.unknown => (Icons.help_outline, theme.colorScheme.onSurfaceVariant, ''),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
        ]),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, children: [
          OutlinedButton.icon(
            onPressed: s == NoteSound.blocked
                ? null
                : () async {
                    final ok = await widget.notifier.test();
                    if (context.mounted) showSnack(context, ok ? 'Test notification sent.' : 'The phone did not take the notification.', error: !ok);
                  },
            icon: const Icon(Icons.notifications_active_outlined, size: 18),
            label: const Text('Send a test notification'),
          ),
          if (s != NoteSound.on)
            FilledButton.tonalIcon(
              onPressed: () => unawaited(widget.notifier.openSettings()),
              icon: const Icon(Icons.settings_outlined, size: 18),
              label: const Text('Phone settings'),
            ),
        ]),
      ]),
    );
  }
}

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
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: Fmt.use24h), child: child!),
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
                  title: Text('From ${Fmt.clockText(quiet.start)} to ${Fmt.clockText(quiet.end)}'),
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
                      child: Text('Start ${Fmt.clockText(quiet.start)}'),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        final t = await pickTime(quiet.end);
                        if (t != null) services.shared.quietHours = QuietHours(enabled: quiet.enabled, start: quiet.start, end: t);
                      },
                      child: Text('End ${Fmt.clockText(quiet.end)}'),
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
                if (services.ringsHere) NotificationSoundCheck(notifier: services.companion.notifier),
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
  // 1.5.1: shown in the greeting of "Today", never as a notification.
  if (CompanionEngine.isGreeting(r)) {
    final when = r.paramText('sun', '').isNotEmpty ? sceneTriggerWhen(r) : '${r.times.map(Fmt.clockText).join(', ')} · $days';
    return 'Greeting in "Today" (no notification) · $when';
  }
  final what = switch (r.kind) {
    RuleKind.scheduled when r.paramText('sun', '').isNotEmpty => sceneTriggerWhen(r),
    RuleKind.scheduled || RuleKind.tasks => '${r.times.map(Fmt.clockText).join(', ')} · $days',
    RuleKind.medicine => '${r.times.map(Fmt.clockText).join(', ')} · ${r.paramText('slot', 'morning')} dose · ${r.important ? 'repeats every ${r.param('repeat', 15)} min' : 'once'}',
    RuleKind.breaks => 'every ${r.param('every', 120)} min, ${Fmt.clockText(r.paramText('from', '10:00'))}–${Fmt.clockText(r.paramText('to', '18:00'))} · $days',
    RuleKind.event => '${r.param('before', 15)} min before each event',
    RuleKind.rain => 'chance ${r.param('chance', 60)} % within ${r.param('within', 60)} min',
    RuleKind.serverOffline => 'after ${r.param('after', 10)} min offline',
    RuleKind.homeDevice => 'a device of the Home page, after ${r.param('after', 5)} min offline${r.param('back', 0) == 1 ? ', and when it is back' : ''}',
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

  /// Home devices left out of the "home device offline" rule.
  late final Set<String> _skipped = {for (final x in (_params['skip'] is List ? _params['skip']! as List : const [])) '$x'};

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
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: Fmt.use24h), child: child!),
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
                    for (final t in _times) InputChip(label: Text(Fmt.clockText(t)), onDeleted: () => setState(() => _times.remove(t))),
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
                            builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: Fmt.use24h), child: child!),
                          );
                          if (t != null) setState(() => _params[k] = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
                        },
                        child: Text('${k == 'from' ? 'From' : 'Until'} ${Fmt.clockText('${_params[k] ?? (k == 'from' ? '10:00' : '18:00')}')}'),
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
              // 1.8.0: the devices of the Home page that Home Assistant
              // reports as unavailable.
              if (_kind == RuleKind.homeDevice) ...[
                _number('after', 'Offline for at least (minutes)', 5, max: 240),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Also when it is back online'),
                  value: _params['back'] == 1,
                  onChanged: (v) => setState(() => _params['back'] = v ? 1 : 0),
                ),
                const SizedBox(height: 4),
                Text('Devices', style: Theme.of(context).textTheme.titleSmall),
                for (final d in services.home.visibleDevices())
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(services.home.nameOf(d)),
                    subtitle: Text(d.entityId),
                    value: !_skipped.contains(d.entityId),
                    onChanged: (v) => setState(() {
                      if (v ?? false) {
                        _skipped.remove(d.entityId);
                      } else {
                        _skipped.add(d.entityId);
                      }
                      _params['skip'] = [..._skipped];
                    }),
                  ),
                if (services.home.visibleDevices().isEmpty)
                  Text('No devices on the Home page yet.', style: Theme.of(context).textTheme.bodySmall),
              ],
              if (_kind == RuleKind.disk) _number('full', 'Warn when full (%)', 90, min: 50, max: 99),
              // 1.5.1: a friendly message is the greeting of "Today" (scene
              // times stay messages: they offer or run their scene).
              if (_kind == RuleKind.scheduled && '${_params['scene'] ?? ''}'.isEmpty)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show in the greeting'),
                  subtitle: const Text('In "Today", in place of "Good afternoon", for up to 3 hours. No notification.'),
                  value: _params['greeting'] == true,
                  onChanged: (v) => setState(() {
                    _params['greeting'] = v;
                    if (v) _important = false;
                  }),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Important'),
                subtitle: const Text('Stays until Done or Skip'),
                value: _important,
                onChanged: _params['greeting'] == true ? null : (v) => setState(() => _important = v),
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
