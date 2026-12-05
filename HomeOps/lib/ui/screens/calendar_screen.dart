import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/companion/companion_engine.dart' show CalendarEvent, TaskItem;
import '../../services/google/google_data.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';

/// When [e] takes place, in words: "9:00 AM – 10:00 AM", "All day",
/// "All day · Mon 1 Dec – Wed 3 Dec".
String eventWhen(CalendarEvent e) {
  final end = e.end;
  if (e.allDay) {
    final last = end == null ? e.start : DateTime(end.year, end.month, end.day - 1);
    return last.isAfter(e.start) ? 'All day · ${DateFormat('EEE d MMM').format(e.start)} – ${DateFormat('EEE d MMM').format(last)}' : 'All day';
  }
  if (end == null || !end.isAfter(e.start)) return Fmt.clock(e.start);
  final sameDay = e.start.year == end.year && e.start.month == end.month && e.start.day == end.day;
  return sameDay ? '${Fmt.clock(e.start)} – ${Fmt.clock(end)}' : '${Fmt.dateClock('EEE d MMM,', e.start)} – ${Fmt.dateClock('EEE d MMM,', end)}';
}

/// What the Calendar page shows first when it is opened (1.6.0): a count
/// that goes up with every opening, and whether the tasks come first.
final ValueNotifier<(int, bool)> calendarOpening = ValueNotifier((0, false));

/// Opens the Calendar page (from "Today"): the shell's hidden section, or a
/// page of its own outside the shell.
void openCalendar(BuildContext context, {bool tasks = false}) {
  calendarOpening.value = (calendarOpening.value.$1 + 1, tasks);
  final shell = ShellController.maybeOf(context);
  if (shell != null) {
    shell.select(AppSection.calendar);
  } else {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CalendarScreen(tasksFirst: tasks)));
  }
}

/// Opens the Calendar page with the Google Tasks at the top (1.6.0, owner:
/// "where is google tasks? whenever i receive there is a pending task and i
/// click on that google calendar opens and it do not show the task").
void openTasks(BuildContext context) => openCalendar(context, tasks: true);

