import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/users.dart';
import '../../services/users/user_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../shell/app_shell.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'add_server_screen.dart';
import 'settings_screen.dart';

/// A user's round picture: their photo, or their initials (1.6.0).
class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, required this.user, this.size = 36});
  final AppUser user;
  final double size;

  @override
  Widget build(BuildContext context) {
    final a = user.avatar;
    final color = user.admin ? AppColors.primary : AppColors.teal;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: color.withValues(alpha: 0.8), width: 1.5)),
      child: ClipOval(
        child: a != null
            ? Image.memory(a, fit: BoxFit.cover, width: size, height: size, gaplessPlayback: true, semanticLabel: user.name)
            : ColoredBox(
                color: color.withValues(alpha: 0.22),
                child: Center(
                  child: Text(user.initials, style: TextStyle(fontWeight: FontWeight.w700, fontSize: size * 0.38, color: color)),
                ),
              ),
      ),
    );
  }
}

/// The round picture in the start page's top bar (1.6.0, owner: "at the area
/// of add server i should see round user profile dp, clicking it will show
/// popup for switch user, user settings, logout, and necessary settings").
class UserMenuButton extends ConsumerWidget {
  const UserMenuButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(usersProvider);
    final me = s.current;
    Future<void> open() async {
      final shell = ShellController.maybeOf(context);
      final choice = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ListTile(
              leading: UserAvatar(user: me, size: 44),
              title: Text(me.name, style: Neon.heading(ctx, size: 17)),
              subtitle: Text(me.admin ? (s.enabled ? 'Admin' : 'Admin · no password yet') : 'User'),
            ),
            const Divider(height: 1),
            if (s.enabled && s.users.length > 1)
              ListTile(leading: const Icon(Icons.switch_account_outlined), title: const Text('Switch user'), onTap: () => Navigator.of(ctx).pop('switch')),
            ListTile(
              leading: const Icon(Icons.manage_accounts_outlined),
              title: Text(me.admin ? 'Users' : 'My picture'),
              subtitle: me.admin ? Text(s.enabled ? '${s.users.length} users · what each may see' : 'Set up a password, then add users') : null,
              onTap: () => Navigator.of(ctx).pop('users'),
            ),
            if (me.can(Perm.serversManage))
              ListTile(leading: const Icon(Icons.add), title: const Text('Add server'), onTap: () => Navigator.of(ctx).pop('add')),
            if (me.can(Perm.settings)) ...[
              ListTile(leading: const Icon(Icons.dashboard_customize_outlined), title: const Text('Arrange pages'), onTap: () => Navigator.of(ctx).pop('layout')),
              ListTile(leading: const Icon(Icons.settings_outlined), title: const Text('Settings'), onTap: () => Navigator.of(ctx).pop('settings')),
            ],
            if (s.enabled) ListTile(leading: const Icon(Icons.logout), title: const Text('Log out'), onTap: () => Navigator.of(ctx).pop('logout')),
          ]),
        ),
      );
      if (!context.mounted) return;
      final users = ref.read(servicesProvider).users;
      switch (choice) {
        case 'switch':
          users.logOut();
        case 'users':
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UsersScreen()));
        case 'add':
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AddServerScreen()));
        case 'layout':
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen(initialTab: SettingsTab.layout)));
        case 'settings':
          shell?.select(AppSection.settings);
        case 'logout':
          users.logOut();
      }
    }

    return Semantics(
      button: true,
      label: '${me.name}, account menu',
      excludeSemantics: true,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: open,
        child: Padding(padding: const EdgeInsets.all(6), child: UserAvatar(user: me, size: 40)),
      ),
    );
  }
}

