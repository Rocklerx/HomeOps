import 'dart:async';
import 'dart:io' show exit;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/formatters.dart';
import '../../services/app_services.dart';
import '../../services/update/update_service.dart';
import '../../services/web/web_link_service.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';

/// Settings > About > Updates (1.8.0, owner: "check for updates and auto
/// update within app using git hub, if git has another higher version then
/// a check for updates button must autodownload within the app and install
/// the new app").
class UpdatePanel extends ConsumerStatefulWidget {
  const UpdatePanel({super.key});

  @override
  ConsumerState<UpdatePanel> createState() => _UpdatePanelState();
}

class _UpdatePanelState extends ConsumerState<UpdatePanel> {
  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    final u = services.updates;
    return ListenableBuilder(
      listenable: Listenable.merge([u.state, services.webLink.state]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
        final s = u.state.value;
        final r = s.release;
        final newer = r != null && UpdateService.compareVersions(r.version, u.current) > 0 ? r : null;
        final asset = newer == null ? null : u.assetFor(newer);
        final installs = !kIsWeb && newer != null && asset != null && newer.assets.containsKey(asset);
        final checked = s.checkedAt ?? u.checkedAt;
        final failed = s.phase == UpdatePhase.failed;
        final status = switch (s.phase) {
          UpdatePhase.checking => 'Looking for a new version on GitHub…',
          UpdatePhase.upToDate => 'HomeOps ${u.current} is the newest version.',
          UpdatePhase.available => 'HomeOps ${r?.version} is available (this is ${u.current}).',
          UpdatePhase.downloading => 'Downloading HomeOps ${r?.version}…',
          UpdatePhase.ready => s.message ?? 'HomeOps ${r?.version} is downloaded and checked.',
          UpdatePhase.installing => 'HomeOps closes now and opens again when the update is done.',
          UpdatePhase.failed => s.message ?? 'The update did not work.',
          UpdatePhase.idle => checked == null ? 'HomeOps ${u.current}. No new version looked for yet.' : 'HomeOps ${u.current}. Last looked ${Fmt.relative(checked)}.',
        };
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(
              failed ? Icons.error_outline : (newer != null ? Icons.system_update_outlined : Icons.check_circle_outline),
              size: 20,
              color: failed ? theme.colorScheme.error : (newer != null ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(status, style: theme.textTheme.bodyMedium)),
          ]),
          if (s.phase == UpdatePhase.downloading) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: s.progress),
            const SizedBox(height: 4),
            Text(s.total == null ? Fmt.bytes(s.received) : '${Fmt.bytes(s.received)} of ${Fmt.bytes(s.total)}', style: muted),
          ],
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (installs && (s.phase == UpdatePhase.available || failed))
              FilledButton.icon(
                onPressed: () => unawaited(_downloadAndInstall(context, services)),
                icon: const Icon(Icons.download_outlined, size: 18),
                label: const Text('Download and install'),
              ),
            if (s.phase == UpdatePhase.downloading)
              OutlinedButton.icon(onPressed: u.stop, icon: const Icon(Icons.close, size: 18), label: const Text('Stop')),
            if (s.phase == UpdatePhase.ready)
              FilledButton.icon(
                onPressed: () => unawaited(_install(context, services)),
                icon: const Icon(Icons.system_update_outlined, size: 18),
                label: const Text('Install'),
              ),
            if (newer != null && !installs)
              FilledButton.icon(
                onPressed: () => unawaited(launchUrl(newer.page, mode: LaunchMode.externalApplication)),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('Open the release page'),
              ),
            OutlinedButton.icon(
              onPressed: s.busy ? null : () => unawaited(u.check()),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Check for updates'),
            ),
          ]),
          if (newer != null && !installs && u.target == UpdateTarget.ios)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('On the iPhone the new version is installed with Sideloadly, from the release page (the .ipa file).', style: muted),
            ),
          if (newer != null && newer.notes.trim().isNotEmpty)
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('What is new in ${newer.version}', style: theme.textTheme.titleSmall),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(newer.notes.length > 4000 ? '${newer.notes.substring(0, 4000)}…' : newer.notes, style: theme.textTheme.bodySmall),
                  ),
                ],
              ),
            ),
          if (!kIsWeb)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Look for a new version once a day'),
              subtitle: const Text('Only asks GitHub which version is the newest; nothing is downloaded without you.'),
              value: u.auto,
              onChanged: (v) => setState(() => u.auto = v),
            ),
          Text(
            'Updates come from GitHub (Rocklerx/HomeOps). HomeOps installs a file only when its checksum is in the release\'s list '
            'signed with the HomeOps release key; Android also checks that the app is signed like this one.',
            style: muted,
          ),
          ..._website(context, services, r, muted),
        ]);
      },
    );
  }

  List<Widget> _website(BuildContext context, AppServices services, ReleaseInfo? r, TextStyle? muted) {
    if (services.inBrowser) {
      return [
        const SizedBox(height: 10),
        Text('HomeOps Web is updated from the HomeOps app: Settings > About on your phone or computer.', style: muted),
      ];
    }
    final web = services.webLink;
    final w = web.state.value;
    final target = web.server;
    if (!w.connected || target == null) return const [];
    final release = r != null && WebLinkService.releaseHasSite(r) ? r : null;
    final now = web.siteVersion;
    final current = release != null && now == release.version;
    final error = Theme.of(context).colorScheme.error;
    return [
      const Divider(height: 24),
      Text('HomeOps Web on ${target.name}', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      Text(
        w.busy
            ? (w.message ?? 'Working…')
            : w.error ?? (now == null ? 'The version on ${target.name} is not known here (it was put there before 1.8.0).' : 'Runs $now (sent from this device).'),
        style: w.error != null && !w.busy ? TextStyle(color: error) : muted,
      ),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: release == null || current || w.busy
              ? null
              : () async {
                  final err = await web.updateSite(release, services.updates);
                  if (context.mounted) showSnack(context, err ?? 'HomeOps Web on ${target.name} now runs ${release.version}.', error: err != null);
                },
          icon: w.busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.public, size: 18),
          label: Text(release == null ? 'Update HomeOps Web' : (current ? 'HomeOps Web runs ${release.version}' : 'Update HomeOps Web to ${release.version}')),
        ),
      ),
      if (release == null)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('Check for updates first: the website is updated from the release HomeOps finds.', style: muted),
        ),
    ];
  }

  static Future<void> _downloadAndInstall(BuildContext context, AppServices services) async {
    await services.updates.download();
    if (!context.mounted || services.updates.state.value.phase != UpdatePhase.ready) return;
    await _install(context, services);
  }

  static Future<void> _install(BuildContext context, AppServices services) async {
    final u = services.updates;
    final err = await u.install();
    if (!context.mounted) return;
    if (err != null) {
      showSnack(context, err, error: !err.startsWith('Android asks'), duration: const Duration(seconds: 8));
      return;
    }
    if (u.target == UpdateTarget.windows) {
      // The Setup waits until HomeOps has closed, installs, then opens it.
      // (Settings and the music queue are saved as they change.)
      await Future<void>.delayed(const Duration(seconds: 3));
      exit(0);
    }
  }
}
