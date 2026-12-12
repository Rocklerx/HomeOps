import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/layout_prefs.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../widgets/common.dart';
import 'home_screen.dart' show homeParts;
import 'overview_screen.dart' show overviewParts;

/// Settings → Layout (1.6.0): the order of the tab bar, the menu and the
/// sidebar, and of the parts of the start page and the Home page, with the
/// parts that are shown. The same on all devices (synced).
///
/// Owner: "provide a option to arrange the order of navbar contents to my
/// likings" and "... reorder home page contents (scenes, group, echo,
/// appletv) to my liking of order".
class LayoutSettings extends ConsumerWidget {
  const LayoutSettings({super.key, this.anchor});

  /// Marks a card for the Settings search (1.8.0): 'layout.tabs',
  /// 'layout.overview', 'layout.home'.
  final Widget Function(String id, Widget child)? anchor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(layoutProvider);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final sections = [for (final n in layout.listed([for (final s in AppSection.navOrder) s.name])) AppSection.values.byName(n)];
    void save(LayoutPrefs l) => saveLayout(ref, l);

    Widget card(String id, String title, IconData icon, List<Widget> children, {String? subtitle}) {
      final c = AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [SectionHeader(title: title, icon: icon, subtitle: subtitle), ...children]),
      );
      return Padding(padding: const EdgeInsets.only(bottom: 16), child: anchor?.call(id, c) ?? c);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      card(
        'layout.tabs',
        'Tab bar and menu',
        Icons.view_week_outlined,
        subtitle: 'On a phone the first ${layout.tabCount} are in the tab bar, the others in More. The sidebar (tablet in landscape, computer) shows all of them in this order.',
        [
          Row(children: [
            Expanded(child: Text('In the tab bar: ${layout.tabCount}', style: theme.textTheme.titleSmall)),
            IconButton(
              tooltip: 'One less in the tab bar',
              onPressed: layout.tabCount > LayoutPrefs.minTabs ? () => save(layout.copyWith(tabCount: layout.tabCount - 1)) : null,
              icon: const Icon(Icons.remove_circle_outline),
            ),
            IconButton(
              tooltip: 'One more in the tab bar',
              onPressed: layout.tabCount < LayoutPrefs.maxTabs ? () => save(layout.copyWith(tabCount: layout.tabCount + 1)) : null,
              icon: const Icon(Icons.add_circle_outline),
            ),
          ]),
          ReorderList(
            ids: [for (final s in sections) s.name],
            title: (id) => AppSection.values.byName(id).label,
            icon: (id) => AppSection.values.byName(id).icon,
            note: (id) => sections.indexWhere((s) => s.name == id) < layout.tabCount ? 'Tab bar' : 'More',
            onOrder: (ids) => save(layout.copyWith(nav: ids)),
          ),
        ],
      ),
      for (final (page, title, icon, parts) in [
        ('overview', 'Start page', Icons.dashboard_outlined, overviewParts),
        ('home', 'Home page', Icons.home_outlined, homeParts),
      ])
        card('layout.$page', title, icon, subtitle: 'Top to bottom. Switch a part off to leave it out.', [
          ReorderList(
            ids: layout.order(page, parts.keys.toList()),
            title: (id) => parts[id] ?? id,
            shown: (id) => layout.shows(page, id),
            onShown: (id, v) => save(layout.withPart(page, id, shown: v)),
            onOrder: (ids) => save(layout.withPageOrder(page, ids)),
          ),
        ]),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => save(const LayoutPrefs()),
          icon: const Icon(Icons.restart_alt, size: 18),
          label: const Text('Back to the standard order'),
        ),
      ),
      Text('Your devices share this layout through the sync.', style: muted),
    ]);
  }
}

/// A list the owner puts in order: drag the handle, or tap the arrows (also
/// for screen readers). Optionally a switch per row.
class ReorderList extends StatelessWidget {
  const ReorderList({
    super.key,
    required this.ids,
    required this.title,
    required this.onOrder,
    this.icon,
    this.note,
    this.shown,
    this.onShown,
  });

  final List<String> ids;
  final String Function(String id) title;
  final IconData Function(String id)? icon;
  final String? Function(String id)? note;
  final bool Function(String id)? shown;
  final void Function(String id, bool shown)? onShown;
  final ValueChanged<List<String>> onOrder;

  void _move(int from, int to) {
    if (to < 0 || to >= ids.length || from == to) return;
    final list = [...ids];
    final id = list.removeAt(from);
    list.insert(to, id);
    onOrder(list);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      // The new index already accounts for the removed item.
      onReorderItem: _move,
      children: [
        for (var i = 0; i < ids.length; i++)
          Row(
            key: ValueKey(ids[i]),
            children: [
              ReorderableDragStartListener(
                index: i,
                child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_indicator, size: 20)),
              ),
              if (icon != null) ...[Icon(icon!(ids[i]), size: 18, color: Neon.cyan), const SizedBox(width: 8)],
              Expanded(
                child: Text(
                  title(ids[i]),
                  style: TextStyle(color: shown == null || shown!(ids[i]) ? null : theme.colorScheme.onSurfaceVariant),
                ),
              ),
              if (note?.call(ids[i]) case final n?)
                Padding(padding: const EdgeInsets.only(left: 6), child: Text(n, style: Neon.muted(context, size: 11.5))),
              IconButton(
                tooltip: 'Move ${title(ids[i])} up',
                visualDensity: VisualDensity.compact,
                onPressed: i == 0 ? null : () => _move(i, i - 1),
                icon: const Icon(Icons.arrow_upward, size: 18),
              ),
              IconButton(
                tooltip: 'Move ${title(ids[i])} down',
                visualDensity: VisualDensity.compact,
                onPressed: i == ids.length - 1 ? null : () => _move(i, i + 1),
                icon: const Icon(Icons.arrow_downward, size: 18),
              ),
              if (shown != null)
                Switch(
                  value: shown!(ids[i]),
                  onChanged: onShown == null ? null : (v) => onShown!(ids[i], v),
                ),
            ],
          ),
      ],
    );
  }
}