/// "Who is using HomeOps?" (1.6.0): shown when users are set up and nobody
/// is chosen on this device (after Log out or Switch user). A user is
/// chosen with one tap; the admin signs in with the user name and password.
class WhoIsUsing extends ConsumerWidget {
  const WhoIsUsing({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(usersProvider);
    final users = ref.read(servicesProvider).users;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('Who is using HomeOps?', style: Neon.heading(context, size: 24), textAlign: TextAlign.center),
                const SizedBox(height: 24),
                Wrap(spacing: 20, runSpacing: 20, alignment: WrapAlignment.center, children: [
                  for (final u in s.users)
                    Semantics(
                      button: true,
                      label: u.admin ? '${u.name}, admin, sign in' : u.name,
                      excludeSemantics: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () async {
                          if (u.admin) {
                            await showAdminSignIn(context, ref);
                          } else {
                            users.switchTo(u.id);
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            UserAvatar(user: u, size: 84),
                            const SizedBox(height: 8),
                            Text(u.name, style: Neon.heading(context, size: 15)),
                            Text(u.admin ? 'Admin · password' : 'Tap to start', style: Neon.muted(context, size: 12)),
                          ]),
                        ),
                      ),
                    ),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The admin's sign-in: user name and password. True when signed in.
Future<bool> showAdminSignIn(BuildContext context, WidgetRef ref) async {
  final r = await showDialog<Object>(context: context, builder: (_) => const _AdminSignInDialog());
  if (r == _forgot && context.mounted) return showForgotAdminPassword(context);
  return r == true;
}

/// What the sign-in and the password dialogs return for "Forgot password?".
const _forgot = 'forgot';

/// Forgot the admin password (1.8.0): the sync passphrase shows that it is
/// the owner, then a new password. True when it was set (the admin is then
/// the user on this device).
Future<bool> showForgotAdminPassword(BuildContext context) async =>
    await showDialog<bool>(context: context, builder: (_) => const _ForgotPasswordDialog()) ?? false;

class _ForgotPasswordDialog extends ConsumerStatefulWidget {
  const _ForgotPasswordDialog();

  @override
  ConsumerState<_ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends ConsumerState<_ForgotPasswordDialog> {
  final _passphrase = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _again = TextEditingController();

  /// Whether the passphrase can be checked here; null while finding out.
  bool? _can;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _user.text = ref.read(usersProvider).login?.username ?? '';
    unawaited(ref.read(servicesProvider).sync.canCheckPassphrase().then((v) {
      if (mounted) setState(() => _can = v);
    }));
  }

  @override
  void dispose() {
    for (final c in [_passphrase, _user, _pass, _again]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_pass.text != _again.text) {
      setState(() => _error = 'The two passwords are not the same.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final services = ref.read(servicesProvider);
    final err = await services.users.resetAdmin(
      passphrase: _passphrase.text,
      username: _user.text,
      password: _pass.text,
      check: services.sync.checkPassphrase,
    );
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop(true);
      showSnack(context, 'New password saved. Your other devices with sync and HomeOps Web get it too.');
    } else {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final can = _can;
    return AlertDialog(
      title: const Text('Forgot the admin password'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (can == null)
            const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
          else if (!can)
            Text(UserService.forgotWithoutSync, style: Neon.muted(context, size: 13))
          else ...[
            Text('Your sync passphrase shows that it is you. Then choose a new password.', style: Neon.muted(context, size: 13)),
            const SizedBox(height: 8),
            TextField(controller: _passphrase, autofocus: true, obscureText: true, decoration: const InputDecoration(labelText: 'Sync passphrase')),
            const SizedBox(height: 8),
            TextField(controller: _user, decoration: const InputDecoration(labelText: 'User name (to sign in)')),
            const SizedBox(height: 8),
            TextField(controller: _pass, obscureText: true, decoration: const InputDecoration(labelText: 'New password (at least 6)')),
            const SizedBox(height: 8),
            TextField(
              controller: _again,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'New password again'),
              onSubmitted: (_) => _busy ? null : _save(),
            ),
          ],
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: Text(can == true ? 'Cancel' : 'Close')),
        if (can == true)
          FilledButton(
            onPressed: _busy ? null : _save,
            child: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Set the new password'),
          ),
      ],
    );
  }
}

class _AdminSignInDialog extends ConsumerStatefulWidget {
  const _AdminSignInDialog();

  @override
  ConsumerState<_AdminSignInDialog> createState() => _AdminSignInDialogState();
}

class _AdminSignInDialogState extends ConsumerState<_AdminSignInDialog> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ref.read(servicesProvider).users.signInAdmin(_user.text, _pass.text);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = 'The user name or the password is not right.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Admin sign-in'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: _user, autofocus: true, decoration: const InputDecoration(labelText: 'User name'), textInputAction: TextInputAction.next),
        const SizedBox(height: 8),
        TextField(
          controller: _pass,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Password'),
          onSubmitted: (_) => _busy ? null : _go(),
        ),
        // 1.8.0 (owner: "there is no way to recover if admin forgets his
        // password").
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(_forgot), child: const Text('Forgot password?')),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
      ]),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy ? null : _go,
          child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Sign in'),
        ),
      ],
    );
  }
}

