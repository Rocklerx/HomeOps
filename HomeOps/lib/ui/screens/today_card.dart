import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/users.dart' show Perm;
import '../../services/companion/companion_engine.dart' show GreetingLine;
import '../../services/companion/companion_models.dart';
import '../../services/home/home_models.dart';
import '../../services/weather/weather.dart';
import '../../services/weather/weather_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../widgets/clock_widgets.dart';
import 'calendar_screen.dart' show openCalendar;
import 'home_screen.dart';
import 'medication_screen.dart' show MedicineRow;
import 'sleep_screen.dart' show SleepRow;
import 'scene_sheet.dart';
import 'weather_screen.dart';
import '../../core/formatters.dart';

/// "Good morning" for [hour].
String greetingFor(int hour) {
  if (hour >= 5 && hour < 12) return 'Good morning';
  if (hour >= 12 && hour < 17) return 'Good afternoon';
  if (hour >= 17 && hour < 22) return 'Good evening';
  return 'Good night';
}

/// Top of the start page: greeting and date, the weather at the main place
/// with the next rain, and what is coming up today.
class TodayCard extends ConsumerWidget {
  const TodayCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(liveTickProvider);
    final services = ref.watch(servicesProvider);
    final clock = ref.watch(settingsProvider.select((s) => s.clockWidgets));
    // 1.5.0: the medicine log is a row of this card (smaller than its own card).
    final medicines = ref.watch(settingsProvider.select((s) => s.medicationCard));
    final now = DateTime.now();
    // 1.5.1 (owner): the friendly messages (Good morning, Have a nice day,
    // Remember to eat dinner, Good night) are the greeting itself, not
    // notifications; with no such message now, "Good afternoon" and the like.
    // 1.6.0: what this user may see. The greeting's line can name medicines
    // and events, so a user without messages gets the plain greeting.
    final me = ref.watch(currentUserProvider);
    final greeting = ValueListenableBuilder<GreetingLine?>(
      valueListenable: services.companion.greeting,
      builder: (context, given, _) {
        final g = me.can(Perm.messages) ? given : null;
        final title = g?.title ?? greetingFor(now.hour);
        final body = g?.body ?? '';
        final details = body.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(body, style: Neon.muted(context, size: 12), maxLines: 3, overflow: TextOverflow.ellipsis),
              );
        if (!clock) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('$title · ${DateFormat('EEE d MMM').format(now)}', style: Neon.heading(context, size: 16)),
            ?details,
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(title, style: Neon.heading(context, size: 16), maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(DateFormat('EEEE d MMMM').format(now), style: Neon.muted(context, size: 12.5), maxLines: 1, overflow: TextOverflow.ellipsis),
          ?details,
        ]);
      },
    );
    // With the clock and calendar (1.4.0) the date is in the calendar, so the
    // card is hardly taller than before.
    final header = clock && me.can(Perm.clock)
        ? Row(children: [
            AnalogClockFace(onTap: () => openNightClock(context)),
            const SizedBox(width: 8),
            // The date for everyone allowed the clock; the calendar behind it
            // (Google) only for those allowed Google.
            CalendarTile(date: now, onTap: me.can(Perm.google) ? () => openCalendar(context) : () {}),
            const SizedBox(width: 12),
            Expanded(child: greeting),
          ])
        : greeting;
    return ValueListenableBuilder<List<PlaceWeather>>(
      valueListenable: services.weather.state,
      builder: (context, places, _) {
        final main = places.firstOrNull;
        final f = main?.forecast;
        final c = f?.current;
        final rain = f == null ? null : rainLine(f);
        final shell = ShellController.maybeOf(context);
        return NeonCard(
          color: Neon.load,
          tint: 0.045,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: 8),
              if (me.can(Perm.weather))
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: shell == null ? null : () => shell.select(AppSection.weather),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: main == null
                      ? Row(
                          children: [
                            const Icon(Icons.add_location_alt_outlined, size: 20, color: Neon.load),
                            const SizedBox(width: 8),
                            Expanded(child: Text('Add your places to see the weather here', style: Neon.muted(context, size: 13))),
                          ],
                        )
                      : Row(
                          children: [
                            Icon(weatherIcon(c?.code, day: c?.isDay ?? true), size: 26, color: weatherColor(c?.code, day: c?.isDay ?? true)),
                            const SizedBox(width: 10),
                            Text(fmtTemp(c?.temperature), style: Neon.value(context, size: 22, weight: FontWeight.w600)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    f == null ? (main.error ?? 'Loading the forecast…') : '${WeatherCode.describe(c?.code)} · ${main.place.name}',
                                    style: Neon.muted(context, size: 13),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (rain != null)
                                    Text(rain, style: Neon.heading(context, size: 13, color: Neon.network), maxLines: 2, overflow: TextOverflow.ellipsis),
                                ],
                              ),
                            ),
                          ],
                        ),
                ),
              ),
              if (me.can(Perm.messages))
              ValueListenableBuilder<List<AppMessage>>(
                valueListenable: services.companion.open,
                builder: (context, open, _) {
                  final waiting = open.where((m) => m.state == MessageState.active).toList();
                  final next = services.companion.upcomingToday().firstOrNull;
                  if (waiting.isEmpty && next == null) return const SizedBox.shrink();
                  return InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: shell == null ? null : () => shell.select(AppSection.messages),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Icon(waiting.isEmpty ? Icons.schedule : Icons.notifications_active_outlined, size: 18, color: waiting.any((m) => m.important) ? Neon.thermal : Neon.cyan),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              [
                                if (waiting.isNotEmpty) '${waiting.length} reminder${waiting.length == 1 ? '' : 's'} waiting',
                                if (next != null) 'Next: ${next.title} ${Fmt.clock(next.dueAt)}',
                              ].join(' · '),
                              style: Neon.muted(context, size: 13),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              if (medicines && me.can(Perm.medicines)) const Padding(padding: EdgeInsets.only(top: 6), child: MedicineRow()),
              // 1.5.0: last night from Apple Health (when the iPhone records it).
              if (me.can(Perm.medicines)) const SleepRow(),
              const _TodayExtras(),
            ],
          ),
        );
      },
    );
  }
}

