import 'dart:io';

import '../../webapp/web_page.dart' show saveInBrowser;

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/formatters.dart';
import '../../core/validators.dart';
import '../../models/connection.dart';
import '../../models/remote_file.dart';
import '../../models/server.dart';
import '../../services/files/path_safety.dart';
import '../../services/files/sftp_service.dart';
import '../../services/files/transfer_manager.dart';
import '../../services/media/media_service.dart';
import '../../services/media/media_stream.dart';
import '../neon/neon.dart';
import '../../state/providers.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import 'text_editor_screen.dart';

bool get _desktop => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

class FilesScreen extends ConsumerWidget {
  const FilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serversProvider).value ?? const [];
    final server = resolveSelectedServer(ref, servers);
    return PageScaffold(
      scrollUnderBar: true,
      title: 'Files',
      subtitle: 'SFTP file manager',
      actions: [
        const TransfersButton(),
        if (servers.isNotEmpty) ServerPicker(servers: servers, selected: server),
      ],
      body: server == null
          ? const EmptyState(icon: Icons.dns_outlined, title: 'No servers', message: 'Add a server to browse its files.')
          : FileBrowser(key: ValueKey(server.id), server: server),
    );
  }
}

/// Internal clipboard for copy / cut & paste of remote files.
class _RemoteClipboard {
  String? serverId;
  List<RemoteEntry> entries = const [];
  bool cut = false;

  bool get isEmpty => entries.isEmpty;
}

final _clipboard = _RemoteClipboard();

enum _Sort { name, size, modified, type }

class FileBrowser extends ConsumerStatefulWidget {
  const FileBrowser({super.key, required this.server});
  final ServerConfig server;

  @override
  ConsumerState<FileBrowser> createState() => _FileBrowserState();
}

class _FileBrowserState extends ConsumerState<FileBrowser> {
  String? _path;
  List<RemoteEntry> _entries = const [];
  List<RemoteEntry>? _searchResults;
  String _searchQuery = '';
  bool _loading = true;
  String? _error;
  final Set<String> _selected = {};
  _Sort _sort = _Sort.name;
  bool _asc = true;
  late bool _showHidden = ref.read(settingsProvider).showHiddenFiles;
  final _filter = TextEditingController();
  final List<String> _history = [];

