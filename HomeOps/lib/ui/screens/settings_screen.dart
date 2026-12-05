import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_info.dart';
import '../../core/app_log.dart';
import '../../core/formatters.dart';
import '../../data/app_settings.dart';
import '../../models/server.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/key_dialogs.dart';
import '../widgets/page.dart';
import 'app_icon_picker.dart';
import 'glass_settings.dart';
import 'look_picker.dart';
import 'layout_settings.dart';
import 'google_data_panel.dart';
import 'home_settings_screen.dart';
import 'sleep_screen.dart' show HealthPanel;
import 'sync_panel.dart';
import 'web_link_panel.dart';

Color _phosphorSwatch(Phosphor p) => switch (p) {
      Phosphor.color => Neon.cyan,
      Phosphor.green => const Color(0xFF5CFF6B),
      Phosphor.amber => const Color(0xFFFFB32E),
      Phosphor.blue => const Color(0xFF61A8FF),
      Phosphor.mono => Colors.white,
      Phosphor.red => const Color(0xFFFF2A1A),
    };

/// The tabs of the Settings page. Until 1.3.0 Settings was one long list;
/// the owner asked for groups.
enum SettingsTab {
  display('Display', Icons.palette_outlined),
  // 1.6.0: the order of the tab bar and of the pages' parts.
  layout('Layout', Icons.dashboard_customize_outlined),
  accounts('Accounts', Icons.manage_accounts_outlined),
  servers('Servers', Icons.dns_outlined),
  security('Security', Icons.shield_outlined),
  about('About', Icons.info_outline);