/// A picture from the device, made small and square (192 px PNG).
Future<Uint8List?> pickAvatar() async {
  final files = await FilePicker.pickFiles(dialogTitle: 'Choose a picture', type: FileType.image);
  if (files.isEmpty) return null;
  try {
    final bytes = await files.first.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 256);
    final frame = await codec.getNextFrame();
    final img = frame.image;
    // The middle square.
    final side = img.width < img.height ? img.width : img.height;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    const out = 192.0;
    canvas.drawImageRect(
      img,
      ui.Rect.fromLTWH((img.width - side) / 2, (img.height - side) / 2, side.toDouble(), side.toDouble()),
      const ui.Rect.fromLTWH(0, 0, out, out),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final square = await recorder.endRecording().toImage(out.toInt(), out.toInt());
    final png = await square.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    square.dispose();
    return png?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}

/// Users and what each may see (1.6.0). The admin sets up the sign-in, adds
/// people and ticks what they may see and do; other users can change only
/// their own picture.
class UsersScreen extends ConsumerWidget {
  const UsersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(usersProvider);
    final users = ref.read(servicesProvider).users;
    final me = s.current;

    Future<void> picture(AppUser u) async {
      final png = await pickAvatar();
      if (png != null) users.setAvatar(u.id, png);
    }

    if (!me.admin) {
      return PageScaffold(
        title: 'My picture',
        body: ListView(padding: pagePadding(context), children: [
          Center(child: UserAvatar(user: me, size: 120)),
          const SizedBox(height: 12),
          Center(child: Text(me.name, style: Neon.heading(context, size: 18))),
          const SizedBox(height: 16),
          Center(
            child: Wrap(spacing: 8, children: [
              FilledButton.icon(onPressed: () => picture(me), icon: const Icon(Icons.photo_outlined, size: 18), label: const Text('Choose a picture')),
              if (me.avatar != null) TextButton(onPressed: () => users.setAvatar(me.id, null), child: const Text('Remove the picture')),
            ]),
          ),
        ]),
      );
    }

    return PageScaffold(
      title: 'Users',
      subtitle: s.enabled ? 'Who may see what in HomeOps' : 'Only you so far',
      actions: [
        if (s.enabled)
          FilledButton.icon(
            onPressed: () async {
              final name = await promptText(context, title: 'New user', label: 'Name');
              if (name == null || name.trim().isEmpty || !context.mounted) return;
              final u = users.newUser(name);
              final err = users.saveUser(u);
              if (err != null) {
                showSnack(context, err, error: true);
                return;
              }
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => UserEditScreen(userId: u.id)));
            },
            icon: const Icon(Icons.person_add_alt, size: 18),
            label: const Text('User'),
          ),
      ],
      body: ListView(padding: pagePadding(context), children: [
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              UserAvatar(user: s.admin, size: 56),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.admin.name, style: Neon.heading(context, size: 17)),
                  Text(s.enabled ? 'Admin · user name "${s.login!.username}" · may do everything' : 'Admin · no password yet', style: Neon.muted(context, size: 12.5)),
                ]),
              ),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 6, children: [
              FilledButton.tonalIcon(
                onPressed: () => showAdminSetup(context, ref),
                icon: const Icon(Icons.key_outlined, size: 18),
                label: Text(s.enabled ? 'Name, user name, password' : 'Set up the admin\'s sign-in'),
              ),
              OutlinedButton.icon(onPressed: () => picture(s.admin), icon: const Icon(Icons.photo_outlined, size: 18), label: const Text('Picture')),
              if (s.admin.avatar != null) TextButton(onPressed: () => users.setAvatar(AppUser.adminId, null), child: const Text('Remove picture')),
            ]),
            if (!s.enabled)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Give yourself a user name and a password first. Then add people (for example a guest): they see only what you allow, '
                  'and to come back to everything you sign in with your password. Google, medicines and messages stay yours.',
                  style: Neon.muted(context, size: 12.5),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        for (final u in s.users.where((u) => !u.admin))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: AppCard(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: UserAvatar(user: u, size: 44),
                title: Text(u.name),
                subtitle: Text('${u.perms.length} of ${Perm.values.length} allowed'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => UserEditScreen(userId: u.id))),
              ),
            ),
          ),
        if (s.enabled) ...[
          const SizedBox(height: 8),
          Text(
            'On a device you hand over, open the round picture → Switch user and pick the person. Your Google calendar, tasks, '
            'medicines and messages are never shown to a user unless you allow them.',
            style: Neon.muted(context, size: 12.5),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () async {
                final pass = await promptText(context, title: 'Turn users off?', label: 'Your password', obscure: true, confirmLabel: 'Turn off');
                if (pass == null || !context.mounted) return;
                final ok = await users.disable(pass);
                if (context.mounted) showSnack(context, ok ? 'Users are off: HomeOps is yours alone again' : 'The password is not right', error: !ok);
              },
              icon: const Icon(Icons.group_off_outlined, size: 18, color: AppColors.danger),
              label: const Text('Turn users off', style: TextStyle(color: AppColors.danger)),
            ),
          ),
        ],
      ]),
    );
  }
}

