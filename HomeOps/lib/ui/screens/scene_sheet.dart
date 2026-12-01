import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/app_services.dart';
import '../../services/home/home_models.dart';
import '../../services/home/scene_runner.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../theme.dart';
import 'home_screen.dart';
import 'morning_view.dart';
import 'night_clock.dart';

IconData sceneIcon(String icon) => switch (icon) {
      'morning' => Icons.wb_twilight,
      'movie' => Icons.movie_outlined,
      'night' => Icons.bedtime_outlined,
      'away' => Icons.directions_walk,
      _ => Icons.auto_awesome_outlined,
    };

Color sceneColor(String icon) => switch (icon) {
      'morning' => AppColors.amber,
      'movie' => AppColors.violet,
      'night' => AppColors.info,
      'away' => AppColors.teal,
      _ => AppColors.primary,
    };

/// Runs [scene]: asks first when the scene or one of its devices wants
/// that, then shows every step with its confirmation and offers Undo.
Future<void> runScene(BuildContext context, WidgetRef ref, Scene scene) async {
  final services = ref.read(servicesProvider);
  final plan = services.scenes.plan(scene);
  if (plan.needsConfirmation) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(children: [Icon(sceneIcon(scene.icon), color: sceneColor(scene.icon)), const SizedBox(width: 10), Expanded(child: Text('${scene.name}?'))]),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('This scene will:'),
                const SizedBox(height: 8),
                for (final i in plan.items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(i.skip == null ? Icons.chevron_right : Icons.block, size: 16, color: i.skip == null ? null : AppColors.neutral),
                      const SizedBox(width: 6),
                      Expanded(child: Text(i.skip == null ? i.label : '${i.label} – skipped: ${i.skip}', style: i.skip == null ? null : Neon.muted(ctx, size: 13))),
                    ]),
                  ),
                if (plan.asks.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Asks before switching off: ${plan.asks.join(', ')}', style: const TextStyle(color: AppColors.warning)),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text('Run ${scene.name}')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
  }
  final run = SceneRun(plan);
  final host = UiSceneHost(services, context);
  unawaited(services.scenes.run(run, host));
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SceneRunSheet(run: run, host: host),
  );
  host.sheetClosed(undone: run.undone || run.undoing);
}

/// What scenes change in HomeOps itself. Pages are opened after the run
/// sheet is closed (so they are not hidden under it), never after Undo.
class UiSceneHost implements SceneHost {
  UiSceneHost(this.services, this.context, {this.open = openScenePage});
  final AppServices services;
  final BuildContext context;

  /// Opens a page (replaced in tests).
  final void Function(BuildContext context, String page) open;
  final List<String> _pages = [];
  bool _closed = false;

  @override
  bool get nightMode => services.settings.value.phosphor == 'red';

  @override
  Future<void> setNightMode(bool on) async {
    final s = services.settings.value;
    services.updateSettings(s.copyWith(phosphor: on ? 'red' : 'color'));
  }

  @override
  void showPage(String page) {
    // The sheet was hidden while the scene still ran: open the page now.
    if (_closed) {
      if (context.mounted) open(context, page);
      return;
    }
    _pages.add(page);
  }

  /// The run sheet was closed: opens the last page the scene asked for,
  /// unless the scene was undone (then everything is back as before).
  void sheetClosed({required bool undone}) {
    _closed = true;
    final page = _pages.isEmpty ? null : _pages.last;
    _pages.clear();
    if (undone || page == null || !context.mounted) return;
    open(context, page);
  }
}

/// Opens a page a scene asked for.
void openScenePage(BuildContext context, String page) {
  final nav = Navigator.of(context, rootNavigator: true);
  switch (page) {
    case 'morning':
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const MorningViewScreen())));
    case 'night_clock':
      unawaited(nav.push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => const NightClockScreen())));
    case 'status':
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const StatusCheckScreen())));
    case 'appletv':
      final shell = ShellController.maybeOf(context);
      if (shell != null) {
        shell.select(AppSection.home);
      } else {
        unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const HomeScreen())));
      }
  }
}

class SceneRunSheet extends StatefulWidget {
  const SceneRunSheet({super.key, required this.run, required this.host});
  final SceneRun run;
  final UiSceneHost host;