  const SettingsTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.initialTab = SettingsTab.display});
  final SettingsTab initialTab;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: SettingsTab.values.length, vsync: this, initialIndex: widget.initialTab.index);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    void save(AppSettings v) => notifier.save(v);
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 700;

    Widget section(String title, IconData icon, List<Widget> children, {String? subtitle}) => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [SectionHeader(title: title, icon: icon, subtitle: subtitle), ...children],
            ),
          ),
        );

    // One scrolling page per tab; it keeps its state (typed text, slider
    // positions) while another tab is shown.
    Widget page(List<Widget> children) => _KeepAlive(
          child: ListView(
            padding: pagePadding(context),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                ),
              ),
            ],
          ),
        );

    final display = [
      section('Appearance', Icons.palette_outlined, [
        SegmentedButton<AppThemeMode>(
          segments: const [
            ButtonSegment(value: AppThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
            ButtonSegment(value: AppThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
            ButtonSegment(value: AppThemeMode.system, label: Text('System'), icon: Icon(Icons.brightness_auto_outlined)),
          ],
          selected: {s.themeMode},
          onSelectionChanged: (v) => save(s.copyWith(themeMode: v.first)),
        ),
        // 1.7.0 (owner: "make more UI look an appearances for the app").
        const SizedBox(height: 14),
        Text('Look', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          'The colours of the pages and the accent colour, in dark and in light. Neon is the look since 1.0.',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        LookPicker(selected: s.look, onPicked: (k) => save(s.copyWith(look: k))),
        if (AppLook.byKey(s.look).glow != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Soft light behind the pages'),
            subtitle: const Text('A glow in the look\'s colours behind the cards.'),
            value: s.pageGlow,
            onChanged: (v) => save(s.copyWith(pageGlow: v)),
          ),
        const SizedBox(height: 14),
        Text('Colour mode', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(
          'Full colour, or the whole app in one colour like an old monitor. Red keeps your eyes used to the dark at night.',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in Phosphor.values)
              ChoiceChip(
                label: Text(p.label),
                selected: s.phosphor == p.name,
                onSelected: (_) => save(s.copyWith(phosphor: p.name)),
                avatar: Icon(p == Phosphor.red ? Icons.nights_stay_outlined : Icons.circle, size: 14, color: _phosphorSwatch(p)),
              ),
          ],
        ),
        const SizedBox(height: 16),
        GlassSettings(settings: s, onChanged: save),
      ]),
      // 1.7.0: the icon of the home screen (each device its own).
      section('App icon', Icons.apps_outlined, const [AppIconPicker()], subtitle: 'The HomeOps icon on this device\'s home screen'),
      section('Start page', Icons.dashboard_outlined, [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Medicine log on the start page'),
          subtitle: const Text('Morning and night doses in one row of "Today", with a history where past days can be filled in.'),
          value: s.medicationCard,
          onChanged: (v) => save(s.copyWith(medicationCard: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('"Today" on the start page'),
          subtitle: const Text('Greeting, weather at your main place, what is coming up.'),
          value: s.todayCard,
          onChanged: (v) => save(s.copyWith(todayCard: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('24-hour clock'),
          subtitle: Text(s.use24h ? 'Times like 21:30.' : 'Off: times like 9:30 PM.'),
          value: s.use24h,
          onChanged: (v) => save(s.copyWith(use24h: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Clock and calendar in "Today"'),
          subtitle: const Text('A small clock and today\'s date, like Apple\'s widgets. Tap the calendar for the month.'),
          value: s.clockWidgets,
          onChanged: s.todayCard ? (v) => save(s.copyWith(clockWidgets: v)) : null,
        ),
      ]),
    ];

    final accounts = [
      const Padding(padding: EdgeInsets.only(bottom: 16), child: SyncPanel()),
      const Padding(padding: EdgeInsets.only(bottom: 16), child: GoogleDataPanel()),
      const Padding(padding: EdgeInsets.only(bottom: 16), child: HealthPanel()),
      // 1.7.0: HomeOps Web on C1 (the admin connects it).
      if (ref.watch(currentUserProvider).admin) const Padding(padding: EdgeInsets.only(bottom: 16), child: WebLinkPanel()),
      section('Home Assistant', Icons.home_outlined, [
        ValueListenableBuilder(
          valueListenable: ref.read(servicesProvider).home.status,
          builder: (context, st, _) => ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Connection, devices, groups and scenes'),
            subtitle: Text(st.label),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HomeSettingsScreen())),
          ),
        ),
      ], subtitle: 'Sockets, bulb, Echo and Apple TV through Home Assistant on C1'),
    ];

    final servers = [
      section('Monitoring', Icons.monitor_heart_outlined, [
        _SliderTile(label: 'Background refresh', value: s.refreshIntervalSec, min: 5, max: 300, unit: 's',
            help: 'How often every monitored server is polled.', onChanged: (v) => save(s.copyWith(refreshIntervalSec: v))),
        _SliderTile(label: 'Live refresh (server detail)', value: s.liveIntervalSec, min: 1, max: 30, unit: 's',
            onChanged: (v) => save(s.copyWith(liveIntervalSec: v))),
        _SliderTile(label: 'History sample interval', value: s.historyIntervalSec, min: 10, max: 600, unit: 's',
            onChanged: (v) => save(s.copyWith(historyIntervalSec: v))),
        _SliderTile(label: 'Keep history', value: s.historyRetentionDays, min: 1, max: 90, unit: ' days',
            onChanged: (v) => save(s.copyWith(historyRetentionDays: v))),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Docker live stats by default'),
          subtitle: const Text('Runs "docker stats --no-stream" while the Docker view is open.'),
          value: s.dockerStats,
          onChanged: (v) => save(s.copyWith(dockerStats: v)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Keep monitoring while minimized (desktop)'),
          subtitle: const Text('Mobile platforms always pause in the background.'),
          value: s.monitorInBackground,
          onChanged: (v) => save(s.copyWith(monitorInBackground: v)),
        ),
      ]),
      section('Alert thresholds', Icons.notifications_outlined, [
        _SliderTile(label: 'CPU', value: s.cpuAlertPercent, min: 50, max: 100, unit: '%', onChanged: (v) => save(s.copyWith(cpuAlertPercent: v))),
        _SliderTile(label: 'Memory', value: s.memAlertPercent, min: 50, max: 100, unit: '%', onChanged: (v) => save(s.copyWith(memAlertPercent: v))),
        _SliderTile(label: 'Disk', value: s.diskAlertPercent, min: 50, max: 100, unit: '%', onChanged: (v) => save(s.copyWith(diskAlertPercent: v))),
        _SliderTile(label: 'CPU temperature', value: s.tempAlertCelsius, min: 50, max: 110, unit: ' °C', onChanged: (v) => save(s.copyWith(tempAlertCelsius: v))),
      ]),
      section('Connections', Icons.lan_outlined, [
        _SliderTile(label: 'Connect timeout', value: s.connectTimeoutSec, min: 3, max: 60, unit: 's', onChanged: (v) => save(s.copyWith(connectTimeoutSec: v))),
        _SliderTile(label: 'Command timeout', value: s.commandTimeoutSec, min: 5, max: 120, unit: 's', onChanged: (v) => save(s.copyWith(commandTimeoutSec: v))),
      ]),
      section('Terminal & files', Icons.terminal, [
        _SliderTile(label: 'Terminal font size', value: s.terminalFontSize.round(), min: 8, max: 28, unit: ' pt',
            onChanged: (v) => save(s.copyWith(terminalFontSize: v.toDouble()))),
        _SliderTile(label: 'Scrollback', value: s.terminalScrollback, min: 1000, max: 50000, step: 1000, unit: ' lines',
            onChanged: (v) => save(s.copyWith(terminalScrollback: v))),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show hidden files by default'),
          value: s.showHiddenFiles,
          onChanged: (v) => save(s.copyWith(showHiddenFiles: v)),
        ),
      ]),
      section('Discovery', Icons.radar, const [_DiscoverySettings()]),
    ];

    final security = [
      section('SSH keys', Icons.vpn_key_outlined, const [_KeysSection()], subtitle: 'Private keys are kept in OS secure storage'),
      section('Approved host keys', Icons.verified_user_outlined, const [_KnownHostsSection()]),
    ];

    final about = [
      section('Data & diagnostics', Icons.storage_outlined, const [_DataSection()]),
      section('About', Icons.info_outline, [
        InfoTable(rows: [
          ('Version', AppInfo.fullVersion),
          ('Architecture', 'Independent client · direct SSH/SFTP · no server agent · no cloud'),
          ('Platform', kIsWeb ? 'HomeOps Web (in a browser)' : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'),
        ]),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => showLicensePage(
              context: context,
              applicationName: AppInfo.name,
              applicationVersion: AppInfo.fullVersion,
              applicationIcon: Padding(
                padding: const EdgeInsets.all(8),
                child: Image.asset('assets/images/logo.png', width: 48),
              ),
            ),
            icon: const Icon(Icons.gavel_outlined, size: 16),
            label: const Text('Open-source licenses'),
          ),
        ),
      ]),
    ];

    return PageScaffold(
      scrollUnderBar: true,
      title: 'Settings',
      subtitle: 'Stored on this device only',
      bottom: TabBar(
        controller: _tabs,
        // On phones the five tabs share the width (labels shrink with large
        // text sizes rather than going off screen), so all stay visible.
        isScrollable: wide,
        tabAlignment: wide ? TabAlignment.start : TabAlignment.fill,
        labelPadding: EdgeInsets.symmetric(horizontal: wide ? 16 : 4),
        tabs: [
          for (final t in SettingsTab.values)
            Tab(
              child: wide
                  ? Row(mainAxisSize: MainAxisSize.min, children: [Icon(t.icon, size: 18), const SizedBox(width: 6), Text(t.label)])
                  : FittedBox(fit: BoxFit.scaleDown, child: Text(t.label, maxLines: 1)),
            ),
        ],
      ),
      body: TabBarView(
        controller: _tabs,
        children: [page(display), page(const [LayoutSettings()]), page(accounts), page(servers), page(security), page(about)],
      ),
    );
  }
}