/// Sets up or changes the admin's name, user name and password.
Future<void> showAdminSetup(BuildContext context, WidgetRef ref) async {
  final r = await showDialog<Object>(context: context, builder: (_) => const _AdminSetupDialog());
  if (r == _forgot && context.mounted) await showForgotAdminPassword(context);
}

class _AdminSetupDialog extends ConsumerStatefulWidget {
  const _AdminSetupDialog();

  @override
  ConsumerState<_AdminSetupDialog> createState() => _AdminSetupDialogState();
}

class _AdminSetupDialogState extends ConsumerState<_AdminSetupDialog> {
  late final UsersState _s = ref.read(usersProvider);
  late final _name = TextEditingController(text: _s.admin.name == 'Admin' ? '' : _s.admin.name);
  late final _user = TextEditingController(text: _s.login?.username ?? '');
  final _old = TextEditingController();
  final _pass = TextEditingController();
  final _again = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _user, _old, _pass, _again]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_pass.text != _again.text) {
      setState(() => _error = 'The two passwords are not the same.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await ref.read(servicesProvider).users.setAdmin(name: _name.text, username: _user.text, password: _pass.text, oldPassword: _old.text);
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop();
      showSnack(context, 'Saved. Keep the password safe: it is needed to come back as admin.');
    } else {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_s.enabled ? 'Admin sign-in' : 'Set up the admin'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Your name (shown)')),
          const SizedBox(height: 8),
          TextField(controller: _user, decoration: const InputDecoration(labelText: 'User name (to sign in)')),
          if (_s.enabled) ...[
            const SizedBox(height: 8),
            TextField(controller: _old, obscureText: true, decoration: const InputDecoration(labelText: 'Current password')),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(_forgot), child: const Text('Forgot it?')),
            ),
          ],
          const SizedBox(height: 8),
          TextField(controller: _pass, obscureText: true, decoration: const InputDecoration(labelText: 'New password (at least 6)')),
          const SizedBox(height: 8),
          TextField(controller: _again, obscureText: true, decoration: const InputDecoration(labelText: 'New password again')),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save'),
        ),
      ],
    );
  }
}

