import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/connection.dart';
import '../../models/server.dart';
import '../../state/providers.dart';
import '../screens/messages_screen.dart';
import '../theme.dart';

/// Standard page layout with a title bar and constrained content width.
class PageScaffold extends StatelessWidget {
  const PageScaffold({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    required this.body,
    this.floatingActionButton,
    this.bottom,
    this.leading,
    this.scrollUnderBar = false,
    this.bell = true,
  });

  /// Shows the messages bell in the top bar.
  final bool bell;

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget body;
  final Widget? floatingActionButton;
  final PreferredSizeWidget? bottom;
  final Widget? leading;

  /// True when [body] scrolls with [pagePadding] and has nothing fixed at
  /// the bottom: it then runs on under the phone layout's floating glass
  /// bar (and the system navigation bar), and its last item still scrolls
  /// clear of them. Pages with controls fixed at the bottom keep false.
  final bool scrollUnderBar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: leading,
        titleSpacing: Navigator.of(context).canPop() || leading != null ? 0 : 20,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, overflow: TextOverflow.ellipsis),
            if (subtitle != null)
              Text(
                subtitle!,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [if (bell) const MessagesBell(), ...actions, const SizedBox(width: 8)],
        bottom: bottom,
      ),
      floatingActionButton: floatingActionButton,
      // 1.7.0: the look's soft light behind the page (it paints nothing for
      // Neon or when switched off). Always the same Stack: with the light
      // only when there is one, switching it on or off in Settings rebuilt
      // the page, which jumped back to its top (found on the emulator).
      // expand: the page gets the same tight size as without the light.
      body: Stack(fit: StackFit.expand, children: [
        const Positioned.fill(child: LookGlowBackground()),
        SafeArea(top: false, bottom: !scrollUnderBar, child: body),
      ]),
    );
  }
}

/// Page padding: the sides grow with the window width; the bottom also
/// clears whatever floats over the page (the glass bar on phones). Inside a
/// page that keeps its bottom safe area that extra part is zero.
EdgeInsets pagePadding(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  final h = w < 600 ? 12.0 : (w < 1100 ? 20.0 : 28.0);
  return EdgeInsets.fromLTRB(h, 8, h, 24 + MediaQuery.paddingOf(context).bottom);
}

/// Remembers which server the Docker / Services / Files / Monitoring pages
/// show, so switching between sections keeps context.
final selectedServerProvider = NotifierProvider<SelectedServerNotifier, String?>(SelectedServerNotifier.new);

class SelectedServerNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) => state = id;
}

/// Resolves the selected server, falling back to the first online server.
ServerConfig? resolveSelectedServer(WidgetRef ref, List<ServerConfig> servers) {
  if (servers.isEmpty) return null;
  final id = ref.watch(selectedServerProvider);
  final match = servers.where((s) => s.id == id).firstOrNull;
  if (match != null) return match;
  final services = ref.read(servicesProvider);
  return servers.where((s) => services.connections.info(s.id).status == ConnectionStatus.connected).firstOrNull ??
      servers.first;
}

class ServerPicker extends ConsumerWidget {
  const ServerPicker({super.key, required this.servers, required this.selected, this.onChanged});

  final List<ServerConfig> servers;
  final ServerConfig? selected;
  final ValueChanged<ServerConfig>? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    ref.watch(liveTickProvider);
    return PopupMenuButton<ServerConfig>(
      tooltip: 'Choose server',
      onSelected: (s) {
        ref.read(selectedServerProvider.notifier).select(s.id);
        onChanged?.call(s);
      },
      itemBuilder: (_) => [
        for (final s in servers)
          PopupMenuItem(
            value: s,
            child: Row(
              children: [
                _dot(services.connections.info(s.id).status),
                const SizedBox(width: 10),
                Expanded(child: Text(s.name)),
                if (s.id == selected?.id) const Icon(Icons.check, size: 16),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected != null) _dot(services.connections.info(selected!.id).status),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(selected?.name ?? 'Select server', overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
      ),
    );
  }

  static Widget _dot(ConnectionStatus s) {
    final st = StatusStyle.connection(s);
    return Tooltip(message: st.label, child: Icon(st.icon, size: 14, color: st.color));
  }
}