/// The Calendar page (1.5.0): the month with a dot on every day that has
/// events, the chosen day's events with their details, and adding,
/// changing and deleting events straight in Google Calendar (primary
/// calendar), so Google's own apps and the other devices see them too.
/// 1.6.0: also the open Google Tasks (overdue, today, later, without a
/// date), and the tasks due on the chosen day.
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key, this.initialDay, this.tasksFirst = false});

  /// The day chosen at first (default: today).
  final DateTime? initialDay;

  /// Show the tasks at the top (opened from a task).
  final bool tasksFirst;

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  late DateTime _day;
  late DateTime _month;
  bool _loading = false;
  String? _error;
  late bool _tasksFirst = widget.tasksFirst || calendarOpening.value.$2;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    final d = widget.initialDay ?? DateTime.now();
    _day = DateTime(d.year, d.month, d.day);
    _month = DateTime(d.year, d.month);
    calendarOpening.addListener(_opened);
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_load()));
  }

  @override
  void dispose() {
    calendarOpening.removeListener(_opened);
    _scroll.dispose();
    super.dispose();
  }

  /// Opened again (the page keeps its state in the shell): tasks first or
  /// not, from the top, on today.
  void _opened() {
    if (!mounted) return;
    final now = DateTime.now();
    setState(() => _tasksFirst = calendarOpening.value.$2);
    _show(now);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (_tasksFirst) unawaited(ref.read(servicesProvider).google.refresh());
  }

  Future<void> _load({bool force = false}) async {
    final g = ref.read(servicesProvider).google;
    if (!g.calendarConnected || !mounted) return;
    final month = _month;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await g.loadMonth(month, force: force);
    } catch (e) {
      if (mounted && month == _month) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _show(DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    final m = DateTime(d.year, d.month);
    final other = m != _month;
    setState(() {
      _day = d;
      _month = m;
    });
    if (other) unawaited(_load());
  }

  void _flip(int months) {
    final m = DateTime(_month.year, _month.month + months);
    final last = DateTime(m.year, m.month + 1, 0).day;
    _show(DateTime(m.year, m.month, math.min(_day.day, last)));
  }

  Future<void> _edit(CalendarEvent? event) async {
    final saved = await showEventEditor(context, ref, event: event, day: _day);
    if (saved != null && mounted) _show(saved);
  }

  Future<void> _details(CalendarEvent e) async {
    final g = ref.read(servicesProvider).google;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SelectableText(e.title, style: Neon.heading(ctx, size: 18)),
            const SizedBox(height: 6),
            Row(children: [
              const Icon(Icons.schedule, size: 18, color: Neon.cyan),
              const SizedBox(width: 8),
              Expanded(child: Text('${DateFormat('EEEE d MMMM y').format(e.start)}\n${eventWhen(e)}', style: Neon.muted(ctx, size: 13.5))),
            ]),
            if (e.recurring)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  const Icon(Icons.repeat, size: 18, color: Neon.cyan),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Repeats. Edit and Delete change this occurrence only.', style: Neon.muted(ctx, size: 13))),
                ]),
              ),
            if (e.location.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.place_outlined, size: 18, color: Neon.cyan),
                  const SizedBox(width: 8),
                  Expanded(child: SelectableText(e.location, style: const TextStyle(fontSize: 13.5))),
                ]),
              ),
            if (e.description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.notes, size: 18, color: Neon.cyan),
                  const SizedBox(width: 8),
                  Expanded(child: SelectableText(e.description, style: const TextStyle(fontSize: 13.5))),
                ]),
              ),
            const SizedBox(height: 16),
            if (g.calendarWritable)
              Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: [
                TextButton.icon(
                  onPressed: () => Navigator.of(ctx).pop('delete'),
                  icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.danger),
                  label: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                ),
                FilledButton.icon(onPressed: () => Navigator.of(ctx).pop('edit'), icon: const Icon(Icons.edit_outlined, size: 18), label: const Text('Edit')),
              ])
            else
              Text('To change events here, allow it on the Calendar page ("Allow changes").', style: Neon.muted(ctx, size: 12.5)),
          ]),
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'edit') await _edit(e);
    if (action == 'delete') await _delete(e);
  }

  Future<void> _delete(CalendarEvent e) async {
    final ok = await confirmAction(
      context,
      title: 'Delete this event?',
      message: '"${e.title}" (${eventWhen(e)}) is deleted from your Google Calendar on all your devices${e.recurring ? '. Only this occurrence; the others stay' : ''}.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(servicesProvider).google.deleteEvent(e);
      if (mounted) showSnack(context, 'Deleted from Google Calendar');
    } catch (err) {
      if (mounted) showSnack(context, '$err', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    ref.watch(googleCacheTickProvider);
    final g = services.google;
    return ValueListenableBuilder<GoogleDataStatus>(
      valueListenable: g.status,
      builder: (context, s, _) {
        final now = DateTime.now();
        final tasks = g.openTasks();
        final events = g.cachedMonth(_month);
        final dayEvents = events.where((e) => e.onDay(_day)).toList()
          ..sort((a, b) => a.allDay != b.allDay ? (a.allDay ? -1 : 1) : a.start.compareTo(b.start));
        final wide = MediaQuery.sizeOf(context).width >= 900;
        final read = g.monthReadAt(_month);
        final month = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _MonthBar(
            month: _month,
            loading: _loading,
            onPrevious: () => _flip(-1),
            onNext: () => _flip(1),
            onToday: () => _show(now),
          ),
          MonthGrid(
            month: _month,
            selected: _day,
            today: now,
            events: events,
            onSelect: _show,
            onSwipe: _flip,
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 13))),
          if (g.calendarConnected && _error == null && read != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Read from Google ${Fmt.relative(read)}', style: Neon.muted(context, size: 11.5), textAlign: TextAlign.center),
            ),
        ]);
        final day = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(DateFormat('EEEE d MMMM').format(_day), style: Neon.heading(context, size: 16))),
            if (g.calendarWritable) TextButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add, size: 18), label: const Text('Add')),
          ]),
          const SizedBox(height: 4),
          if (!g.calendarConnected)
            const SizedBox.shrink()
          else if (dayEvents.isEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('No events', style: Neon.muted(context, size: 13.5)))
          else
            for (final e in dayEvents) _EventTile(event: e, onTap: () => _details(e)),
          // 1.6.0: the tasks due that day.
          for (final t in tasks.where((t) => t.due != null && _sameDay(t.due!, _day))) _TaskTile(task: t, now: now),
        ]);
        final tasksPanel = _TasksPanel(
          key: const ValueKey('tasks'),
          tasks: tasks,
          now: now,
          connected: g.tasksConnected,
          signedIn: s.signedIn,
          onRefresh: () => unawaited(g.refresh(force: true)),
        );
        return PageScaffold(
          scrollUnderBar: true,
          leading: hiddenPageBack(context),
          title: 'Calendar',
          subtitle: g.calendarConnected ? 'Your Google Calendar' : 'Google Calendar',
          actions: [
            if (g.calendarConnected) IconButton(tooltip: 'Read again', icon: const Icon(Icons.refresh), onPressed: _loading ? null : () => unawaited(_load(force: true))),
            if (g.calendarWritable) FilledButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add, size: 18), label: const Text('Event')),
          ],
          body: ListView(
            controller: _scroll,
            padding: pagePadding(context),
            children: [
              _ConnectNote(status: s, connected: g.calendarConnected, writable: g.calendarWritable, onConnect: () => unawaited(g.connect().then((_) => _load(force: true)))),
              if (_tasksFirst) ...[tasksPanel, const SizedBox(height: 14)],
              if (wide)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(flex: 3, child: month),
                  const SizedBox(width: 24),
                  Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [day, if (!_tasksFirst) ...[const SizedBox(height: 14), tasksPanel]])),
                ])
              else ...[
                month,
                const SizedBox(height: 14),
                day,
                if (!_tasksFirst) ...[const SizedBox(height: 14), tasksPanel],
              ],
            ],
          ),
        );
      },
    );
  }
}