  SftpService get _files => ref.read(servicesProvider).files;
  TransferManager get _transfers => ref.read(servicesProvider).transfers;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final home = await _files.home(widget.server);
      await _open(home, record: false);
    } on ConnectionFailure catch (f) {
      _fail(f.message);
    } on RemoteFileException catch (e) {
      _fail(e.message);
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _loading = false;
    });
  }

  Future<void> _open(String path, {bool record = true}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _files.list(widget.server, path);
      if (!mounted) return;
      setState(() {
        if (record && _path != null && _path != path) _history.add(_path!);
        _path = path;
        _entries = list;
        _searchResults = null;
        _selected.clear();
        _loading = false;
      });
    } on ConnectionFailure catch (f) {
      _fail(f.message);
    } on RemoteFileException catch (e) {
      _fail(e.message);
    }
  }

  Future<void> _refresh() async {
    if (_path != null) await _open(_path!, record: false);
  }

  List<RemoteEntry> get _visible {
    final q = _filter.text.trim().toLowerCase();
    final src = _searchResults ?? _entries;
    final list = src.where((e) => (_showHidden || !e.isHidden) && (q.isEmpty || e.name.toLowerCase().contains(q))).toList();
    int cmp(RemoteEntry a, RemoteEntry b) {
      if (a.isBrowsable != b.isBrowsable) return a.isBrowsable ? -1 : 1;
      final r = switch (_sort) {
        _Sort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        _Sort.size => (a.size ?? 0).compareTo(b.size ?? 0),
        _Sort.modified => (a.modified ?? DateTime(0)).compareTo(b.modified ?? DateTime(0)),
        _Sort.type => a.extension.compareTo(b.extension),
      };
      return _asc ? r : -r;
    }

    return list..sort(cmp);
  }

  List<RemoteEntry> get _selection => (_searchResults ?? _entries).where((e) => _selected.contains(e.path)).toList();

  Future<void> _run(String label, Future<void> Function() op, {bool refresh = true}) async {
    try {
      await op();
      if (refresh) await _refresh();
    } on RemoteFileException catch (e) {
      if (mounted) showSnack(context, '$label: ${e.message}', error: true);
    } on ConnectionFailure catch (f) {
      if (mounted) showSnack(context, '$label: ${f.message}', error: true);
    }
  }

  Future<void> _newFolder() async {
    final name = await promptText(context, title: 'New folder', label: 'Name', validator: Validators.fileNameField, confirmLabel: 'Create');
    if (name == null || _path == null) return;
    await _run('Create folder', () => _files.mkdir(widget.server, RemotePath.join(_path!, name.trim())));
  }

  Future<void> _newFile() async {
    final name = await promptText(context, title: 'New file', label: 'Name', validator: Validators.fileNameField, confirmLabel: 'Create');
    if (name == null || _path == null) return;
    final path = RemotePath.join(_path!, name.trim());
    await _run('Create file', () => _files.createFile(widget.server, path));
    if (mounted) _openEntry(RemoteEntry(name: name.trim(), path: path, type: RemoteEntryType.file, size: 0));
  }

  Future<void> _rename(RemoteEntry e) async {
    final name = await promptText(context, title: 'Rename', label: 'New name', initial: e.name, validator: Validators.fileNameField, confirmLabel: 'Rename');
    if (name == null || name.trim() == e.name || !mounted) return;
    final warning = PathSafety.warningFor(e.path);
    if (warning != null) {
      final ok = await confirmAction(context, title: 'Rename system item?', message: 'Rename ${e.path}?', warning: warning, destructive: true, confirmLabel: 'Rename');
      if (!ok) return;
    }
    await _run('Rename', () => _files.rename(widget.server, e.path, RemotePath.join(RemotePath.parent(e.path), name.trim())));
  }

  Future<void> _delete(List<RemoteEntry> items) async {
    if (items.isEmpty) return;
    final dirs = items.where((e) => e.isDirectory).length;
    final warnings = items.map((e) => PathSafety.warningFor(e.path)).whereType<String>().toSet();
    final ok = await confirmAction(
      context,
      title: items.length == 1 ? 'Delete ${items.first.name}?' : 'Delete ${items.length} items?',
      message: '${dirs > 0 ? 'Folders are deleted with all their contents. ' : ''}This cannot be undone.\n\n'
          '${items.take(6).map((e) => e.path).join('\n')}${items.length > 6 ? '\n…' : ''}',
      confirmLabel: 'Delete',
      destructive: true,
      warning: warnings.isEmpty ? null : warnings.first,
      requireTyping: (dirs > 0 || warnings.isNotEmpty) ? 'delete' : null,
    );
    if (!ok) return;
    if (!mounted) return;
    var cancelled = false;
    final progress = ValueNotifier<String>('');
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Deleting…'),
        content: ValueListenableBuilder(
          valueListenable: progress,
          builder: (_, v, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [const LinearProgressIndicator(), const SizedBox(height: 10), Text(v, maxLines: 2, overflow: TextOverflow.ellipsis)],
          ),
        ),
        actions: [TextButton(onPressed: () => cancelled = true, child: const Text('Stop'))],
      ),
    );
    try {
      final n = await _files.delete(widget.server, items, onProgress: (p) => progress.value = p, isCancelled: () => cancelled);
      if (mounted) showSnack(context, 'Deleted $n item(s)');
    } on RemoteFileException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } on ConnectionFailure catch (f) {
      if (mounted) showSnack(context, f.message, error: true);
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      progress.dispose();
      await _refresh();
    }
  }

  void _copyToClipboard(List<RemoteEntry> items, {required bool cut}) {
    _clipboard
      ..serverId = widget.server.id
      ..entries = List.of(items)
      ..cut = cut;
    setState(() => _selected.clear());
    showSnack(context, '${items.length} item(s) ${cut ? 'cut' : 'copied'}. Open the destination folder and paste.');
  }

  Future<void> _paste() async {
    if (_clipboard.isEmpty || _path == null) return;
    if (_clipboard.serverId != widget.server.id) {
      showSnack(context, 'Paste works within the same server. Download and upload to copy between servers.', error: true);
      return;
    }
    final names = _entries.map((e) => e.name).toSet();
    final conflicts = _clipboard.entries.where((e) => names.contains(e.name) && RemotePath.parent(e.path) != _path).toList();
    if (conflicts.isNotEmpty && !_clipboard.cut) {
      final ok = await confirmAction(
        context,
        title: 'Overwrite existing items?',
        message: '${conflicts.map((e) => e.name).join(', ')} already exist here and will be overwritten.',
        confirmLabel: 'Overwrite',
        destructive: true,
      );
      if (!ok) return;
    }
    final paths = _clipboard.entries.map((e) => e.path).toList();
    if (_clipboard.cut) {
      await _run('Move', () => _files.move(widget.server, paths, _path!));
      _clipboard.entries = const [];
    } else {
      await _run('Copy', () => _files.copy(widget.server, paths, _path!));
    }
  }

  Future<void> _upload() async {
    if (_path == null) return;
    final files = await FilePicker.pickFiles(dialogTitle: 'Upload to ${widget.server.name}:$_path');
    if (files.isEmpty || !mounted) return;
    final existing = _entries.map((e) => e.name).toSet();
    final conflicts = files.where((f) => existing.contains(f.name)).map((f) => f.name).toList();
    var overwrite = false;
    if (conflicts.isNotEmpty) {
      overwrite = await confirmAction(
        context,
        title: 'Replace existing files?',
        message: '${conflicts.join(', ')} already exist in $_path. Replace them? Existing permissions are kept.',
        confirmLabel: 'Replace',
        destructive: true,
      );
      if (!overwrite) {
        final remaining = files.where((f) => !existing.contains(f.name)).toList();
        if (remaining.isEmpty) return;
        files.retainWhere((f) => !existing.contains(f.name));
      }
    }
    for (final f in files) {
      final size = f.lengthSync() ?? await f.length();
      _transfers.upload(
        server: widget.server,
        remoteDir: _path!,
        name: f.name,
        localPath: f.path,
        localStream: f.path == null ? f.readAsByteStream : null,
        size: size,
        overwrite: overwrite,
      );
    }
    if (!mounted) return;
    showSnack(context, 'Uploading ${files.length} file(s)…');
    _watchTransfers();
  }

  void _watchTransfers() {
    // Refresh the listing when the current batch finishes.
    final active = _transfers.tasks.value.where((t) => t.isActive).toList();
    Future.wait(active.map(_transfers.wait)).then((_) {
      if (mounted) _refresh();
    });
  }

  Future<String?> _downloadDir() async {
    if (_desktop) {
      final initial = (await getDownloadsDirectory())?.path;
      final uri = await FilePicker.pickDirectory(dialogTitle: 'Save to folder', initialDirectory: initial);
      return uri?.toFilePath();
    }
    final base = Platform.isAndroid ? (await getExternalStorageDirectory()) ?? await getApplicationDocumentsDirectory() : await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'Downloads', widget.server.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')));
    await dir.create(recursive: true);
    return dir.path;
  }

  /// HomeOps Web (1.7.0): the browser has no folder to write to, so each
  /// file is read here and handed to the browser as a download.
  Future<void> _downloadInBrowser(List<RemoteEntry> items) async {
    final files = items.where((e) => !e.isDirectory).toList();
    if (files.length < items.length) showSnack(context, 'Folders can be downloaded in the HomeOps app; in the browser only files.');
    final sftp = ref.read(servicesProvider).files;
    for (final e in files) {
      if (!mounted) return;
      showSnack(context, 'Downloading ${e.name}…');
      try {
        final bytes = await sftp.readBytes(widget.server, RemotePath.join(_path!, e.name));
        saveInBrowser(e.name, bytes);
      } catch (err) {
        if (mounted) showSnack(context, '${e.name}: $err', error: true);
      }
    }
  }

  Future<void> _download(List<RemoteEntry> items) async {
    if (items.isEmpty) return;
    if (kIsWeb) return _downloadInBrowser(items);
    final dir = await _downloadDir();
    if (dir == null || !mounted) return;
    final tasks = <TransferTask>[];
    for (final e in items) {
      final local = p.join(dir, e.isDirectory ? '${e.name}.tar.gz' : e.name);
      var overwrite = false;
      if (File(local).existsSync()) {
        overwrite = await confirmAction(
          context,
          title: 'Replace local file?',
          message: '$local already exists. Replace it?',
          confirmLabel: 'Replace',
          destructive: true,
        );
        if (!overwrite) continue;
      }
      tasks.add(e.isDirectory
          ? _transfers.downloadFolderArchive(server: widget.server, folder: e, localPath: local, overwrite: overwrite)
          : _transfers.download(server: widget.server, remote: e, localPath: local, overwrite: overwrite));
    }
    if (tasks.isEmpty || !mounted) return;
    showSnack(context, 'Downloading ${tasks.length} item(s) to $dir');
    if (!_desktop) {
      for (final t in tasks) {
        _transfers.wait(t).then((state) {
          if (state == TransferState.completed && mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
              // Closes by itself like the Undo bar (a bar with a button
              // otherwise stays until closed).
              persist: false,
              duration: const Duration(seconds: 6),
              content: Text('${t.name} downloaded'),
              action: SnackBarAction(
                label: 'Share / Save',
                onPressed: () => SharePlus.instance.share(ShareParams(files: [XFile(t.localPath)])),
              ),
            ));
          }
        });
      }
    }
  }

  /// Streams a video or audio file to VLC or another player on this device.
  Future<void> _play(RemoteEntry e) async {
    final media = ref.read(servicesProvider).media;
    try {
      final r = await media.play(widget.server, e);
      if (!mounted) return;
      switch (r) {
        case PlayerResult.vlc:
          showSnack(context, 'Playing ${e.name} in VLC. Keep HomeOps open in the background while you watch.');
        case PlayerResult.chooser:
          showSnack(context, 'Choose a player for ${e.name}. VLC plays almost every format.');
        case PlayerResult.defaultApp:
          showSnack(context, 'Playing ${e.name} in the default player. If it does not play, install VLC (free).');
        case PlayerResult.failed:
          showSnack(context, 'No video player was found. Install VLC (free) from your app store.', error: true);
      }
    } on RemoteFileException catch (x) {
      if (mounted) showSnack(context, x.message, error: true);
    } on ConnectionFailure catch (f) {
      if (mounted) showSnack(context, f.message, error: true);
    } catch (x) {
      if (mounted) showSnack(context, 'Could not start streaming: $x', error: true);
    }
  }

  Future<void> _openEntry(RemoteEntry e) async {
    if (e.isBrowsable) {
      await _open(e.isSymlink && e.linkTarget != null ? await _files.realPath(widget.server, e.path) : e.path);
      return;
    }
    if ((e.isFile || e.isSymlink) && MediaTypes.isMedia(e.name)) {
      // HomeOps Web: no player app to stream to; the details (Download).
      if (kIsWeb) {
        _properties(e);
        return;
      }
      await _play(e);
      return;
    }
    if (e.isFile || e.isSymlink) {
      if (TextDetect.hasBinaryExtension(e.name) || (e.size ?? 0) > TextDetect.maxEditableBytes) {
        _properties(e);
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TextEditorScreen(server: widget.server, path: e.path)));
      await _refresh();
    }
  }

  Future<void> _search() async {
    final q = await promptText(context, title: 'Search in $_path', label: 'File name contains', initial: _searchQuery, confirmLabel: 'Search');
    if (q == null || q.trim().isEmpty || _path == null) return;
    setState(() {
      _loading = true;
      _searchQuery = q.trim();
    });
    try {
      final r = await _files.search(widget.server, _path!, q.trim());
      setState(() {
        _searchResults = r;
        _selected.clear();
      });
    } on ConnectionFailure catch (f) {
      if (mounted) showSnack(context, f.message, error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _properties(RemoteEntry e) {
    showDialog<void>(
      context: context,
      builder: (_) => _PropertiesDialog(
        server: widget.server,
        entry: e,
        onDownload: () => _download([e]),
        onChanged: _refresh,
      ),
    );
  }

  Future<void> _contextMenu(RemoteEntry e, Offset position) async {
    final v = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(position.dx, position.dy, position.dx, position.dy),
      items: [
        if (!kIsWeb && !e.isBrowsable && MediaTypes.isMedia(e.name)) const PopupMenuItem(value: 'play', child: Text('Play in VLC / player')),
        PopupMenuItem(value: 'open', child: Text(e.isBrowsable ? 'Open' : (MediaTypes.isMedia(e.name) ? 'Open' : 'Open / Edit'))),
        const PopupMenuItem(value: 'download', child: Text('Download')),
        const PopupMenuItem(value: 'rename', child: Text('Rename')),
        const PopupMenuItem(value: 'copy', child: Text('Copy')),
        const PopupMenuItem(value: 'cut', child: Text('Cut')),
        const PopupMenuItem(value: 'path', child: Text('Copy path')),
        const PopupMenuItem(value: 'props', child: Text('Properties')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'delete', child: Text('Delete', style: TextStyle(color: AppColors.danger))),
      ],
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'play':
        await _play(e);
      case 'open':
        await _openEntry(e);
      case 'download':
        await _download([e]);
      case 'rename':
        await _rename(e);
      case 'copy':
        _copyToClipboard([e], cut: false);
      case 'cut':
        _copyToClipboard([e], cut: true);
      case 'path':
        await copyToClipboard(context, e.path, what: 'Path copied');
      case 'props':
        _properties(e);
      case 'delete':
        await _delete([e]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    if (_path == null) {
      return _error != null ? ErrorState(message: _error!, onRetry: _init, title: 'Cannot open SFTP session') : const LoadingState(message: 'Opening SFTP session…');
    }
    final visible = _visible;
    final selection = _selection;
    final toolbar = Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: _history.isEmpty ? null : () => _open(_history.removeLast(), record: false),
        ),
        IconButton(
          tooltip: 'Up one level',
          icon: const Icon(Icons.arrow_upward),
          onPressed: _path == '/' ? null : () => _open(RemotePath.parent(_path!)),
        ),
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _loading ? null : _refresh),
        IconButton(tooltip: 'New folder', icon: const Icon(Icons.create_new_folder_outlined), onPressed: _newFolder),
        IconButton(tooltip: 'New file', icon: const Icon(Icons.note_add_outlined), onPressed: _newFile),
        IconButton(tooltip: 'Upload files', icon: const Icon(Icons.upload_file), onPressed: _upload),
        IconButton(
          tooltip: _clipboard.isEmpty ? 'Nothing to paste' : 'Paste ${_clipboard.entries.length} item(s) here',
          icon: const Icon(Icons.content_paste),
          onPressed: _clipboard.isEmpty ? null : _paste,
        ),
        IconButton(tooltip: 'Search below this folder', icon: const Icon(Icons.manage_search), onPressed: _search),
        IconButton(
          tooltip: _showHidden ? 'Hide hidden files' : 'Show hidden files',
          icon: Icon(_showHidden ? Icons.visibility : Icons.visibility_off_outlined),
          onPressed: () => setState(() => _showHidden = !_showHidden),
        ),
        PopupMenuButton<_Sort>(
          tooltip: 'Sort',
          icon: const Icon(Icons.sort),
          onSelected: (s) => setState(() {
            if (_sort == s) {
              _asc = !_asc;
            } else {
              _sort = s;
              _asc = true;
            }
          }),
          itemBuilder: (_) => [
            for (final s in _Sort.values)
              CheckedPopupMenuItem(value: s, checked: _sort == s, child: Text('Sort by ${s.name}${_sort == s ? (_asc ? ' ↑' : ' ↓') : ''}')),
          ],
        ),
        SizedBox(
          width: 180,
          child: TextField(
            controller: _filter,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.filter_list, size: 18), hintText: 'Filter'),
          ),
        ),
      ],
    );
    final breadcrumbs = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final c in RemotePath.crumbs(_path!)) ...[
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _open(c),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(c == '/' ? '/' : RemotePath.basename(c), style: monoStyle(context, size: 13)),
              ),
            ),
            if (c != _path) Icon(Icons.chevron_right, size: 16, color: theme.colorScheme.onSurfaceVariant),
          ],
          IconButton(
            tooltip: 'Go to path',
            iconSize: 16,
            icon: const Icon(Icons.edit_location_alt_outlined),
            onPressed: () async {
              final target = await promptText(context, title: 'Go to path', label: 'Absolute path', initial: _path!);
              if (target != null && target.trim().isNotEmpty) await _open(RemotePath.normalize(target.trim()));
            },
          ),
          IconButton(
            tooltip: 'Copy path',
            iconSize: 16,
            icon: const Icon(Icons.copy),
            onPressed: () => copyToClipboard(context, _path!, what: 'Path copied'),
          ),
        ],
      ),
    );
    final warning = PathSafety.warningFor(_path!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: pagePadding(context).copyWith(bottom: 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              toolbar,
              const SizedBox(height: 6),
              breadcrumbs,
              if (warning != null) Padding(padding: const EdgeInsets.only(top: 6), child: StaleBanner(message: warning, icon: Icons.shield_outlined, color: AppColors.warning)),
              _StreamingBanner(media: ref.read(servicesProvider).media),
              if (_searchResults != null)
                StaleBanner(
                  icon: Icons.manage_search,
                  color: AppColors.info,
                  message: '${_searchResults!.length} result(s) for "$_searchQuery" below $_path',
                  action: TextButton(onPressed: () => setState(() => _searchResults = null), child: const Text('Back to folder')),
                ),
              if (selection.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(color: theme.colorScheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                  child: Row(
                    children: [
                      Text('${selection.length} selected', style: theme.textTheme.labelLarge),
                      const Spacer(),
                      IconButton(tooltip: 'Download', icon: const Icon(Icons.download), onPressed: () => _download(selection)),
                      IconButton(tooltip: 'Copy', icon: const Icon(Icons.copy), onPressed: () => _copyToClipboard(selection, cut: false)),
                      IconButton(tooltip: 'Cut', icon: const Icon(Icons.content_cut), onPressed: () => _copyToClipboard(selection, cut: true)),
                      IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline, color: AppColors.danger), onPressed: () => _delete(selection)),
                      IconButton(tooltip: 'Clear selection', icon: const Icon(Icons.close), onPressed: () => setState(_selected.clear)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (wide && visible.isNotEmpty)
          Padding(
            padding: pagePadding(context).copyWith(top: 4, bottom: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  child: Checkbox(
                    tristate: true,
                    value: _selected.isEmpty ? false : (_selected.length == visible.length ? true : null),
                    onChanged: (_) => setState(() {
                      if (_selected.length == visible.length) {
                        _selected.clear();
                      } else {
                        _selected
                          ..clear()
                          ..addAll(visible.map((e) => e.path));
                      }
                    }),
                  ),
                ),
                const SizedBox(width: 34),
                Expanded(child: Text('Name', style: theme.textTheme.labelMedium)),
                SizedBox(width: 100, child: Text('Size', style: theme.textTheme.labelMedium, textAlign: TextAlign.right)),
                SizedBox(width: 160, child: Text('Modified', style: theme.textTheme.labelMedium, textAlign: TextAlign.right)),
                SizedBox(width: 110, child: Text('Permissions', style: theme.textTheme.labelMedium, textAlign: TextAlign.right)),
                SizedBox(width: 120, child: Text('Owner', style: theme.textTheme.labelMedium, textAlign: TextAlign.right)),
                const SizedBox(width: 40),
              ],
            ),
          ),
        Expanded(
          child: _error != null && _entries.isEmpty
              ? ErrorState(message: _error!, onRetry: _refresh)
              : visible.isEmpty
                  ? EmptyState(
                      icon: Icons.folder_open,
                      title: _searchResults != null ? 'No matches' : 'Empty folder',
                      message: !_showHidden && (_searchResults ?? _entries).any((e) => e.isHidden) ? 'Hidden files are not shown.' : null,
                    )
                  : RefreshIndicator(
                      onRefresh: _refresh,
                      child: ListView.builder(
                        padding: pagePadding(context).copyWith(top: 0),
                        itemCount: visible.length,
                        itemExtent: wide ? 44 : 60,
                        itemBuilder: (context, i) => _EntryRow(
                          entry: visible[i],
                          wide: wide,
                          selected: _selected.contains(visible[i].path),
                          showParent: _searchResults != null,
                          onTap: () {
                            if (_selected.isNotEmpty) {
                              setState(() => _selected.contains(visible[i].path) ? _selected.remove(visible[i].path) : _selected.add(visible[i].path));
                            } else {
                              _openEntry(visible[i]);
                            }
                          },
                          onSelect: (v) => setState(() => v ? _selected.add(visible[i].path) : _selected.remove(visible[i].path)),
                          onMenu: (pos) => _contextMenu(visible[i], pos),
                        ),
                      ),
                    ),
        ),
      ],
    );
  }
}

