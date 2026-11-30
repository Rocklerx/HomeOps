import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/validators.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../services/key_installer.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/key_dialogs.dart';
import '../widgets/page.dart';

/// Prefill values (e.g. from discovery).
class ServerDraft {
  const ServerDraft({
    this.name = '',
    this.host = '',
    this.port = 22,
    this.username = '',
    this.alternateAddresses = const [],
    this.tailscaleNodeId,
    this.tailscaleName,
    this.discoveryKey,
  });

  final String name;
  final String host;
  final int port;
  final String username;
  final List<String> alternateAddresses;
  final String? tailscaleNodeId;
  final String? tailscaleName;
  final String? discoveryKey;
}

class AddServerScreen extends ConsumerStatefulWidget {
  const AddServerScreen({super.key, this.existing, this.draft});

  final ServerConfig? existing;
  final ServerDraft? draft;

  @override
  ConsumerState<AddServerScreen> createState() => _AddServerScreenState();
}

class _AddServerScreenState extends ConsumerState<AddServerScreen> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _user;
  late final TextEditingController _alt;
  late final TextEditingController _tags;
  late final TextEditingController _notes;
  final _password = TextEditingController();
  final _sudoPassword = TextEditingController();
  late AuthMethod _auth;
  late SudoMode _sudo;
  String? _keyId;
  late bool _monitoring;
  bool _hasStoredPassword = false;
  bool _hasStoredSudo = false;
  bool _showPassword = false;
  bool _busy = false;
  String? _status;
  bool _statusError = false;

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    final d = widget.draft;
    _name = TextEditingController(text: e?.name ?? d?.name ?? '');
    _host = TextEditingController(text: e?.host ?? d?.host ?? '');
    _port = TextEditingController(text: '${e?.port ?? d?.port ?? 22}');
    _user = TextEditingController(text: e?.username ?? d?.username ?? '');
    _alt = TextEditingController(text: (e?.alternateAddresses ?? d?.alternateAddresses ?? const []).join(', '));
    _tags = TextEditingController(text: (e?.tags ?? const []).join(', '));
    _notes = TextEditingController(text: e?.notes ?? '');
    _auth = e?.authMethod ?? AuthMethod.key;
    _sudo = e?.sudoMode ?? SudoMode.none;
    _keyId = e?.keyId;
    _monitoring = e?.monitoringEnabled ?? true;
    if (e != null) {
      final creds = ref.read(servicesProvider).credentials;
      creds.hasServerPassword(e.id).then((v) => mounted ? setState(() => _hasStoredPassword = v) : null);
      creds.hasSudoPassword(e.id).then((v) => mounted ? setState(() => _hasStoredSudo = v) : null);
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _host, _port, _user, _alt, _tags, _notes, _password, _sudoPassword]) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> _split(String v) => v.split(RegExp(r'[,\s]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  String? _validateAlt(String? v) {
    for (final a in _split(v ?? '')) {
      if (!Validators.isHost(a)) return '"$a" is not a valid address';
    }
    return null;
  }

  Future<ServerConfig?> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return null;
    if (_auth == AuthMethod.key && _keyId == null) {
      _setStatus('Choose, generate or import an SSH key, or switch to password authentication.', error: true);
      return null;
    }
    if (_auth == AuthMethod.password && _password.text.isEmpty && !_hasStoredPassword) {
      _setStatus('Enter the password for this server.', error: true);
      return null;
    }
    final services = ref.read(servicesProvider);
    final base = widget.existing;
    final server = base == null
        ? services.newServer(
            name: _name.text,
            host: _host.text,
            port: int.parse(_port.text.trim()),
            username: _user.text,
            authMethod: _auth,
            keyId: _auth == AuthMethod.key ? _keyId : null,
            sudoMode: _sudo,
            alternateAddresses: _split(_alt.text),
            tailscaleNodeId: widget.draft?.tailscaleNodeId,
            tailscaleName: widget.draft?.tailscaleName,
            notes: _notes.text.trim(),
            tags: _split(_tags.text),
          )
        : base.copyWith(
            name: _name.text.trim(),
            host: _host.text.trim(),
            port: int.parse(_port.text.trim()),
            username: _user.text.trim(),
            authMethod: _auth,
            keyId: _auth == AuthMethod.key ? _keyId : null,
            clearKeyId: _auth != AuthMethod.key,
            sudoMode: _sudo,
            alternateAddresses: _split(_alt.text),
            notes: _notes.text.trim(),
            tags: _split(_tags.text),
            monitoringEnabled: _monitoring,
            clearLastGoodAddress: base.host != _host.text.trim(),
          );
    final finalServer = base == null ? ServerConfig.fromRow({...server.toRow(), 'monitoring_enabled': _monitoring ? 1 : 0}) : server;
    if (_password.text.isNotEmpty) {
      await services.credentials.setServerPassword(finalServer.id, _password.text);
      _hasStoredPassword = true;
    }
    if (_sudo == SudoMode.password && _sudoPassword.text.isNotEmpty) {
      await services.credentials.setSudoPassword(finalServer.id, _sudoPassword.text);
      _hasStoredSudo = true;
    }
    services.saveServer(finalServer, isNew: base == null);
    if (widget.draft?.discoveryKey != null) services.discovery.markAdded(widget.draft!.discoveryKey!);
    _password.clear();
    _sudoPassword.clear();
    return finalServer;
  }

  void _setStatus(String msg, {bool error = false}) => setState(() {
        _status = msg;
        _statusError = error;
      });

  Future<void> _saveAndConnect() async {
    setState(() => _busy = true);
    try {
      final server = await _save();
      if (server == null) return;
      _setStatus('Connecting to ${server.displayAddress}…');
      final services = ref.read(servicesProvider);
      final conn = services.connections.of(server);
      final h = await conn.ensure(interactive: true);
      _setStatus('Connected via ${h.address}. ${h.serverVersion ?? ''}');
      services.monitor.refreshNow(server.id);
      if (mounted) {
        showSnack(context, 'Connected to ${server.name}');
        Navigator.of(context).pop();
      }
    } on ConnectionFailure catch (f) {
      _setStatus(f.message, error: true);
    } catch (e) {
      _setStatus('$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveOnly() async {
    setState(() => _busy = true);
    try {
      final s = await _save();
      if (s != null && mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installKey() async {
    final services = ref.read(servicesProvider);
    final keyId = _keyId;
    final existing = widget.existing;
    if (keyId == null || existing == null) return;
    final key = services.credentials.key(keyId);
    if (key == null) return;
    final ok = await confirmAction(
      context,
      title: 'Install key on ${existing.name}?',
      message: 'HomeOps will log in with the currently saved credentials and append the public key "${key.label}" to '
          '~/.ssh/authorized_keys of ${existing.username}. Then you can switch this server to key authentication.',
      confirmLabel: 'Install key',
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await installPublicKey(connection: services.connections.of(existing), key: key, activity: services.activity);
      _setStatus('Public key installed. Switch authentication to "SSH key" and save to use it.');
    } on ConnectionFailure catch (f) {
      _setStatus(f.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final keys = ref.watch(sshKeysProvider).value ?? const [];
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 760;

    Widget row(List<Widget> children) => wide
        ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const SizedBox(width: 12),
              Expanded(flex: i == 0 ? 3 : 2, child: children[i]),
            ],
          ])
        : Column(children: [for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 12), child: c)]);

    return PageScaffold(
      scrollUnderBar: true,
      title: _editing ? 'Edit ${widget.existing!.name}' : 'Add server',
      subtitle: 'Direct SSH connection; nothing is installed on the server',
      body: Form(
        key: _form,
        child: ListView(
          padding: pagePadding(context),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SectionHeader(title: 'Connection', icon: Icons.lan_outlined),
                          row([
                            TextFormField(
                              controller: _name,
                              decoration: const InputDecoration(labelText: 'Display name', hintText: 'homeserver'),
                              validator: (v) => Validators.requiredField(v, 'Name'),
                            ),
                            TextFormField(
                              controller: _user,
                              decoration: const InputDecoration(labelText: 'SSH user', hintText: 'ubuntu'),
                              validator: Validators.usernameField,
                              autocorrect: false,
                            ),
                          ]),
                          if (wide) const SizedBox(height: 12),
                          row([
                            TextFormField(
                              controller: _host,
                              decoration: const InputDecoration(
                                labelText: 'Address',
                                hintText: 'homeserver.tailnet.ts.net, 100.x.y.z or 192.168.1.10',
                              ),
                              validator: Validators.hostField,
                              autocorrect: false,
                            ),
                            TextFormField(
                              controller: _port,
                              decoration: const InputDecoration(labelText: 'Port'),
                              keyboardType: TextInputType.number,
                              validator: Validators.portField,
                            ),
                          ]),
                          if (wide) const SizedBox(height: 12),
                          TextFormField(
                            controller: _alt,
                            decoration: const InputDecoration(
                              labelText: 'Alternate addresses (optional)',
                              hintText: 'e.g. LAN IP and Tailscale IP, separated by commas',
                              helperText: 'Tried in order when the primary address is unreachable. The approved host key is '
                                  'verified on every address.',
                              helperMaxLines: 2,
                            ),
                            validator: _validateAlt,
                            autocorrect: false,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SectionHeader(title: 'Authentication', icon: Icons.key_outlined),
                          SegmentedButton<AuthMethod>(
                            segments: const [
                              ButtonSegment(value: AuthMethod.key, label: Text('SSH key'), icon: Icon(Icons.vpn_key_outlined)),
                              ButtonSegment(value: AuthMethod.password, label: Text('Password'), icon: Icon(Icons.password)),
                            ],
                            selected: {_auth},
                            onSelectionChanged: (s) => setState(() => _auth = s.first),
                          ),
                          const SizedBox(height: 14),
                          if (_auth == AuthMethod.key) ...[
                            DropdownButtonFormField<String>(
                              initialValue: keys.any((k) => k.id == _keyId) ? _keyId : null,
                              isExpanded: true,
                              decoration: const InputDecoration(labelText: 'SSH key'),
                              items: [
                                for (final k in keys)
                                  DropdownMenuItem(value: k.id, child: Text('${k.label}  ·  ${k.keyType}', overflow: TextOverflow.ellipsis)),
                              ],
                              onChanged: (v) => setState(() => _keyId = v),
                              hint: Text(
                                keys.isEmpty ? 'No keys yet: generate or import one' : 'Choose a key',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    final k = await showGenerateKeyDialog(context, ref, suggestedLabel: _name.text.isEmpty ? null : _name.text);
                                    if (k != null) setState(() => _keyId = k.id);
                                  },
                                  icon: const Icon(Icons.auto_fix_high, size: 16),
                                  label: const Text('Generate new key'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    final k = await showImportKeyDialog(context, ref);
                                    if (k != null) setState(() => _keyId = k.id);
                                  },
                                  icon: const Icon(Icons.file_upload_outlined, size: 16),
                                  label: const Text('Import private key'),
                                ),
                                if (_keyId != null)
                                  TextButton.icon(
                                    onPressed: () {
                                      final k = ref.read(servicesProvider).credentials.key(_keyId!);
                                      if (k != null) showPublicKeyDialog(context, k);
                                    },
                                    icon: const Icon(Icons.visibility_outlined, size: 16),
                                    label: const Text('Show public key'),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          TextFormField(
                            controller: _password,
                            obscureText: !_showPassword,
                            decoration: InputDecoration(
                              labelText: _auth == AuthMethod.password ? 'Password' : 'Password (optional fallback)',
                              hintText: _hasStoredPassword ? '•••••••• stored securely; leave empty to keep' : null,
                              suffixIcon: IconButton(
                                tooltip: _showPassword ? 'Hide' : 'Show',
                                icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
                                onPressed: () => setState(() => _showPassword = !_showPassword),
                              ),
                            ),
                          ),
                          if (_hasStoredPassword)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: () async {
                                  await ref.read(servicesProvider).credentials.setServerPassword(widget.existing!.id, null);
                                  setState(() => _hasStoredPassword = false);
                                },
                                child: const Text('Remove stored password'),
                              ),
                            ),
                          if (_editing && widget.existing!.authMethod == AuthMethod.password && _auth == AuthMethod.key && _keyId != null) ...[
                            const SizedBox(height: 8),
                            StaleBanner(
                              icon: Icons.upload,
                              color: AppColors.info,
                              message: 'To switch to key authentication, first install the public key on the server using the '
                                  'current password.',
                              action: TextButton(onPressed: _busy ? null : _installKey, child: const Text('Install key on server')),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Text(
                            'Credentials are stored only in this device\'s secure storage (Windows DPAPI, Android Keystore, iOS '
                            'Keychain), never in the database or logs.',
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SectionHeader(
                            title: 'Privileged actions',
                            subtitle: 'Starting/stopping services and Docker for users not in the docker group',
                            icon: Icons.admin_panel_settings_outlined,
                          ),
                          DropdownButtonFormField<SudoMode>(
                            initialValue: _sudo,
                            isExpanded: true,
                            decoration: const InputDecoration(labelText: 'sudo'),
                            items: [
                              for (final m in SudoMode.values)
                                DropdownMenuItem(value: m, child: Text(m.label, overflow: TextOverflow.ellipsis)),
                            ],
                            onChanged: (v) => setState(() => _sudo = v ?? SudoMode.none),
                          ),
                          if (_sudo == SudoMode.password) ...[
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _sudoPassword,
                              obscureText: true,
                              decoration: InputDecoration(
                                labelText: 'sudo password (optional)',
                                hintText: _hasStoredSudo ? '•••••••• stored; leave empty to keep' : 'Leave empty to use the login password',
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Text(
                            'The sudo password is sent to sudo on stdin and never appears on the command line.',
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SectionHeader(title: 'Details', icon: Icons.notes),
                          TextFormField(controller: _tags, decoration: const InputDecoration(labelText: 'Tags', hintText: 'media, storage')),
                          const SizedBox(height: 12),
                          TextFormField(controller: _notes, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'Notes')),
                          const SizedBox(height: 8),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: _monitoring,
                            onChanged: (v) => setState(() => _monitoring = v),
                            title: const Text('Monitor this server'),
                            subtitle: const Text('Poll metrics in the background. Turn off for hosts that are often offline.'),
                          ),
                        ],
                      ),
                    ),
                    if (_status != null) ...[
                      const SizedBox(height: 16),
                      StaleBanner(
                        message: _status!,
                        icon: _statusError ? Icons.error_outline : (_busy ? Icons.sync : Icons.check_circle_outline),
                        color: _statusError ? AppColors.danger : (_busy ? AppColors.info : AppColors.success),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        TextButton(onPressed: _busy ? null : () => Navigator.of(context).maybePop(), child: const Text('Cancel')),
                        OutlinedButton(onPressed: _busy ? null : _saveOnly, child: const Text('Save')),
                        FilledButton.icon(
                          onPressed: _busy ? null : _saveAndConnect,
                          icon: _busy
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.link, size: 18),
                          label: const Text('Save and connect'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