/// What is missing before the page can show (or change) events.
class _ConnectNote extends StatelessWidget {
  const _ConnectNote({required this.status, required this.connected, required this.writable, required this.onConnect});
  final GoogleDataStatus status;
  final bool connected;
  final bool writable;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final s = status;
    if (writable) {
      return s.error == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(s.error!, style: const TextStyle(color: AppColors.danger)));
    }
    final String text;
    Widget? button;
    if (!s.available) {
      text = 'This copy of HomeOps was built without the Google sign-in, so it cannot reach Google Calendar.';
    } else if (!s.signedIn) {
      text = 'Sign in to Google first (Settings → Accounts → Sync), then connect the calendar here.';
      final shell = ShellController.maybeOf(context);
      if (shell != null) button = OutlinedButton(onPressed: () => shell.select(AppSection.settings), child: const Text('Open Settings'));
    } else if (!connected) {
      text = 'Connect Google Calendar to see your events here and add new ones. The browser opens: choose your account and tick the Calendar and Tasks boxes.';
      button = FilledButton.icon(onPressed: s.busy ? null : onConnect, icon: const Icon(Icons.link, size: 18), label: const Text('Connect'));
    } else {
      text = 'HomeOps can read your calendar. To add and change events here, allow it once (the browser opens: tick the Calendar box). Do this once on each device.';
      button = FilledButton.icon(onPressed: s.busy ? null : onConnect, icon: const Icon(Icons.edit_calendar_outlined, size: 18), label: const Text('Allow changes'));
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: NeonCard(
        color: Neon.cyan,
        tint: 0.05,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text, style: const TextStyle(fontSize: 13.5)),
          if (s.error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(s.error!, style: const TextStyle(color: AppColors.danger, fontSize: 13))),
          if (button != null || s.busy)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                ?button,
                if (s.busy) const Padding(padding: EdgeInsets.only(left: 12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _MonthBar extends StatelessWidget {
  const _MonthBar({required this.month, required this.loading, required this.onPrevious, required this.onNext, required this.onToday});
  final DateTime month;
  final bool loading;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) => Row(children: [
        IconButton(tooltip: 'Previous month', icon: const Icon(Icons.chevron_left), onPressed: onPrevious),
        Expanded(
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(child: Text(DateFormat('MMMM y').format(month), style: Neon.heading(context, size: 17), overflow: TextOverflow.ellipsis)),
            if (loading) const Padding(padding: EdgeInsets.only(left: 10), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
          ]),
        ),
        TextButton(onPressed: onToday, child: const Text('Today')),
        IconButton(tooltip: 'Next month', icon: const Icon(Icons.chevron_right), onPressed: onNext),
      ]);
}

/// The month as a grid of days, weeks starting on the device's first day
/// of the week; a dot for each event of a day (up to three).
class MonthGrid extends StatelessWidget {
  const MonthGrid({super.key, required this.month, required this.selected, required this.today, required this.events, required this.onSelect, this.onSwipe});
  final DateTime month;
  final DateTime selected;
  final DateTime today;
  final List<CalendarEvent> events;
  final ValueChanged<DateTime> onSelect;

  /// -1 / +1: a swipe to the previous / next month.
  final ValueChanged<int>? onSwipe;

  @override
  Widget build(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    final firstDay = loc.firstDayOfWeekIndex; // 0 = Sunday
    final first = DateTime(month.year, month.month, 1);
    final lead = (first.weekday % 7 - firstDay + 7) % 7;
    final days = DateTime(month.year, month.month + 1, 0).day;
    final weeks = ((lead + days) / 7).ceil();
    bool same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
    final theme = Theme.of(context);
    return GestureDetector(
      onHorizontalDragEnd: onSwipe == null
          ? null
          : (d) {
              final v = d.primaryVelocity ?? 0;
              if (v.abs() > 300) onSwipe!(v < 0 ? 1 : -1);
            },
      child: Column(children: [
        Row(children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Center(
                child: Text(loc.narrowWeekdays[(firstDay + i) % 7], style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
            ),
        ]),
        const SizedBox(height: 4),
        for (var w = 0; w < weeks; w++)
          Row(children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Builder(builder: (context) {
                  final day = DateTime(month.year, month.month, 1 - lead + w * 7 + i);
                  return _DayCell(
                    day: day,
                    inMonth: day.month == month.month,
                    today: same(day, today),
                    selected: same(day, selected),
                    count: events.where((e) => e.onDay(day)).length,
                    onTap: () => onSelect(day),
                  );
                }),
              ),
          ]),
      ]),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.day, required this.inMonth, required this.today, required this.selected, required this.count, required this.onTap});
  final DateTime day;
  final bool inMonth;
  final bool today;
  final bool selected;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final fg = selected
        ? theme.colorScheme.onPrimary
        : (inMonth ? theme.colorScheme.onSurface : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.55));
    final label = [
      DateFormat('EEEE d MMMM').format(day),
      if (count > 0) '$count event${count == 1 ? '' : 's'}',
      if (today) 'today',
    ].join(', ');
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          height: 50,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? primary : null,
                border: today && !selected ? Border.all(color: primary, width: 1.6) : null,
              ),
              child: Text('${day.day}', style: TextStyle(fontSize: 14.5, fontWeight: today || selected ? FontWeight.w700 : FontWeight.w400, color: fg)),
            ),
            const SizedBox(height: 3),
            SizedBox(
              height: 5,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 0; i < math.min(count, 3); i++)
                  Container(
                    width: 5,
                    height: 5,
                    margin: const EdgeInsets.symmetric(horizontal: 1),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: Neon.cyan.withValues(alpha: inMonth ? 1 : 0.45)),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.event, required this.onTap});
  final CalendarEvent event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final e = event;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: NeonCard(
        color: Neon.cyan,
        tint: 0.04,
        padding: EdgeInsets.zero,
        child: ListTile(
          onTap: onTap,
          leading: Icon(e.allDay ? Icons.today_outlined : Icons.schedule, color: Neon.cyan),
          title: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text([eventWhen(e), if (e.location.isNotEmpty) e.location].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: e.recurring ? const Tooltip(message: 'Repeats', child: Icon(Icons.repeat, size: 18)) : null,
        ),
      ),
    );
  }
}