IconData fileIcon(RemoteEntry e) {
  if (e.isDirectory) return Icons.folder;
  if (e.isSymlink) return e.linkTargetIsDirectory ? Icons.folder_special : Icons.link;
  return switch (e.extension) {
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' || 'heic' || 'svg' => Icons.image_outlined,
    'mp4' || 'mkv' || 'avi' || 'mov' || 'webm' || 'm4v' => Icons.movie_outlined,
    'mp3' || 'flac' || 'wav' || 'ogg' || 'm4a' => Icons.audio_file_outlined,
    'zip' || 'gz' || 'tgz' || 'xz' || 'bz2' || 'zst' || '7z' || 'rar' || 'tar' => Icons.archive_outlined,
    'pdf' => Icons.picture_as_pdf_outlined,
    'sh' || 'py' || 'js' || 'ts' || 'go' || 'rs' || 'c' || 'cpp' || 'java' || 'dart' => Icons.code,
    'yml' || 'yaml' || 'json' || 'toml' || 'ini' || 'conf' || 'cfg' || 'env' => Icons.settings_applications_outlined,
    'log' || 'txt' || 'md' => Icons.description_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.wide,
    required this.selected,
    required this.onTap,
    required this.onSelect,
    required this.onMenu,
    this.showParent = false,
  });

  final RemoteEntry entry;
  final bool wide;
  final bool selected;
  final bool showParent;
  final VoidCallback onTap;
  final ValueChanged<bool> onSelect;
  final ValueChanged<Offset> onMenu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final e = entry;
    final color = e.isBrowsable ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant;
    final name = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(e.name, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(color: e.isHidden ? theme.colorScheme.onSurfaceVariant : null)),
        if (showParent)
          Text(RemotePath.parent(e.path), overflow: TextOverflow.ellipsis, style: monoStyle(context, size: 11, color: theme.colorScheme.onSurfaceVariant))
        else if (e.isSymlink && e.linkTarget != null)
          Text('→ ${e.linkTarget}', overflow: TextOverflow.ellipsis, style: monoStyle(context, size: 11, color: theme.colorScheme.onSurfaceVariant))
        else if (!wide)
          Text(
            [if (!e.isDirectory) Fmt.bytes(e.size), Fmt.dateTimeShort(e.modified), Fmt.permissions(e.mode)].join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontFeatures: tabularFigures),
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
    final small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontFeatures: tabularFigures);
    return Material(
      color: selected ? theme.colorScheme.primary.withValues(alpha: 0.12) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        onLongPress: () => onSelect(!selected),
        onSecondaryTapDown: (d) => onMenu(d.globalPosition),
        child: Row(
          children: [
            SizedBox(width: 40, child: Checkbox(value: selected, onChanged: (v) => onSelect(v ?? false))),
            Padding(padding: const EdgeInsets.only(right: 10), child: Icon(fileIcon(e), size: 22, color: color)),
            Expanded(child: name),
            if (wide) ...[
              SizedBox(width: 100, child: Text(e.isDirectory ? '' : Fmt.bytes(e.size), style: small, textAlign: TextAlign.right)),
              SizedBox(width: 160, child: Text(Fmt.dateTimeShort(e.modified), style: small, textAlign: TextAlign.right)),
              SizedBox(width: 110, child: Text(Fmt.permissions(e.mode), style: monoStyle(context, size: 12, color: theme.colorScheme.onSurfaceVariant), textAlign: TextAlign.right)),
              SizedBox(width: 120, child: Text(e.owner == null ? '${e.uid ?? ''}' : '${e.owner}:${e.group}', style: small, textAlign: TextAlign.right, overflow: TextOverflow.ellipsis)),
            ],
            Builder(
              builder: (ctx) => IconButton(
                tooltip: 'Actions',
                icon: const Icon(Icons.more_vert, size: 18),
                onPressed: () {
                  final box = ctx.findRenderObject() as RenderBox?;
                  final pos = box == null ? Offset.zero : box.localToGlobal(box.size.center(Offset.zero));
                  onMenu(pos);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PropertiesDialog extends ConsumerStatefulWidget {
  const _PropertiesDialog({required this.server, required this.entry, required this.onDownload, required this.onChanged});
  final ServerConfig server;
  final RemoteEntry entry;
  final VoidCallback onDownload;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<_PropertiesDialog> createState() => _PropertiesDialogState();
}

class _PropertiesDialogState extends ConsumerState<_PropertiesDialog> {
  late int _mode = widget.entry.mode ?? 0;
  bool _saving = false;
  String? _sha;
  bool _hashing = false;

  static const _labels = ['Owner', 'Group', 'Others'];
  static const _perms = ['Read', 'Write', 'Execute'];

  Future<void> _applyMode() async {
    final warning = PathSafety.warningFor(widget.entry.path);
    if (warning != null) {
      final ok = await confirmAction(context, title: 'Change permissions?', message: widget.entry.path, warning: warning, destructive: true, confirmLabel: 'Apply');
      if (!ok) return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(servicesProvider).files.chmod(widget.server, widget.entry.path, (widget.entry.mode ?? 0) & 0xE00 | (_mode & 0x1FF));
      await widget.onChanged();
      if (mounted) {
        showSnack(context, 'Permissions set to ${Fmt.octal(_mode)}');
        Navigator.of(context).pop();
      }
    } on RemoteFileException catch (e) {
      if (mounted) showSnack(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Row(children: [Icon(fileIcon(e)), const SizedBox(width: 10), Expanded(child: Text(e.name, overflow: TextOverflow.ellipsis))]),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InfoTable(labelWidth: 110, rows: [
                ('Path', e.path),
                ('Type', switch (e.type) {
                  RemoteEntryType.directory => 'Folder',
                  RemoteEntryType.file => 'File',
                  RemoteEntryType.symlink => 'Symbolic link${e.linkTarget != null ? ' → ${e.linkTarget}' : ''}',
                  RemoteEntryType.other => 'Special file',
                }),
                if (!e.isDirectory) ('Size', e.size == null ? null : '${Fmt.bytes(e.size)} (${e.size} bytes)'),
                ('Owner', e.owner == null ? 'uid ${e.uid ?? '?'} / gid ${e.gid ?? '?'}' : '${e.owner} (${e.uid}) : ${e.group} (${e.gid})'),
                ('Modified', Fmt.dateTime(e.modified)),
                ('Accessed', Fmt.dateTime(e.accessed)),
                ('Permissions', '${Fmt.permissions(e.mode)} (${Fmt.octal(e.mode)})'),
                if (_sha != null) ('SHA-256', _sha),
              ]),
              const SizedBox(height: 12),
              Text('Change permissions', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              Table(
                defaultColumnWidth: const IntrinsicColumnWidth(),
                children: [
                  TableRow(children: [const SizedBox(), for (final p in _perms) Padding(padding: const EdgeInsets.all(4), child: Text(p, style: theme.textTheme.labelSmall))]),
                  for (var who = 0; who < 3; who++)
                    TableRow(children: [
                      Padding(padding: const EdgeInsets.only(right: 12, top: 12), child: Text(_labels[who], style: theme.textTheme.bodySmall)),
                      for (var bit = 0; bit < 3; bit++)
                        Checkbox(
                          value: (_mode & (1 << (8 - who * 3 - bit))) != 0,
                          onChanged: (v) => setState(() {
                            final mask = 1 << (8 - who * 3 - bit);
                            _mode = v == true ? (_mode | mask) : (_mode & ~mask);
                          }),
                        ),
                    ]),
                ],
              ),
              Text('New mode: ${Fmt.permissions(_mode)} (${Fmt.octal(_mode)})', style: monoStyle(context, size: 12)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton.icon(onPressed: () => copyToClipboard(context, e.path, what: 'Path copied'), icon: const Icon(Icons.copy, size: 16), label: const Text('Copy path')),
        if (e.isFile)
          TextButton(
            onPressed: _hashing
                ? null
                : () async {
                    setState(() => _hashing = true);
                    final h = await ref.read(servicesProvider).files.remoteSha256(widget.server, e.path);
                    if (!mounted) return;
                    setState(() {
                      _sha = h ?? 'unavailable';
                      _hashing = false;
                    });
                  },
            child: Text(_hashing ? 'Hashing…' : 'SHA-256'),
          ),
        TextButton(onPressed: () {
          Navigator.of(context).pop();
          widget.onDownload();
        }, child: const Text('Download')),
        FilledButton(
          onPressed: _saving || _mode == (e.mode ?? 0) ? null : _applyMode,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

/// Shows active transfers with progress and cancellation.
class TransfersButton extends ConsumerWidget {
  const TransfersButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transfers = ref.watch(servicesProvider).transfers;
    return ValueListenableBuilder<List<TransferTask>>(
      valueListenable: transfers.tasks,
      builder: (context, tasks, _) {
        final active = tasks.where((t) => t.isActive).length;
        return IconButton(
          tooltip: 'Transfers',
          icon: Badge(isLabelVisible: active > 0, label: Text('$active'), child: const Icon(Icons.swap_vert_circle_outlined)),
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: (_) => const TransfersSheet(),
          ),
        );
      },
    );
  }
}

class TransfersSheet extends ConsumerWidget {
  const TransfersSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final transfers = ref.watch(servicesProvider).transfers;
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ValueListenableBuilder<List<TransferTask>>(
          valueListenable: transfers.tasks,
          builder: (context, tasks, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                child: Row(
                  children: [
                    Expanded(child: Text('Transfers', style: theme.textTheme.titleMedium)),
                    TextButton(onPressed: transfers.clearFinished, child: const Text('Clear finished')),
                  ],
                ),
              ),
              if (tasks.isEmpty)
                const Padding(padding: EdgeInsets.all(24), child: Text('No transfers yet.'))
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [for (final t in tasks.reversed) _TransferTile(task: t)],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TransferTile extends StatelessWidget {
  const _TransferTile({required this.task});
  final TransferTask task;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: task,
      builder: (context, _) {
        final t = task;
        final (color, label) = switch (t.state) {
          TransferState.queued => (AppColors.neutral, 'Queued'),
          TransferState.running => (AppColors.info, '${Fmt.rate(t.speed)}${t.eta != null ? ' · ${Fmt.duration(t.eta)} left' : ''}'),
          TransferState.completed => (AppColors.success, 'Completed'),
          TransferState.failed => (AppColors.danger, t.error ?? 'Failed'),
          TransferState.cancelled => (AppColors.neutral, 'Cancelled'),
        };
        return ListTile(
          leading: Icon(t.direction == TransferDirection.upload ? Icons.upload : Icons.download, color: color),
          title: Text(t.name, overflow: TextOverflow.ellipsis),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${t.server.name}:${t.remotePath}', style: monoStyle(context, size: 11, color: theme.colorScheme.onSurfaceVariant), overflow: TextOverflow.ellipsis),
              if (t.state == TransferState.running) ...[
                const SizedBox(height: 4),
                LinearProgressIndicator(value: t.progress),
              ],
              const SizedBox(height: 2),
              Text('${Fmt.bytes(t.transferred)}${t.totalBytes != null ? ' of ${Fmt.bytes(t.totalBytes)}' : ''} · $label',
                  style: theme.textTheme.bodySmall?.copyWith(color: color), maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ),
          trailing: t.isActive
              ? IconButton(tooltip: 'Cancel', icon: const Icon(Icons.cancel_outlined), onPressed: t.cancel)
              : (t.state == TransferState.completed && t.direction == TransferDirection.download)
                  ? IconButton(
                      tooltip: _desktop ? 'Show in folder' : 'Share / Save',
                      icon: Icon(_desktop ? Icons.folder_open : Icons.ios_share),
                      onPressed: () {
                        if (!kIsWeb && Platform.isWindows) {
                          Process.run('explorer.exe', ['/select,', t.localPath]);
                        } else if (_desktop) {
                          Clipboard.setData(ClipboardData(text: t.localPath));
                        } else {
                          SharePlus.instance.share(ShareParams(files: [XFile(t.localPath)]));
                        }
                      },
                    )
                  : null,
        );
      },
    );
  }
}

/// "Streaming `file` to a player · Stop" while a stream link is open.
class _StreamingBanner extends StatelessWidget {
  const _StreamingBanner({required this.media});
  final MediaService media;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<StreamSession>>(
      valueListenable: media.server.sessions,
      builder: (context, list, _) {
        if (list.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: StaleBanner(
            icon: Icons.play_circle_outline,
            color: Neon.cyan,
            message: 'Streaming ${list.map((s) => s.label).join(', ')} to a player. '
                'Keep HomeOps open in the background while you watch.',
            action: TextButton(onPressed: media.stopAll, child: const Text('Stop')),
          ),
        );
      },
    );
  }
}
