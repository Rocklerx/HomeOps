import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/google/google_data.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../../core/formatters.dart';

/// Settings: Google Calendar (primary calendar; events can be added and
/// changed on the Calendar page since 1.5.0) and Google Tasks (read only)
/// for the Today card, the Calendar page and the event / task reminders.
class GoogleDataPanel extends ConsumerWidget {
  const GoogleDataPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    final g = services.google;
    ref.watch(googleCacheTickProvider);
    return ValueListenableBuilder<GoogleDataStatus>(
      valueListenable: g.status,
      builder: (context, s, _) {
        final theme = Theme.of(context);
        final events = g.events().length;
        final tasks = g.openTasks().length;
        return AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionHeader(
                title: 'Google Calendar and Tasks',
                icon: Icons.event_note_outlined,
                subtitle: 'Your primary calendar and open tasks, for "Today", the Calendar page and the event and task reminders. '
                    'Events you add or change on the Calendar page are saved in Google Calendar; tasks are read only. What is read stays on this device.',
              ),
              if (!s.available)
                const Text('This build has no Google sign-in.')
              else if (!s.signedIn)
                const Text('Sign in to Google in "Sync" above first.')
              else ...[
                Text(
                  !s.connected
                      ? (s.off ? 'Turned off on this device.' : 'Not connected yet.')
                      : [
                          if (s.calendar) 'Calendar: $events event${events == 1 ? '' : 's'}',
                          if (s.tasks) 'Tasks: $tasks open',
                          if (s.lastRead != null) 'read ${Fmt.dateClock('d MMM,', s.lastRead!)}',
                        ].join(' · '),
                ),
                if (s.connected && (!s.calendar || !s.tasks))
                  Text(
                    'Google allowed only ${s.calendar ? 'Calendar' : 'Tasks'}. Press "Connect" again and tick both boxes to use the other too.',
                    style: const TextStyle(color: AppColors.warning),
                  )
                else if (s.connected && !s.calendarWrite)
                  Text(
                    'Calendar is read only on this device (connected before 1.5.0). Press "Allow changes" to add and change events on the Calendar page.',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                if (s.error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(s.error!, style: const TextStyle(color: AppColors.danger))),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  if (!s.connected || !s.calendar || !s.tasks || !s.calendarWrite)
                    FilledButton.icon(
                      onPressed: s.busy ? null : () => unawaited(g.connect()),
                      icon: const Icon(Icons.link, size: 18),
                      label: Text(s.connected && s.calendar && s.tasks ? 'Allow changes' : 'Connect'),
                    ),
                  if (s.connected)
                    OutlinedButton.icon(
                      onPressed: s.busy ? null : () => unawaited(g.refresh(force: true)),
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Read now'),
                    ),
                  if (s.connected)
                    TextButton(
                      onPressed: s.busy ? null : g.stop,
                      child: const Text('Stop using on this device'),
                    ),
                  if (s.busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
                ]),
                const SizedBox(height: 6),
                Text(
                  'Needs the Google Calendar API and the Google Tasks API turned on in your Google Cloud project (see the setup guide).',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