/// Keeps a tab's page alive while another tab is shown.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _SliderTile extends StatefulWidget {
  const _SliderTile({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.unit = '',
    this.step = 1,
    this.help,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final int step;
  final String unit;
  final String? help;
  final ValueChanged<int> onChanged;

  @override
  State<_SliderTile> createState() => _SliderTileState();
}

class _SliderTileState extends State<_SliderTile> {
  late double _v = widget.value.clamp(widget.min, widget.max).toDouble();

  @override
  void didUpdateWidget(covariant _SliderTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) _v = widget.value.clamp(widget.min, widget.max).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 220,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.label, style: theme.textTheme.bodyMedium),
                if (widget.help != null) Text(widget.help!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          Expanded(
            child: Slider(
              value: _v,
              min: widget.min.toDouble(),
              max: widget.max.toDouble(),
              divisions: ((widget.max - widget.min) / widget.step).round().clamp(1, 1000),
              label: '${_v.round()}${widget.unit}',
              onChanged: (v) => setState(() => _v = v),
              onChangeEnd: (v) => widget.onChanged(v.round()),
            ),
          ),
          SizedBox(width: 90, child: Text('${_v.round()}${widget.unit}', textAlign: TextAlign.right, style: theme.textTheme.bodyMedium?.copyWith(fontFeatures: tabularFigures))),
        ],
      ),
    );
  }
}