/// Calendar and tasks, scenes and the Apple TV apps (when set up).
class _TodayExtras extends ConsumerWidget {
  const _TodayExtras();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    ref.watch(googleCacheTickProvider);
    // 1.6.0: Google's events and tasks never for a user without Google;
    // scenes and the Apple TV only when allowed.
    final me = ref.watch(currentUserProvider);
    final hasScenes = me.can(Perm.scenesOverview) && (ref.watch(scenesProvider).value ?? const []).any((s) => s.enabled);
    final g = services.google;
    final google = me.can(Perm.google);
    final now = DateTime.now();
    final next = google ? g.nextEvent() : null;
    final dayEnd = DateTime(now.year, now.month, now.day + 1);
    final due = google ? g.openTasks().where((t) => t.due != null && t.due!.isBefore(dayEnd)).length : 0;
    final parts = [
      if (g.calendarConnected && google)
        next == null
            ? 'No upcoming events'
            : 'Next: ${next.start.day == now.day ? Fmt.clock(next.start) : Fmt.dateClock('EEE', next.start)} ${next.title}',
      if (g.tasksConnected) due == 0 ? 'No tasks due today' : '$due task${due == 1 ? '' : 's'} due today',
    ];
    final home = services.home;
    return ListenableBuilder(
      listenable: Listenable.merge([home.status, home.tick]),
      builder: (context, _) {
        final tv = home.status.value.connected && me.can(Perm.appleTvOverview) ? home.visibleDevices(kind: DeviceKind.appletv).firstOrNull : null;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (parts.isNotEmpty)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              // 1.6.0: with tasks due, the Calendar page opens at the tasks.
              onTap: g.calendarConnected || g.tasksConnected ? () => openCalendar(context, tasks: due > 0 || !g.calendarConnected) : null,
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  const Icon(Icons.event_note_outlined, size: 18, color: Neon.cyan),
                  const SizedBox(width: 8),
                  Expanded(child: Text(parts.join(' · '), style: Neon.muted(context, size: 13), maxLines: 2, overflow: TextOverflow.ellipsis)),
                ]),
              ),
            ),
          if (hasScenes) const Padding(padding: EdgeInsets.only(top: 10), child: SceneButtons(compact: true)),
          if (tv != null) Padding(padding: const EdgeInsets.only(top: 8), child: AppleTvCard(device: tv, compact: true)),
        ]);
      },
    );
  }
}