/// One user: name, picture, and what they may see and do.
class UserEditScreen extends ConsumerWidget {
  const UserEditScreen({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(usersProvider);
    final users = ref.read(servicesProvider).users;
    final u = s.users.where((x) => x.id == userId).firstOrNull;
    if (u == null) return const PageScaffold(title: 'User', body: Center(child: Text('This user was removed.')));
    void save(AppUser v) {
      final err = users.saveUser(v);
      if (err != null) showSnack(context, err, error: true);
    }

    final groups = <String, List<Perm>>{};
    for (final p in Perm.values) {
      (groups[p.group] ??= []).add(p);
    }
    return PageScaffold(
      title: u.name,
      subtitle: 'What ${u.name} may see and do',
      actions: [
        IconButton(
          tooltip: 'Remove ${u.name}',
          icon: const Icon(Icons.delete_outline, color: AppColors.danger),
          onPressed: () async {
            final ok = await confirmAction(context, title: 'Remove ${u.name}?', message: 'A device that ${u.name} uses then asks who is using it.', confirmLabel: 'Remove', destructive: true);
            if (ok && context.mounted && users.deleteUser(u.id)) Navigator.of(context).pop();
          },
        ),
      ],
      body: ListView(padding: pagePadding(context), children: [
        Row(children: [
          UserAvatar(user: u, size: 56),
          const SizedBox(width: 12),
          Expanded(child: Text(u.name, style: Neon.heading(context, size: 18))),
          TextButton(
            onPressed: () async {
              final name = await promptText(context, title: 'Name', label: 'Name', initial: u.name);
              if (name != null && name.trim().isNotEmpty) save(u.copyWith(name: name.trim()));
            },
            child: const Text('Rename'),
          ),
          TextButton(
            onPressed: () async {
              final png = await pickAvatar();
              if (png != null) users.setAvatar(u.id, png);
            },
            child: const Text('Picture'),
          ),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          OutlinedButton(onPressed: () => save(u.copyWith(perms: guestPreset)), child: const Text('Guest (as you described)')),
          OutlinedButton(onPressed: () => save(u.copyWith(perms: Perm.values.where((p) => p != Perm.settings && p != Perm.serversManage).toSet())), child: const Text('Almost everything')),
          OutlinedButton(onPressed: () => save(u.copyWith(perms: const {})), child: const Text('Nothing')),
        ]),
        const SizedBox(height: 8),
        for (final e in groups.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SectionHeader(title: e.key, icon: Icons.lock_open_outlined),
                for (final p in e.value)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(p.label),
                    value: u.perms.contains(p),
                    onChanged: (v) => save(u.copyWith(perms: v ? {...u.perms, p} : ({...u.perms}..remove(p)))),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// A small text prompt (name, password).
Future<String?> promptText(BuildContext context, {required String title, required String label, String initial = '', bool obscure = false, String confirmLabel = 'OK'}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, obscureText: obscure, decoration: InputDecoration(labelText: label), onSubmitted: (v) => Navigator.of(ctx).pop(v)),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(c.text), child: Text(confirmLabel)),
      ],
    ),
  );
}

/// Users of this device (for UserService checks outside widgets).
UserService usersOf(WidgetRef ref) => ref.read(servicesProvider).users;