class _KeysSection extends ConsumerWidget {
  const _KeysSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keys = ref.watch(sshKeysProvider).value ?? const <SshKeyInfo>[];
    final services = ref.watch(servicesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (keys.isEmpty) const Text('No keys yet.'),
        for (final k in keys)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.vpn_key),
            title: Text(k.label),
            subtitle: Text('${k.keyType} · ${k.fingerprint}${k.hasPassphrase ? ' · passphrase protected' : ''}',
                style: monoStyle(context, size: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            trailing: PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'public':
                    await showPublicKeyDialog(context, k);
                  case 'export':
                    final ok = await confirmAction(
                      context,
                      title: 'Copy private key?',
                      message: 'The private key will be copied to the clipboard. Anyone with it can log in to your servers. '
                          'Clear the clipboard after you saved it somewhere safe.',
                      confirmLabel: 'Copy private key',
                      destructive: true,
                    );
                    if (!ok) return;
                    final pem = await services.credentials.exportPrivateKey(k.id);
                    if (pem != null && context.mounted) await copyToClipboard(context, pem, what: 'Private key copied');
                  case 'delete':
                    final used = services.keys.usageCount(k.id);
                    if (used > 0) {
                      showSnack(context, 'This key is used by $used server(s). Change them first.', error: true);
                      return;
                    }
                    final ok = await confirmAction(context, title: 'Delete key "${k.label}"?', message: 'The private key will be erased from secure storage.', confirmLabel: 'Delete', destructive: true);
                    if (ok) await services.credentials.deleteKey(k.id);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'public', child: Text('Show / copy public key')),
                PopupMenuItem(value: 'export', child: Text('Copy private key…')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(onPressed: () => showGenerateKeyDialog(context, ref), icon: const Icon(Icons.auto_fix_high, size: 16), label: const Text('Generate Ed25519 key')),
            OutlinedButton.icon(onPressed: () => showImportKeyDialog(context, ref), icon: const Icon(Icons.file_upload_outlined, size: 16), label: const Text('Import key')),
          ],
        ),
      ],
    );
  }
}

