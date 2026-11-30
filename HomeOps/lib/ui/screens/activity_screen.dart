import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/activity.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'overview_screen.dart' show activityIcon;

class ActivityScreen extends ConsumerStatefulWidget {
  const ActivityScreen({super.key});

  @override
  ConsumerState<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends ConsumerState<ActivityScreen> {
  ActivityCategory? _category;
  String? _serverId;
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    ref.watch(recentActivityProvider); // rebuild on new entries
    final servers = ref.watch(serversProvider).value ?? const [];
    final entries = services.activity.list(serverId: _serverId, category: _category, limit: 500, search: _search);
    final theme = Theme.of(context);

    return PageScaffold(
      scrollUnderBar: true,
      title: 'Activity',
      subtitle: 'Local log of connections, security events and actions',
      actions: [
        IconButton(
          tooltip: 'Clear activity log',
          icon: const Icon(Icons.delete_sweep_outlined),
          onPressed: () async {
            final ok = await confirmAction(
              context,
              title: 'Clear activity log?',
              message: 'All activity entries on this device will be deleted. This cannot be undone.',
              confirmLabel: 'Clear',
              destructive: true,
            );
            if (ok) {
              services.activity.clear();
              setState(() {});
            }
          },
        ),
      ],
      body: Column(
        children: [
          Padding(
            padding: pagePadding(context).copyWith(bottom: 8),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 260,
                  child: TextField(
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search, size: 18), hintText: 'Search activity'),
                    onChanged: (v) => setState(() => _search = v),
                  ),
                ),
                DropdownButton<String?>(
                  value: _serverId,
                  hint: const Text('All servers'),
                  underline: const SizedBox.shrink(),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('All servers')),
                    for (final s in servers) DropdownMenuItem(value: s.id, child: Text(s.name)),
                  ],
                  onChanged: (v) => setState(() => _serverId = v),
                ),
                DropdownButton<ActivityCategory?>(
                  value: _category,
                  hint: const Text('All categories'),
                  underline: const SizedBox.shrink(),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('All categories')),
                    for (final c in ActivityCategory.values) DropdownMenuItem(value: c, child: Text(c.label)),
                  ],
                  onChanged: (v) => setState(() => _category = v),
                ),
                Text('${entries.length} entries', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          Expanded(
            child: entries.isEmpty
                ? const EmptyState(icon: Icons.history, title: 'No activity', message: 'Actions you take and connection events appear here.')
                : ListView.separated(
                    padding: pagePadding(context).copyWith(top: 0),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (_, i) => ActivityTile(entry: entries[i]),
                  ),
          ),
        ],
      ),
    );
  }
}

class ActivityTile extends StatelessWidget {
  const ActivityTile({super.key, required this.entry, this.dense = false});
  final ActivityEntry entry;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (color, label, icon) = switch (entry.outcome) {
      ActivityOutcome.success => (AppColors.success, 'Success', Icons.check_circle_outline),
      ActivityOutcome.failure => (AppColors.danger, 'Failed', Icons.error_outline),
      ActivityOutcome.warning => (AppColors.warning, 'Warning', Icons.warning_amber),
      ActivityOutcome.info => (AppColors.info, 'Info', Icons.info_outline),
    };
    return ListTile(
      contentPadding: dense ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 8),
      leading: Tooltip(
        message: '${entry.category.label} · $label',
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(activityIcon(entry.category), color: theme.colorScheme.onSurfaceVariant),
            Positioned(right: -4, bottom: -4, child: Icon(icon, size: 13, color: color)),
          ],
        ),
      ),
      title: Text(
        [entry.action, if (entry.target != null && entry.target!.isNotEmpty) entry.target].join(' · '),
        maxLines: dense ? 1 : 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (entry.serverName != null) entry.serverName!,
          dense ? Fmt.relative(entry.time) : Fmt.dateTime(entry.time),
          if (!dense && entry.message != null && entry.message!.isNotEmpty) entry.message!,
        ].join(' · '),
        maxLines: dense ? 1 : 3,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: dense ? null : Pill(label: label, color: color, compact: true),
    );
  }
}