/// The event editor. Returns the day of the saved event (null: nothing
/// saved). With [event], that event is changed; otherwise a new one is
/// added on [day].
Future<DateTime?> showEventEditor(BuildContext context, WidgetRef ref, {CalendarEvent? event, required DateTime day}) {
  return showDialog<DateTime>(context: context, builder: (_) => _EventEditor(ref: ref, event: event, day: day));
}

/// Where a new event on [day] starts: today the next full hour, another day
/// 9:00 AM. 1.7.0: after 23:00 the next full hour would be tomorrow, so it
/// starts at 23:00 and stays on the day that was chosen.
DateTime newEventStart(DateTime day, DateTime now) {
  if (!_sameDay(day, now)) return DateTime(day.year, day.month, day.day, 9);
  return DateTime(now.year, now.month, now.day, now.hour < 23 ? now.hour + 1 : 23);
}

class _EventEditor extends StatefulWidget {
  const _EventEditor({required this.ref, required this.event, required this.day});
  final WidgetRef ref;
  final CalendarEvent? event;
  final DateTime day;

  @override
  State<_EventEditor> createState() => _EventEditorState();
}

class _EventEditorState extends State<_EventEditor> {
  late EventDraft _d = widget.event == null ? _fresh() : EventDraft.of(widget.event!);
  late final _title = TextEditingController(text: _d.title);
  late final _location = TextEditingController(text: _d.location);
  late final _notes = TextEditingController(text: _d.description);
  bool _saving = false;
  String? _error;