class _KnownHostsSection extends ConsumerWidget {
  const _KnownHostsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(knownHostsTickProvider);
    final services = ref.watch(servicesProvider);
    final servers = {for (final s in ref.watch(serversProvider).value ?? const <ServerConfig>[]) s.id: s};
    final keys = services.knownHosts.all();
    if (keys.isEmpty) return const Text('No host keys approved yet. You will be asked to verify each server on first connection.');
    return Column(
      children: [
        for (final k in keys)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.verified_user, color: AppColors.success),
            title: Text(servers[k.serverId]?.name ?? k.serverId),
            subtitle: Text('${k.keyType} ${k.fingerprint}\napproved ${Fmt.dateTimeShort(k.approvedAt)} · last seen ${Fmt.relative(k.lastSeenAt)} via ${k.lastAddress ?? '?'}',
                style: monoStyle(context, size: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            isThreeLine: true,
            trailing: IconButton(
              tooltip: 'Remove approval',
              icon: const Icon(Icons.key_off_outlined),
              onPressed: () async {
                final server = servers[k.serverId];
                if (server == null) return;
                final ok = await confirmAction(context, title: 'Remove approved key?', message: 'You will need to verify ${server.name}\'s fingerprint again on the next connection.', confirmLabel: 'Remove', destructive: true);
                if (ok) {
                  services.connections.of(server).disconnect(reason: 'Host key removed');
                  services.hostKeys.forget(server);
                }
              },
            ),
          ),
      ],
    );
  }
}

class _DiscoverySettings extends ConsumerStatefulWidget {
  const _DiscoverySettings();

  @override
  ConsumerState<_DiscoverySettings> createState() => _DiscoverySettingsState();
}

