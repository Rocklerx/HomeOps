import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/users.dart' show Perm;
import '../../models/connection.dart';
import '../../services/companion/companion_engine.dart';
import '../../services/home/home_models.dart';
import '../../services/weather/weather.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'medication_screen.dart';
import 'today_card.dart';
import 'weather_screen.dart';
import '../../core/formatters.dart';

Color backupColor(BackupHealth h) => switch (h) {
      BackupHealth.ok => AppColors.success,
      BackupHealth.running => AppColors.info,
      BackupHealth.failed => AppColors.danger,
      BackupHealth.overdue => AppColors.warning,
      BackupHealth.unknown => AppColors.neutral,
    };

String backupLabel(BackupHealth h) => switch (h) {
      BackupHealth.ok => 'OK',
      BackupHealth.running => 'Running',
      BackupHealth.failed => 'Failed',
      BackupHealth.overdue => 'Overdue',
      BackupHealth.unknown => 'Unknown',
    };

/// Good morning scene: the day at a glance.
class MorningViewScreen extends ConsumerWidget {
  const MorningViewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    ref.watch(googleCacheTickProvider);
    ref.watch(liveTickProvider);
    ref.watch(backupsTickProvider);
    // 1.6.0: a scene run by another user shows only what that user may see
    // ("google acc data must not leak to guest").
    final me = ref.watch(currentUserProvider);
    final google = me.can(Perm.google);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final f = me.can(Perm.weather) ? services.weather.main?.forecast : null;
    final day = f?.daily.where((d) => d.date.year == now.year && d.date.month == now.month && d.date.day == now.day).firstOrNull;
    final g = services.google;
    final events = !google ? const <CalendarEvent>[] : [for (final e in g.events()) if (e.start.isBefore(today.add(const Duration(days: 1))) && (e.end ?? e.start).isAfter(now.subtract(const Duration(hours: 1)))) e];
    final tasks = google ? g.openTasks() : const <TaskItem>[];
    final due = [for (final t in tasks) if (t.due != null && t.due!.isBefore(today.add(const Duration(days: 1)))) t];
    final servers = services.servers.all();
    final online = servers.where((s) => services.connections.info(s.id).status == ConnectionStatus.connected).length;
    final backups = me.can(Perm.serversOpen) ? services.backups.statuses().where((b) => b.health != BackupHealth.ok).toList() : const <BackupStatus>[];
    return PageScaffold(
      scrollUnderBar: true,
      title: greetingFor(now.hour),
      subtitle: DateFormat('EEEE d MMMM').format(now),
      body: ListView(
        padding: pagePadding(context),
        children: [
          const TodayCard(),
          const SizedBox(height: 12),
          if (day != null)
            NeonCard(
              title: 'Today',
              icon: weatherIcon(day.code),
              color: Neon.load,
              tint: 0.04,
              child: Text(
                '${WeatherCode.describe(day.code)} · ${fmtTemp(day.tempMax)} / ${fmtTemp(day.tempMin)} · rain ${day.rainChance ?? '–'} %${(day.rainMm ?? 0) >= 0.1 ? ', ${fmtMm(day.rainMm)}' : ''}',
                style: Neon.muted(context, size: 14),
              ),
            ),
          if (google) ...[
          const SizedBox(height: 12),
          NeonCard(
            title: 'Calendar',
            icon: Icons.event_outlined,
            color: Theme.of(context).colorScheme.primary,
            tint: 0.04,
            child: !g.calendarConnected
                ? Text('Not connected. Settings → Accounts → Google Calendar and Tasks.', style: Neon.muted(context, size: 13))
                : events.isEmpty
                    ? Text('No more events today.', style: Neon.muted(context, size: 13))
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        for (final e in events)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text('${e.allDay ? 'All day' : Fmt.clock(e.start)}  ${e.title}'),
                          ),
                      ]),
          ),
          const SizedBox(height: 12),
          NeonCard(
            title: 'Tasks',
            icon: Icons.task_alt,
            color: AppColors.teal,
            tint: 0.04,
            value: g.tasksConnected ? '${tasks.length} open' : null,
            child: !g.tasksConnected
                ? Text('Not connected. Settings → Accounts → Google Calendar and Tasks.', style: Neon.muted(context, size: 13))
                : due.isEmpty
                    ? Text('Nothing due today.', style: Neon.muted(context, size: 13))
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        for (final t in due) Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text('• ${t.title}${t.due!.isBefore(today) ? ' (overdue)' : ''}')),
                      ]),
          ),
          ],
          if (me.can(Perm.medicines)) ...[
            const SizedBox(height: 12),
            const MedicationCard(),
          ],
          if (me.can(Perm.serverStatus)) ...[
            const SizedBox(height: 12),
            NeonCard(
              title: 'Servers',
              icon: Icons.dns_outlined,
              color: online == servers.length ? AppColors.success : AppColors.warning,
              tint: 0.04,
              value: '$online of ${servers.length} online',
              // Backups are server details: only for users who may open servers.
              child: !me.can(Perm.serversOpen)
                  ? Text(online == servers.length ? 'All servers are online.' : 'Some servers are offline.', style: Neon.muted(context, size: 13))
                  : backups.isEmpty
                      ? Text('Backups: no problems known.', style: Neon.muted(context, size: 13))
                      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          for (final b in backups) Text('${b.name} on ${b.serverName}: ${backupLabel(b.health)} – ${b.detail}', style: TextStyle(color: backupColor(b.health))),
                        ]),
            ),
          ],
        ],
      ),
    );
  }
}