  /// A new event: see [newEventStart], for an hour.
  EventDraft _fresh() {
    final start = newEventStart(widget.day, DateTime.now());
    return EventDraft(title: '', start: start, end: start.add(const Duration(hours: 1)));
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDate(DateTime initial) => showDatePicker(context: context, initialDate: initial, firstDate: DateTime(2000), lastDate: DateTime(2100, 12, 31));

  Future<TimeOfDay?> _pickTime(DateTime initial) => showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(initial),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: Fmt.use24h), child: child!),
      );

  Future<void> _startDate() async {
    final p = await _pickDate(_d.start);
    if (p == null) return;
    final start = DateTime(p.year, p.month, p.day, _d.start.hour, _d.start.minute);
    // The end moves along: same length (timed) or same number of days.
    if (_d.allDay) {
      final days = (_d.lastDay.difference(DateTime(_d.start.year, _d.start.month, _d.start.day)).inHours / 24).round();
      setState(() => _d = _d.copyWith(start: start, end: DateTime(p.year, p.month, p.day + days)));
    } else {
      setState(() => _d = _d.copyWith(start: start, end: start.add(_d.end.difference(_d.start))));
    }
  }

  Future<void> _startTime() async {
    final t = await _pickTime(_d.start);
    if (t == null) return;
    final length = _d.end.difference(_d.start);
    final start = DateTime(_d.start.year, _d.start.month, _d.start.day, t.hour, t.minute);
    setState(() => _d = _d.copyWith(start: start, end: start.add(length.isNegative ? const Duration(hours: 1) : length)));
  }

  Future<void> _endDate() async {
    final p = await _pickDate(_d.end);
    if (p == null) return;
    setState(() => _d = _d.copyWith(end: DateTime(p.year, p.month, p.day, _d.end.hour, _d.end.minute)));
  }

  Future<void> _endTime() async {
    final t = await _pickTime(_d.end);
    if (t == null) return;
    setState(() => _d = _d.copyWith(end: DateTime(_d.end.year, _d.end.month, _d.end.day, t.hour, t.minute)));
  }

  Future<void> _save() async {
    final d = _d.copyWith(title: _title.text, location: _location.text, description: _notes.text);
    final problem = d.problem;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final g = widget.ref.read(servicesProvider).google;
    try {
      final old = widget.event;
      if (old == null) {
        await g.createEvent(d);
      } else {
        await g.updateEvent(old, d);
      }
      if (!mounted) return;
      showSnack(context, 'Saved in Google Calendar');
      Navigator.of(context).pop(DateTime(d.start.year, d.start.month, d.start.day));
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    String date(DateTime t) => DateFormat('EEE d MMM y').format(t);
    return AlertDialog(
      title: Text(widget.event == null ? 'New event' : 'Edit event'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _title, autofocus: widget.event == null, decoration: const InputDecoration(labelText: 'Title'), maxLength: 200, textCapitalization: TextCapitalization.sentences),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('All day'),
              value: d.allDay,
              onChanged: (v) => setState(() => _d = d.copyWith(allDay: v, end: v ? DateTime(d.start.year, d.start.month, d.start.day) : d.start.add(const Duration(hours: 1)))),
            ),
            Text('Starts', style: Theme.of(context).textTheme.labelLarge),
            Wrap(spacing: 8, children: [
              OutlinedButton(onPressed: _saving ? null : _startDate, child: Text(date(d.start))),
              if (!d.allDay) OutlinedButton(onPressed: _saving ? null : _startTime, child: Text(Fmt.clock(d.start))),
            ]),
            const SizedBox(height: 8),
            Text(d.allDay ? 'Last day' : 'Ends', style: Theme.of(context).textTheme.labelLarge),
            Wrap(spacing: 8, children: [
              OutlinedButton(onPressed: _saving ? null : _endDate, child: Text(date(d.allDay ? d.lastDay : d.end))),
              if (!d.allDay) OutlinedButton(onPressed: _saving ? null : _endTime, child: Text(Fmt.clock(d.end))),
            ]),
            const SizedBox(height: 8),
            TextField(controller: _location, decoration: const InputDecoration(labelText: 'Place (optional)'), maxLength: 300),
            TextField(controller: _notes, decoration: const InputDecoration(labelText: 'Notes (optional)'), minLines: 1, maxLines: 5, maxLength: 4000),
            if (widget.event?.recurring ?? false) Text('This is one occurrence of a repeating event; only this one changes.', style: Neon.muted(context, size: 12.5)),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save'),
        ),
      ],
    );
  }
}

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// When a task is due, in words: "Today", "Tomorrow", "Overdue · Mon 30 Nov",
/// "Wed 3 Dec".
String taskDue(TaskItem t, DateTime now) {
  final d = t.due;
  if (d == null) return 'No date';
  final today = DateTime(now.year, now.month, now.day);
  if (_sameDay(d, today)) return 'Today';
  if (_sameDay(d, DateTime(today.year, today.month, today.day + 1))) return 'Tomorrow';
  final text = DateFormat(d.year == now.year ? 'EEE d MMM' : 'EEE d MMM y').format(d);
  return d.isBefore(today) ? 'Overdue · $text' : text;
}