class _DiscoverySettingsState extends ConsumerState<_DiscoverySettings> {
  final _token = TextEditingController();
  final _clientId = TextEditingController();
  final _secret = TextEditingController();
  final _tailnet = TextEditingController();
  final _ports = TextEditingController();
  bool _hasCreds = false;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    _clientId.text = s.tailscaleOAuthClientId;
    _tailnet.text = s.tailscaleTailnet == '-' ? '' : s.tailscaleTailnet;
    _ports.text = s.lanScanPorts.join(', ');
    ref.read(servicesProvider).discovery.hasTailscaleCredentials().then((v) => mounted ? setState(() => _hasCreds = v) : null);
  }

  @override
  void dispose() {
    for (final c in [_token, _clientId, _secret, _tailnet, _ports]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final notifier = ref.read(settingsProvider.notifier);
    final s = ref.read(settingsProvider);
    final discovery = ref.read(servicesProvider).discovery;
    final ports = _ports.text.split(RegExp(r'[,\s]+')).map(int.tryParse).whereType<int>().where((p) => p > 0 && p < 65536).toSet().toList();
    notifier.save(s.copyWith(
      tailscaleOAuthClientId: _clientId.text.trim(),
      tailscaleTailnet: _tailnet.text.trim().isEmpty ? '-' : _tailnet.text.trim(),
      lanScanPorts: ports.isEmpty ? const [22] : ports,
    ));
    if (_token.text.trim().isNotEmpty) await discovery.setTailscaleApiToken(_token.text);
    if (_secret.text.trim().isNotEmpty) await discovery.setTailscaleOAuthSecret(_secret.text);
    _token.clear();
    _secret.clear();
    final has = await discovery.hasTailscaleCredentials();
    if (mounted) {
      setState(() => _hasCreds = has);
      showSnack(context, 'Discovery settings saved');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'On Windows, HomeOps reads peers from the local Tailscale client (tailscale status --json) without credentials. '
          'On Android and iOS other apps cannot query the Tailscale client, so tailnet discovery needs an API access token or '
          'an OAuth client with the read-only "devices:core:read" scope (recommended). Credentials are stored in secure storage.',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<TailscaleApiMode>(
          initialValue: s.tailscaleApiMode,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Tailscale API'),
          items: const [
            DropdownMenuItem(value: TailscaleApiMode.none, child: Text('Not used', overflow: TextOverflow.ellipsis)),
            DropdownMenuItem(
              value: TailscaleApiMode.oauthClient,
              child: Text('OAuth client (devices:core:read)', overflow: TextOverflow.ellipsis),
            ),
            DropdownMenuItem(value: TailscaleApiMode.apiToken, child: Text('API access token', overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => ref.read(settingsProvider.notifier).save(s.copyWith(tailscaleApiMode: v)),
        ),
        const SizedBox(height: 12),
        if (s.tailscaleApiMode == TailscaleApiMode.apiToken)
          TextField(controller: _token, obscureText: true, decoration: InputDecoration(labelText: 'API access token', hintText: _hasCreds ? '•••••• stored' : 'tskey-api-…')),
        if (s.tailscaleApiMode == TailscaleApiMode.oauthClient) ...[
          TextField(controller: _clientId, decoration: const InputDecoration(labelText: 'OAuth client ID')),
          const SizedBox(height: 12),
          TextField(controller: _secret, obscureText: true, decoration: InputDecoration(labelText: 'OAuth client secret', hintText: _hasCreds ? '•••••• stored' : 'tskey-client-…')),
        ],
        if (s.tailscaleApiMode != TailscaleApiMode.none) ...[
          const SizedBox(height: 12),
          TextField(controller: _tailnet, decoration: const InputDecoration(labelText: 'Tailnet (optional)', hintText: 'Leave empty for the default tailnet')),
        ],
        const SizedBox(height: 12),
        TextField(controller: _ports, decoration: const InputDecoration(labelText: 'LAN scan ports', hintText: '22, 2222')),
        const SizedBox(height: 12),
        Row(
          children: [
            if (_hasCreds)
              TextButton(
                onPressed: () async {
                  final d = ref.read(servicesProvider).discovery;
                  await d.setTailscaleApiToken(null);
                  await d.setTailscaleOAuthSecret(null);
                  setState(() => _hasCreds = false);
                },
                child: const Text('Remove stored Tailscale credentials'),
              ),
            const Spacer(),
            FilledButton(onPressed: _save, child: const Text('Save')),
          ],
        ),
      ],
    );
  }
}

class _DataSection extends ConsumerWidget {
  const _DataSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(servicesProvider);
    // HomeOps Web keeps no files: its data is in the page while it is open.
    final dbFile = kIsWeb ? null : File('${services.dataDirectory}${Platform.pathSeparator}homeops.db');
    final size = dbFile != null && dbFile.existsSync() ? dbFile.lengthSync() : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoTable(rows: [
          ('Data folder', kIsWeb ? 'None (HomeOps Web: in the page, from the sync)' : services.dataDirectory),
          ('Database size', Fmt.bytes(size)),
          ('Credentials', kIsWeb ? 'In the page only (from the sync)' : 'OS secure storage (not in the database)'),
        ]),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => copyToClipboard(context, _diagnostics(services.dataDirectory), what: 'Diagnostics copied (secrets redacted)'),
              icon: const Icon(Icons.bug_report_outlined, size: 16),
              label: const Text('Copy diagnostics'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final ok = await confirmAction(context, title: 'Delete monitoring history?', message: 'All stored metric samples on this device will be deleted.', confirmLabel: 'Delete', destructive: true);
                if (ok) {
                  services.metricsRepo.purgeOlderThan(DateTime.now().add(const Duration(days: 1)));
                  if (context.mounted) showSnack(context, 'History deleted');
                }
              },
              icon: const Icon(Icons.delete_sweep_outlined, size: 16),
              label: const Text('Clear history'),
            ),
          ],
        ),
      ],
    );
  }

  static String _diagnostics(String dataDir) {
    final b = StringBuffer()
      ..writeln('${AppInfo.name} ${AppInfo.fullVersion}')
      ..writeln(kIsWeb ? 'OS: web browser' : 'OS: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}')
      ..writeln(kIsWeb ? 'Dart: web' : 'Dart: ${Platform.version.split(' ').first}')
      ..writeln('---- log (redacted) ----')
      ..writeln(log.export());
    return b.toString();
  }
}