/// Away scene: is everything as it should be before leaving?
class StatusCheckScreen extends ConsumerWidget {
  const StatusCheckScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    ref.watch(liveTickProvider);
    ref.watch(backupsTickProvider);
    // 1.6.0: only what the user on this device may see.
    final me = ref.watch(currentUserProvider);
    final home = services.home;
    return ListenableBuilder(
      listenable: Listenable.merge([home.status, home.tick]),
      builder: (context, _) {
        final devices = me.can(Perm.devices) ? home.visibleDevices() : const <HomeDevice>[];
        final stillOn = [for (final d in devices) if (d.kind.switchable && (home.entity(d.entityId)?.isOn ?? false)) d];
        final backups = me.can(Perm.serversOpen) ? services.backups.statuses() : const <BackupStatus>[];
        final speakers = [
          for (final d in home.visibleDevices())
            if ((d.kind == DeviceKind.echo && me.can(Perm.echo)) || (d.kind == DeviceKind.appletv && me.can(Perm.appleTv))) d,
        ];
        final homeShown = me.can(Perm.devices) || speakers.isNotEmpty;
        return PageScaffold(
          scrollUnderBar: true,
          title: 'Status',
          subtitle: 'Servers, backups and devices',
          body: ListView(
            padding: pagePadding(context),
            children: [
              if (me.can(Perm.serverStatus)) ...[
                const SectionHeader(title: 'Servers', icon: Icons.dns_outlined),
                for (final s in services.servers.all())
                  ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(s.name), trailing: StatusBadge(status: services.connections.info(s.id).status, compact: true)),
              ],
              if (backups.isNotEmpty) ...[
                const SizedBox(height: 12),
                const SectionHeader(title: 'Backups', icon: Icons.backup_outlined),
                for (final b in backups)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${b.name} · ${b.serverName}'),
                    subtitle: Text(b.detail),
                    trailing: Pill(label: backupLabel(b.health), color: backupColor(b.health), compact: true),
                  ),
              ],
              if (homeShown) ...[
              const SizedBox(height: 12),
              SectionHeader(title: 'Home', icon: Icons.home_outlined, subtitle: home.status.value.label),
              if (home.status.value.connected) ...[
                if (me.can(Perm.devices))
                  Text(stillOn.isEmpty ? 'All devices are off.' : 'Still on: ${stillOn.map((d) => '${home.nameOf(d)}${d.essential ? ' (essential)' : ''}').join(', ')}',
                      style: TextStyle(color: stillOn.any((d) => !d.essential) ? AppColors.warning : AppColors.success)),
                for (final d in speakers)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(home.nameOf(d)),
                    trailing: Text(_availability(home.entity(d.entityId)?.state, d.ping == null ? null : home.entity(d.ping!)?.state)),
                  ),
              ],
              ],
            ],
          ),
        );
      },
    );
  }

  static String _availability(String? state, String? ping) {
    if (ping != null) return ping == 'on' ? 'Online' : (ping == 'off' ? 'Offline' : 'Unknown');
    if (state == null) return 'Not in Home Assistant';
    return state == 'unavailable' ? 'Not reachable' : 'Available';
  }
}
