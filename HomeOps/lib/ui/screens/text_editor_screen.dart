import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../services/files/path_safety.dart';
import '../../services/files/sftp_service.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';

/// Edits a remote text file. Saves atomically and detects concurrent changes.
class TextEditorScreen extends ConsumerStatefulWidget {
  const TextEditorScreen({super.key, required this.server, required this.path});
  final ServerConfig server;
  final String path;

  @override
  ConsumerState<TextEditorScreen> createState() => _TextEditorScreenState();
}

class _TextEditorScreenState extends ConsumerState<TextEditorScreen> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  RemoteTextFile? _file;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _load();
    _controller.addListener(() {
      final dirty = _file != null && _controller.text != _file!.content;
      if (dirty != _dirty) setState(() => _dirty = dirty);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final f = await ref.read(servicesProvider).files.readText(widget.server, widget.path);
      setState(() {
        _file = f;
        _controller.text = f.content;
        _dirty = false;
      });
    } on RemoteFileException catch (e) {
      setState(() => _error = e.message);
    } on ConnectionFailure catch (f) {
      setState(() => _error = f.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save({bool force = false}) async {
    if (_file == null || _saving) return;
    final warning = PathSafety.warningFor(widget.path);
    if (warning != null && !force) {
      final ok = await confirmAction(
        context,
        title: 'Save system file?',
        message: 'You are about to change ${widget.path} on ${widget.server.name}.',
        warning: warning,
        confirmLabel: 'Save',
        destructive: true,
      );
      if (!ok) return;
    }
    setState(() => _saving = true);
    try {
      final saved = await ref.read(servicesProvider).files.writeText(
            widget.server,
            widget.path,
            _controller.text,
            original: _file,
            force: force,
          );
      setState(() {
        _file = saved;
        _dirty = false;
      });
      if (mounted) showSnack(context, 'Saved ${Fmt.bytes(saved.size)}');
    } on RemoteFileException catch (e) {
      if (!mounted) return;
      if (e.message.contains('changed on the server')) {
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('File changed on the server'),
            content: const Text('Someone else modified this file after you opened it. Overwrite their changes or reload?'),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop('cancel'), child: const Text('Cancel')),
              TextButton(onPressed: () => Navigator.of(ctx).pop('reload'), child: const Text('Reload (discard mine)')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                onPressed: () => Navigator.of(ctx).pop('overwrite'),
                child: const Text('Overwrite'),
              ),
            ],
          ),
        );
        if (choice == 'overwrite') {
          setState(() => _saving = false);
          await _save(force: true);
          return;
        }
        if (choice == 'reload') await _load();
      } else {
        showSnack(context, e.message, error: true);
      }
    } on ConnectionFailure catch (f) {
      if (mounted) showSnack(context, f.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty) return true;
    return confirmAction(
      context,
      title: 'Discard changes?',
      message: 'Your unsaved changes to ${widget.path} will be lost.',
      confirmLabel: 'Discard',
      destructive: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final warning = PathSafety.warningFor(widget.path);
    final lines = '\n'.allMatches(_controller.text).length + 1;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          setState(() => _dirty = false);
          Navigator.of(context).pop();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
        },
        child: PageScaffold(
          title: '${_dirty ? '● ' : ''}${widget.path.split('/').last}',
          subtitle: '${widget.server.name}:${widget.path}',
          actions: [
            IconButton(tooltip: 'Reload', icon: const Icon(Icons.refresh), onPressed: _loading ? null : () async {
              if (await _confirmDiscard()) _load();
            }),
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: _dirty && !_saving ? _save : null,
              icon: _saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save, size: 18),
              label: const Text('Save'),
            ),
          ],
          body: _loading
              ? const LoadingState(message: 'Opening file…')
              : _error != null
                  ? ErrorState(title: 'Cannot open file', message: _error!, onRetry: _load)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (warning != null) StaleBanner(message: warning, icon: Icons.warning_amber, color: AppColors.warning),
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surfaceContainerLowest,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: theme.colorScheme.outlineVariant),
                              ),
                              child: TextField(
                                controller: _controller,
                                focusNode: _focus,
                                expands: true,
                                maxLines: null,
                                minLines: null,
                                keyboardType: TextInputType.multiline,
                                autocorrect: false,
                                enableSuggestions: false,
                                smartDashesType: SmartDashesType.disabled,
                                smartQuotesType: SmartQuotesType.disabled,
                                textAlignVertical: TextAlignVertical.top,
                                style: monoStyle(context, size: 13),
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  filled: false,
                                  contentPadding: EdgeInsets.all(12),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '$lines lines · ${Fmt.bytes(_controller.text.length)} · UTF-8'
                            '${_file?.hadCrlf ?? false ? ' · CRLF' : ' · LF'}'
                            '${_file?.mode != null ? ' · ${Fmt.permissions(_file!.mode)}' : ''} · Ctrl+S to save',
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
        ),
      ),
    );
  }
}