/// The open tasks in groups (1.6.0): overdue, today, later (by date), and
/// without a date. Read only: they are ticked off in Google Tasks.
class _TasksPanel extends StatelessWidget {
  const _TasksPanel({super.key, required this.tasks, required this.now, required this.connected, required this.signedIn, required this.onRefresh});
  final List<TaskItem> tasks;
  final DateTime now;
  final bool connected;
  final bool signedIn;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final today = DateTime(now.year, now.month, now.day);
    final dated = tasks.where((t) => t.due != null).toList()..sort((a, b) => a.due!.compareTo(b.due!));
    final groups = <(String, List<TaskItem>)>[
      ('Overdue', [for (final t in dated) if (t.due!.isBefore(today)) t]),
      ('Today', [for (final t in dated) if (_sameDay(t.due!, today)) t]),
      ('Later', [for (final t in dated) if (t.due!.isAfter(today) && !_sameDay(t.due!, today)) t]),
      ('No date', [for (final t in tasks) if (t.due == null) t]),
    ];
    return NeonCard(
      color: Neon.cyan,
      tint: 0.04,
      title: 'Tasks',
      icon: Icons.checklist,
      value: connected ? '${tasks.length}' : null,
      actions: [
        if (connected) IconButton(tooltip: 'Read the tasks again', visualDensity: VisualDensity.compact, icon: const Icon(Icons.refresh, size: 18), onPressed: onRefresh),
      ],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!connected)
          Text(
            signedIn
                ? 'Google Tasks is not connected: tap Connect above and tick the Tasks box in the browser.'
                : 'Sign in to Google first (Settings → Accounts → Sync), then connect Calendar and Tasks here.',
            style: Neon.muted(context, size: 13),
          )
        else if (tasks.isEmpty)
          Text('No open tasks.', style: Neon.muted(context, size: 13.5))
        else
          for (final (name, list) in groups)
            if (list.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 2),
                child: Text(
                  '$name · ${list.length}',
                  style: Neon.heading(context, size: 13, color: name == 'Overdue' ? AppColors.warning : null),
                ),
              ),
              for (final t in list) _TaskTile(task: t, now: now),
            ],
        if (connected) ...[
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: Text('Tick tasks off in Google Tasks; HomeOps reads them.', style: Neon.muted(context, size: 11.5))),
            TextButton.icon(
              onPressed: () => unawaited(launchUrl(Uri.parse('https://tasks.google.com/'), mode: LaunchMode.externalApplication)),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Google Tasks'),
            ),
          ]),
        ],
      ]),
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.task, required this.now});
  final TaskItem task;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final due = taskDue(task, now);
    final overdue = due.startsWith('Overdue');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.radio_button_unchecked, size: 18, color: overdue ? AppColors.warning : Neon.cyan),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(task.title, style: const TextStyle(fontSize: 14)),
            Text('Task · $due', style: overdue ? Neon.muted(context, size: 12).copyWith(color: AppColors.warning) : Neon.muted(context, size: 12)),
          ]),
        ),
      ]),
    );
  }
}