  @override
  State<SceneRunSheet> createState() => _SceneRunSheetState();
}

class _SceneRunSheetState extends State<SceneRunSheet> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    // Counts the Undo time down.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer(builder: (context, ref, _) {
      final services = ref.read(servicesProvider);
      return ListenableBuilder(
        listenable: widget.run,
        builder: (context, _) {
          final r = widget.run;
          final scene = r.plan.scene;
          final left = r.undoLeft.inSeconds;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(sceneIcon(scene.icon), color: sceneColor(scene.icon)),
                    const SizedBox(width: 10),
                    Expanded(child: Text(scene.name, style: Neon.heading(context, size: 18))),
                    if (r.running || r.undoing) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  ]),
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [for (final i in r.items) _ItemRow(item: i)],
                    ),
                  ),
                  if (r.done) ...[
                    const SizedBox(height: 10),
                    Text(r.summary, style: TextStyle(color: r.summary.startsWith('All') || r.summary.startsWith('Undone: every') ? AppColors.success : AppColors.warning)),
                  ],
                  const SizedBox(height: 12),
                  Row(children: [
                    if (r.canUndo)
                      OutlinedButton.icon(
                        onPressed: () => unawaited(services.scenes.undo(r, widget.host)),
                        icon: const Icon(Icons.undo, size: 18),
                        label: Text('Undo ($left s)'),
                      ),
                    const Spacer(),
                    FilledButton.tonal(onPressed: () => Navigator.of(context).pop(), child: Text(r.done ? 'Close' : 'Hide')),
                  ]),
                ],
              ),
            ),
          );
        },
      );
    });
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item});
  final RunItem item;

  @override
  Widget build(BuildContext context) {
    final (icon, color, text) = switch (item.state) {
      ItemState.waiting => (Icons.schedule, AppColors.neutral, 'Waiting'),
      ItemState.running => (Icons.sync, AppColors.info, 'Waiting for confirmation…'),
      ItemState.confirmed => (Icons.check_circle, AppColors.success, item.message.isEmpty ? 'Confirmed' : item.message),
      ItemState.sent => (Icons.send_outlined, AppColors.info, item.message.isEmpty ? 'Sent' : item.message),
      ItemState.notConfirmed => (Icons.cancel, AppColors.danger, item.message.isEmpty ? 'Not confirmed' : item.message),
      ItemState.failed => (Icons.error, AppColors.danger, item.message),
      ItemState.skipped => (Icons.block, AppColors.neutral, item.message),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        item.state == ItemState.running
            ? const Padding(padding: EdgeInsets.all(2), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
            : Icon(icon, size: 20, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(item.label),
            Text(text, style: TextStyle(fontSize: 12, color: color)),
          ]),
        ),
      ]),
    );
  }
}

/// Round scene buttons (Home page, Today card).
class SceneButtons extends ConsumerWidget {
  const SceneButtons({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scenes = (ref.watch(scenesProvider).value ?? const <Scene>[]).where((s) => s.enabled).toList();
    if (scenes.isEmpty) return const SizedBox.shrink();
    // In "Today": one row that scrolls sideways (1.4.0, calmer start page).
    if (compact) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < scenes.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            ActionChip(
              avatar: Icon(sceneIcon(scenes[i].icon), size: 16, color: sceneColor(scenes[i].icon)),
              label: Text(scenes[i].name),
              onPressed: () => runScene(context, ref, scenes[i]),
            ),
          ],
        ]),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final s in scenes)
          compact
              ? ActionChip(
                  avatar: Icon(sceneIcon(s.icon), size: 16, color: sceneColor(s.icon)),
                  label: Text(s.name),
                  onPressed: () => runScene(context, ref, s),
                )
              : SizedBox(
                  width: 150,
                  child: NeonCard(
                    color: sceneColor(s.icon),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                    onTap: () => runScene(context, ref, s),
                    child: Row(children: [
                      Icon(sceneIcon(s.icon), color: sceneColor(s.icon)),
                      const SizedBox(width: 10),
                      Expanded(child: Text(s.name, style: Neon.heading(context, size: 14), maxLines: 2)),
                      if (s.confirm) Icon(Icons.help_outline, size: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ]),
                  ),
                ),
      ],
    );
  }
}
