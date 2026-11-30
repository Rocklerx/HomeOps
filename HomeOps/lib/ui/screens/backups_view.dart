import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/connection.dart';
import '../../models/server.dart';
import '../../services/backup/backup_checks.dart';
import '../../services/companion/companion_engine.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'morning_view.dart';
import '../../core/formatters.dart';

/// Backups of one server: the jobs the user watches with their last check,
/// and "Find backups" (read only: services, timers and status files).
class BackupsView extends ConsumerStatefulWidget {
  const BackupsView({super.key, required this.server});
  final ServerConfig server;

  @override
  ConsumerState<BackupsView> createState() => _BackupsViewState();
}

class _BackupsViewState extends ConsumerState<BackupsView> {
  bool _busy = false;

  Future<void> _check() async {
    final services = ref.read(servicesProvider);
    setState(() => _busy = true);
    try {
      await services.backups.check(widget.server, interactive: true);
    } on ConnectionFailure catch (f) {
      if (mounted) showSnack(context, f.message, error: true);
    } catch (e) {
      if (mounted) showSnack(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _find() async {
    final services = ref.read(servicesProvider);
    setState(() => _busy = true);
    List<BackupCandidate> found;
    try {
      found = await services.backups.discover(widget.server);
    } on ConnectionFailure catch (f) {
      if (mounted) {
        showSnack(context, f.message, error: true);
        setState(() => _busy = false);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final picked = <int>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Backups found'),
          content: SizedBox(
            width: 480,
            child: found.isEmpty
                ? const Text('No services or timers with "backup" in their name and no backup-status.txt files were found in /data, /mnt, /srv, /backup, /backups, /var/backups or /media.')
                : SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('Tick the ones HomeOps should watch. It only reads their state; it never starts or changes a backup.'),
                      for (var i = 0; i < found.length; i++)
                        CheckboxListTile(
                          dense: true,
                          value: picked.contains(i),
                          onChanged: (v) => setState(() => v == true ? picked.add(i) : picked.remove(i)),
                          title: Text(found[i].name),
                          subtitle: Text([?found[i].unit, ?found[i].timer, ?found[i].marker].join(' · ')),
                        ),
                    ]),
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            if (found.isNotEmpty) FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Watch')),
          ],
        ),
      ),
    );
    if (ok != true || picked.isEmpty) return;
    for (final i in picked) {
      services.backupRepo.watch(widget.server.id, found[i]);
    }
    await _check();
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    ref.watch(backupsTickProvider);
    final jobs = services.backupRepo.jobs(serverId: widget.server.id);
    final fmt = DateFormat(Fmt.use24h ? 'EEE d MMM HH:mm' : 'EEE d MMM h:mm a');
    return ListView(
      padding: pagePadding(context),
      children: [
        SectionHeader(
          title: 'Backups',
          subtitle: 'Checked every 30 minutes while the server is connected. Read only.',
          actions: [
            if (_busy) const Padding(padding: EdgeInsets.all(8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
            if (jobs.isNotEmpty) IconButton(tooltip: 'Check now', icon: const Icon(Icons.refresh), onPressed: _busy ? null : _check),
            FilledButton.tonalIcon(onPressed: _busy ? null : _find, icon: const Icon(Icons.search, size: 18), label: const Text('Find backups')),
          ],
        ),
        if (jobs.isEmpty)
          const EmptyState(
            icon: Icons.backup_outlined,
            title: 'No backups watched',
            message: 'Press "Find backups": HomeOps lists services and timers with "backup" in their name and backup-status.txt files, and you tick the ones to watch.',
          ),
        for (final j in jobs)
          Builder(builder: (context) {
            final c = services.backupRepo.lastCheck(j.id);
            final h = c?.health ?? BackupHealth.unknown;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: NeonCard(
                color: backupColor(h),
                tint: 0.04,
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text(j.name, style: Neon.heading(context, size: 15))),
                        Pill(label: backupLabel(h), color: backupColor(h), compact: true),
                      ]),
                      const SizedBox(height: 4),
                      Text(c == null ? 'Not checked yet' : c.detail, style: TextStyle(color: h == BackupHealth.ok ? null : backupColor(h))),
                      Text('${j.sources}${c == null ? '' : ' · checked ${fmt.format(c.checkedAt)}'}', style: Neon.muted(context, size: 11.5)),
                    ]),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'rename') {
                        final n = await promptText(context, title: 'Name', initial: j.name);
                        if (n != null && n.trim().isNotEmpty) services.backupRepo.rename(j.id, n.trim());
                      } else if (v == 'grace') {
                        final n = await promptText(context, title: 'Late by more than (minutes) = overdue', initial: '${j.graceMinutes}');
                        final m = int.tryParse(n ?? '');
                        if (m != null && m >= 0 && m <= 7 * 24 * 60) services.backupRepo.rename(j.id, j.name, graceMinutes: m);
                      } else if (v == 'remove') {
                        services.backupRepo.unwatch(j.id);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'rename', child: Text('Rename')),
                      PopupMenuItem(value: 'grace', child: Text('How late is overdue')),
                      PopupMenuItem(value: 'remove', child: Text('Stop watching')),
                    ],
                  ),
                ]),
              ),
            );
          }),
      ],
    );
  }
}
