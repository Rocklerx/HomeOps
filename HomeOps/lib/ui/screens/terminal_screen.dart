import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton, kTouchSlop, kLongPressTimeout;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

import '../../models/server.dart';
import '../../services/terminal/terminal_manager.dart';
import '../../state/providers.dart';
import '../shell/app_shell.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';
import '../widgets/terminal_text_input.dart';

const _homeOpsTerminalTheme = TerminalTheme(
  cursor: Color(0xFFE6EAF2),
  selection: Color(0x664C8DFF),
  foreground: Color(0xFFE6EAF2),
  background: Color(0xFF0B0F16),
  black: Color(0xFF1B2230),
  red: Color(0xFFEF5B5B),
  green: Color(0xFF3FD07F),
  yellow: Color(0xFFF2C14E),
  blue: Color(0xFF5C9DFF),
  magenta: Color(0xFFC08BFA),
  cyan: Color(0xFF3CCFCF),
  white: Color(0xFFD0D6E0),
  brightBlack: Color(0xFF5B6476),
  brightRed: Color(0xFFFF7B7B),
  brightGreen: Color(0xFF6BE69C),
  brightYellow: Color(0xFFFFD866),
  brightBlue: Color(0xFF82B5FF),
  brightMagenta: Color(0xFFD8B0FF),
  brightCyan: Color(0xFF70E4E4),
  brightWhite: Color(0xFFFFFFFF),
  searchHitBackground: Color(0xFFF2C14E),
  searchHitBackgroundCurrent: Color(0xFF3FD07F),
  searchHitForeground: Color(0xFF0B0F16),
);

bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

/// 1.8.0: HomeOps' own copy, paste and select all (xterm's would copy
/// without a word, paste many lines without asking, and select only the
/// visible screen).
class TerminalCopyIntent extends Intent {
  const TerminalCopyIntent();
}

class TerminalPasteIntent extends Intent {
  const TerminalPasteIntent();
}

class TerminalSelectAllIntent extends Intent {
  const TerminalSelectAllIntent();
}

/// Terminal shortcuts: Ctrl+Shift+C/V copy/paste, Ctrl+V and Shift+Insert
/// paste, Ctrl+Insert copy, Ctrl+Shift+A select all (Cmd on a Mac or iPad
/// keyboard). Ctrl+C copies when text is selected and is the shell's
/// interrupt otherwise (as in Windows Terminal; see the key handler). Ctrl+A
/// is passed to the shell (readline / tmux / screen).
final Map<ShortcutActivator, Intent> _terminalShortcuts = {
  const SingleActivator(LogicalKeyboardKey.keyC, control: true, shift: true): const TerminalCopyIntent(),
  const SingleActivator(LogicalKeyboardKey.insert, control: true): const TerminalCopyIntent(),
  const SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true): const TerminalPasteIntent(),
  const SingleActivator(LogicalKeyboardKey.keyV, control: true): const TerminalPasteIntent(),
  const SingleActivator(LogicalKeyboardKey.insert, shift: true): const TerminalPasteIntent(),
  const SingleActivator(LogicalKeyboardKey.keyA, control: true, shift: true): const TerminalSelectAllIntent(),
  const SingleActivator(LogicalKeyboardKey.keyC, meta: true): const TerminalCopyIntent(),
  const SingleActivator(LogicalKeyboardKey.keyV, meta: true): const TerminalPasteIntent(),
  const SingleActivator(LogicalKeyboardKey.keyA, meta: true): const TerminalSelectAllIntent(),
};

class TerminalScreen extends ConsumerStatefulWidget {
  const TerminalScreen({super.key});

  @override
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends ConsumerState<TerminalScreen> {
  Future<void> _newSession() async {
    final services = ref.read(servicesProvider);
    final servers = services.servers.all();
    if (servers.isEmpty) {
      showSnack(context, 'Add a server first.', error: true);
      return;
    }
    final server = servers.length == 1
        ? servers.first
        : await showDialog<ServerConfig>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: const Text('Open terminal on'),
              children: [
                for (final s in servers)
                  SimpleDialogOption(
                    onPressed: () => Navigator.of(ctx).pop(s),
                    child: Row(
                      children: [
                        Icon(StatusStyle.connection(services.connections.info(s.id).status).icon,
                            size: 16, color: StatusStyle.connection(services.connections.info(s.id).status).color),
                        const SizedBox(width: 10),
                        Text(s.name),
                        const SizedBox(width: 8),
                        Text(s.displayAddress, style: Theme.of(ctx).textTheme.bodySmall),
                      ],
                    ),
                  ),
              ],
            ),
          );
    if (server != null) services.terminals.open(server);
  }

  @override
  Widget build(BuildContext context) {
    final services = ref.watch(servicesProvider);
    final manager = services.terminals;
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        final sessions = manager.sessions;
        final active = manager.active;
        final shell = ShellController.maybeOf(context);
        return ValueListenableBuilder<bool>(
          valueListenable: shell?.fullscreen ?? ValueNotifier(false),
          builder: (context, full, _) {
            final tabs = _TabStrip(
              sessions: sessions,
              activeId: active?.id,
              onSelect: manager.activate,
              onClose: (id) async {
                final s = sessions.firstWhere((e) => e.id == id);
                if (s.isOpen) {
                  final ok = await confirmAction(
                    context,
                    title: 'Close terminal?',
                    message: 'The shell session on ${s.server.name} will be terminated.',
                    confirmLabel: 'Close',
                    destructive: true,
                  );
                  if (!ok) return;
                }
                manager.closeSession(id);
              },
              onAdd: _newSession,
              trailing: [
                if (active != null)
                  IconButton(
                    tooltip: full ? 'Exit full screen' : 'Full screen',
                    icon: Icon(full ? Icons.fullscreen_exit : Icons.fullscreen),
                    onPressed: () {
                      shell?.fullscreen.value = !full;
                      if (_isMobile) {
                        SystemChrome.setEnabledSystemUIMode(full ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky);
                      }
                    },
                  ),
              ],
            );
            final body = sessions.isEmpty
                ? EmptyState(
                    icon: Icons.terminal,
                    title: 'No terminal sessions',
                    message: 'Open an interactive SSH shell with full PTY support on one of your servers.',
                    action: FilledButton.icon(onPressed: _newSession, icon: const Icon(Icons.add), label: const Text('New terminal')),
                  )
                : IndexedStack(
                    index: sessions.indexWhere((s) => s.id == active?.id).clamp(0, sessions.length - 1),
                    children: [
                      for (final s in sessions)
                        TerminalSessionView(key: ValueKey(s.id), session: s, active: s.id == (active?.id ?? sessions.last.id)),
                    ],
                  );
            if (full) return Column(children: [tabs, Expanded(child: body)]);
            return PageScaffold(
              title: 'Terminal',
              subtitle: active == null ? 'Interactive SSH shells' : '${active.server.username}@${active.server.displayAddress}',
              actions: [
                IconButton(tooltip: 'New terminal (Ctrl+Shift+T)', icon: const Icon(Icons.add), onPressed: _newSession),
              ],
              body: CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.keyT, control: true, shift: true): _newSession,
                  const SingleActivator(LogicalKeyboardKey.keyW, control: true, shift: true): () {
                    if (active != null) manager.closeSession(active.id);
                  },
                  const SingleActivator(LogicalKeyboardKey.tab, control: true): () {
                    if (sessions.length < 2 || active == null) return;
                    final i = sessions.indexWhere((s) => s.id == active.id);
                    manager.activate(sessions[(i + 1) % sessions.length].id);
                  },
                  const SingleActivator(LogicalKeyboardKey.f11): () => shell?.fullscreen.value = !full,
                },
                child: Column(children: [if (sessions.isNotEmpty) tabs, Expanded(child: body)]),
              ),
            );
          },
        );
      },
    );
  }
}

class _TabStrip extends StatelessWidget {
  const _TabStrip({
    required this.sessions,
    required this.activeId,
    required this.onSelect,
    required this.onClose,
    required this.onAdd,
    this.trailing = const [],
  });

  final List<TerminalSession> sessions;
  final String? activeId;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;
  final VoidCallback onAdd;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 42,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              children: [
                for (final s in sessions)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
                    child: Material(
                      color: s.id == activeId ? theme.colorScheme.surfaceContainerHighest : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => onSelect(s.id),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 10, right: 2),
                          child: Row(
                            children: [
                              Icon(
                                switch (s.state) {
                                  TerminalSessionState.connected => Icons.circle,
                                  TerminalSessionState.connecting => Icons.sync,
                                  _ => Icons.circle_outlined,
                                },
                                size: 10,
                                color: switch (s.state) {
                                  TerminalSessionState.connected => AppColors.success,
                                  TerminalSessionState.connecting => AppColors.info,
                                  TerminalSessionState.failed => AppColors.danger,
                                  TerminalSessionState.closed => AppColors.neutral,
                                },
                              ),
                              const SizedBox(width: 8),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 180),
                                child: Text(s.title, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                              ),
                              IconButton(
                                tooltip: 'Close',
                                visualDensity: VisualDensity.compact,
                                iconSize: 15,
                                icon: const Icon(Icons.close),
                                onPressed: () => onClose(s.id),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                IconButton(tooltip: 'New terminal', icon: const Icon(Icons.add, size: 18), onPressed: onAdd),
              ],
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

/// Renders one session with toolbar and (on mobile) an extra-keys bar.
class TerminalSessionView extends ConsumerStatefulWidget {
  const TerminalSessionView({super.key, required this.session, this.active = true});
  final TerminalSession session;

  /// Only the visible session takes keyboard focus.
  final bool active;

  @override
  ConsumerState<TerminalSessionView> createState() => _TerminalSessionViewState();
}

class _TerminalSessionViewState extends ConsumerState<TerminalSessionView> {
  final _focus = FocusNode();
  final _input = GlobalKey<TerminalTextInputState>();
  final _view = GlobalKey<TerminalViewState>();
  final _scroll = ScrollController();
  late double _fontSize = ref.read(settingsProvider).terminalFontSize;
  bool _ctrl = false;
  bool _alt = false;

  /// Text the soft keyboard is still composing (CJK and similar input).
  String? _composing;

  /// A finger is on the terminal, and whether it changed the selection (a
  /// touch and hold selects a word, sliding selects more): when it lifts,
  /// the Copy / Select all / Paste menu opens.
  bool _fingerDown = false;
  bool _fingerSelected = false;

  @override
  void initState() {
    super.initState();
    widget.session.viewController.addListener(_selectionChanged);
  }

  @override
  void didUpdateWidget(covariant TerminalSessionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.viewController.removeListener(_selectionChanged);
      widget.session.viewController.addListener(_selectionChanged);
    }
    if (widget.active && !oldWidget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    widget.session.viewController.removeListener(_selectionChanged);
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  TerminalSession get s => widget.session;

  void _selectionChanged() {
    if (_fingerDown && s.viewController.selection != null) _fingerSelected = true;
  }

  Future<void> _copy() async {
    final text = s.selectedText();
    if (text == null) {
      showSnack(context, 'Select text in the terminal first: touch and hold, or drag with the mouse. Select all takes everything.');
      return;
    }
    await copyToClipboard(context, text);
    s.viewController.clearSelection();
    _focus.requestFocus();
  }

  void _selectAll() {
    s.selectAll();
    _focus.requestFocus();
  }

  /// Moves the shell's cursor [n] characters (negative: to the left) with
  /// arrow keys, the way a person would.
  void _moveCursor(int n) {
    final key = n < 0 ? TerminalKey.arrowLeft : TerminalKey.arrowRight;
    for (var i = 0; i < n.abs(); i++) {
      s.terminal.keyInput(key);
    }
  }

  /// The Copy / Select all / Paste menu after a selection with a finger.
  Future<void> _selectionMenu(Offset at) async {
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy - 56, at.dx, at.dy),
      items: const [
        PopupMenuItem(value: 'copy', child: Text('Copy')),
        PopupMenuItem(value: 'all', child: Text('Select all')),
        PopupMenuItem(value: 'paste', child: Text('Paste')),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'copy':
        await _copy();
      case 'all':
        _selectAll();
        // Everything is selected now: offer the copy at once.
        if (mounted) await _selectionMenuAfterAll(at);
      case 'paste':
        await _paste();
    }
  }

  Future<void> _selectionMenuAfterAll(Offset at) async {
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy - 56, at.dx, at.dy),
      items: const [
        PopupMenuItem(value: 'copy', child: Text('Copy all')),
        PopupMenuItem(value: 'clear', child: Text('Clear selection')),
      ],
    );
    if (!mounted) return;
    if (choice == 'copy') await _copy();
    if (choice == 'clear') s.viewController.clearSelection();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text;
    if (raw == null || raw.isEmpty) return;
    // Line breaks the way the Enter key sends them, as other terminals do
    // (text copied on Windows has \r\n, which a shell took as two Enters).
    final text = raw.replaceAll('\r\n', '\r').replaceAll('\n', '\r');
    final lines = text.trim().split('\r').length;
    if (lines > 1 && mounted) {
      final ok = await confirmAction(
        context,
        title: 'Paste multiple lines?',
        message: 'The clipboard contains $lines lines. Each line may be executed by the shell.',
        confirmLabel: 'Paste',
      );
      if (!ok) return;
    }
    s.terminal.paste(text);
    _focus.requestFocus();
  }

  // ---- taps (xterm 4.0.0 never calls TerminalView.onTapUp, so taps are
  // found here from the pointer events) ----

  Offset? _downAt;
  DateTime? _downTime;
  int _downButtons = 0;

  /// The cell under [global], or null before the terminal is laid out.
  CellOffset? _cellAt(Offset global) {
    try {
      final r = _view.currentState?.renderTerminal;
      if (r == null) return null;
      return r.getCellOffset(r.globalToLocal(global));
    } catch (_) {
      return null;
    }
  }

  void _pointerDown(PointerDownEvent e) {
    _downAt = e.position;
    _downTime = DateTime.now();
    _downButtons = e.buttons;
    if (e.kind == PointerDeviceKind.touch) {
      _fingerDown = true;
      _fingerSelected = false;
    }
  }

  void _pointerUp(PointerUpEvent e) {
    final at = _downAt;
    final t0 = _downTime;
    final byFinger = e.kind == PointerDeviceKind.touch;
    final tap = at != null &&
        t0 != null &&
        _downButtons == kPrimaryButton &&
        (e.position - at).distance < kTouchSlop &&
        DateTime.now().difference(t0) < kLongPressTimeout;
    _downAt = null;
    _downTime = null;
    // Decided once this event has also reached the terminal's own gestures,
    // which come after this listener: xterm selects the word of a quick
    // double tap (a second tap shorter than its 100 ms press timeout) only
    // when the finger lifts. Until then the finger still counts as down, so
    // that selection opens the menu too (found on the emulator, 1.8.0).
    scheduleMicrotask(() {
      final selected = _fingerSelected && s.viewController.selection != null;
      _fingerDown = false;
      _fingerSelected = false;
      if (!mounted) return;
      if (selected) {
        // Touch and hold (or a double tap) selected text.
        unawaited(_selectionMenu(e.position));
        return;
      }
      if (!tap) return;
      // A finger on the command line puts the shell's cursor there.
      if (byFinger) {
        final cell = _cellAt(e.position);
        if (cell != null) {
          final n = cursorMoveForTap(s.terminal, cell);
          if (n != 0) _moveCursor(n);
        }
      }
      // The soft keyboard again (also after it was closed with Back).
      _input.currentState?.requestKeyboard();
    });
  }

  void _setFont(double v) {
    setState(() => _fontSize = v.clamp(8, 32));
    final settings = ref.read(settingsProvider);
    ref.read(settingsProvider.notifier).save(settings.copyWith(terminalFontSize: _fontSize));
  }

  void _key(TerminalKey key) {
    s.terminal.keyInput(key, ctrl: _ctrl, alt: _alt);
    setState(() {
      _ctrl = false;
      _alt = false;
    });
    _focus.requestFocus();
  }

  void _char(String ch) {
    s.terminal.textInput(applyTerminalModifiers(ch, ctrl: _ctrl, alt: _alt));
    setState(() {
      _ctrl = false;
      _alt = false;
    });
    _focus.requestFocus();
  }

  /// Text from the soft keyboard. A Ctrl or Alt latched on the extra-keys
  /// bar applies to its first character. A typed newline is sent as CR, the
  /// same as the Enter key.
  void _imeText(String text) {
    var out = text.replaceAll('\n', '\r');
    if (_ctrl || _alt) {
      out = applyTerminalModifiers(out, ctrl: _ctrl, alt: _alt);
      setState(() {
        _ctrl = false;
        _alt = false;
      });
    }
    s.terminal.textInput(out);
    _scrollToBottom();
  }

  void _imeBackspace(int count) {
    for (var i = 0; i < count; i++) {
      s.terminal.keyInput(TerminalKey.backspace);
    }
    _scrollToBottom();
  }

  void _imeAction(TextInputAction action) {
    if (action == TextInputAction.newline || action == TextInputAction.done) {
      s.terminal.keyInput(TerminalKey.enter);
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  Rect? _caretRect() {
    try {
      return _view.currentState?.globalCursorRect;
    } catch (_) {
      return null; // not laid out yet
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final toolbar = Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          color: theme.colorScheme.surfaceContainerLow,
          child: Row(
            children: [
              Icon(Icons.dns_outlined, size: 14, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${s.server.name} · ${switch (s.state) {
                    TerminalSessionState.connecting => 'connecting…',
                    TerminalSessionState.connected => 'connected',
                    TerminalSessionState.closed => 'closed',
                    TerminalSessionState.failed => 'failed',
                  }}',
                  style: theme.textTheme.bodySmall,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(tooltip: 'Select all (Ctrl+Shift+A)', iconSize: 18, icon: const Icon(Icons.select_all), onPressed: _selectAll),
              IconButton(tooltip: 'Copy (Ctrl+C with text selected, or Ctrl+Shift+C)', iconSize: 18, icon: const Icon(Icons.copy), onPressed: _copy),
              IconButton(tooltip: 'Paste (Ctrl+V)', iconSize: 18, icon: const Icon(Icons.paste), onPressed: _paste),
              IconButton(tooltip: 'Smaller text', iconSize: 18, icon: const Icon(Icons.text_decrease), onPressed: () => _setFont(_fontSize - 1)),
              IconButton(tooltip: 'Larger text', iconSize: 18, icon: const Icon(Icons.text_increase), onPressed: () => _setFont(_fontSize + 1)),
              if (s.state == TerminalSessionState.connected)
                IconButton(tooltip: 'End session', iconSize: 18, icon: const Icon(Icons.power_settings_new), onPressed: s.close)
              else
                TextButton.icon(
                  onPressed: s.state == TerminalSessionState.connecting ? null : s.reconnect,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Reconnect'),
                ),
            ],
          ),
        );
        // Key events (hardware keyboards, Enter and Backspace from most soft
        // keyboards) go to TerminalView directly (hardwareKeyboardOnly);
        // soft-keyboard text comes through TerminalTextInput, which replaces
        // xterm's own IME handling (that one repeated fast-typed characters).
        final terminalView = TerminalView(
            s.terminal,
            key: _view,
            controller: s.viewController,
            scrollController: _scroll,
            focusNode: _focus,
            autofocus: widget.active,
            theme: _homeOpsTerminalTheme,
            textStyle: TerminalStyle(fontSize: _fontSize, fontFamily: 'JetBrainsMono'),
            padding: const EdgeInsets.all(6),
            shortcuts: _terminalShortcuts,
            hardwareKeyboardOnly: true,
            onKeyEvent: (node, event) {
              if (_input.currentState?.isComposing ?? false) return KeyEventResult.skipRemainingHandlers;
              // Ctrl+C copies when text is selected, else it stays the
              // shell's interrupt (as in Windows Terminal).
              final keys = HardwareKeyboard.instance;
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.keyC &&
                  keys.isControlPressed &&
                  !keys.isShiftPressed &&
                  !keys.isAltPressed &&
                  s.viewController.selection != null) {
                unawaited(_copy());
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            onSecondaryTapDown: (details, offset) async {
              final pos = details.globalPosition;
              final selected = s.viewController.selection != null;
              final choice = await showMenu<String>(
                context: context,
                position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
                items: [
                  PopupMenuItem(value: 'copy', enabled: selected, child: const Text('Copy')),
                  const PopupMenuItem(value: 'paste', child: Text('Paste')),
                  const PopupMenuItem(value: 'all', child: Text('Select all')),
                  if (selected) const PopupMenuItem(value: 'clear', child: Text('Clear selection')),
                ],
              );
              if (choice == 'copy') await _copy();
              if (choice == 'paste') await _paste();
              if (choice == 'all') _selectAll();
              if (choice == 'clear') s.viewController.clearSelection();
            },
        );
        final terminalWithActions = Actions(
          actions: {
            TerminalCopyIntent: CallbackAction<TerminalCopyIntent>(onInvoke: (_) => _copy()),
            TerminalPasteIntent: CallbackAction<TerminalPasteIntent>(onInvoke: (_) => _paste()),
            TerminalSelectAllIntent: CallbackAction<TerminalSelectAllIntent>(onInvoke: (_) {
              _selectAll();
              return null;
            }),
          },
          child: Listener(
            onPointerDown: _pointerDown,
            onPointerUp: _pointerUp,
            onPointerCancel: (_) {
              _downAt = null;
              _fingerDown = false;
              _fingerSelected = false;
            },
            child: terminalView,
          ),
        );
        final view = Container(
          color: _homeOpsTerminalTheme.background,
          child: Stack(
            children: [
              Positioned.fill(
                child: TerminalTextInput(
                  key: _input,
                  focusNode: _focus,
                  deleteDetection: _isMobile,
                  keyboardType: TextInputType.visiblePassword,
                  onText: _imeText,
                  onBackspace: _imeBackspace,
                  onAction: _imeAction,
                  onComposing: (text) => setState(() => _composing = text),
                  caretRect: _caretRect,
                  onCursorMove: _moveCursor,
                  cellWidth: () {
                    try {
                      return _view.currentState?.renderTerminal.cellSize.width ?? 0;
                    } catch (_) {
                      return 0; // not laid out yet
                    }
                  },
                  child: terminalWithActions,
                ),
              ),
              if (_composing != null)
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Text(
                          _composing!,
                          style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: _fontSize, decoration: TextDecoration.underline),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
        return Column(
          children: [
            toolbar,
            Expanded(child: view),
            if (_isMobile) _ExtraKeys(ctrl: _ctrl, alt: _alt, onCtrl: () => setState(() => _ctrl = !_ctrl), onAlt: () => setState(() => _alt = !_alt), onKey: _key, onChar: _char, onPaste: _paste),
          ],
        );
      },
    );
  }
}

class _ExtraKeys extends StatelessWidget {
  const _ExtraKeys({
    required this.ctrl,
    required this.alt,
    required this.onCtrl,
    required this.onAlt,
    required this.onKey,
    required this.onChar,
    required this.onPaste,
  });

  final bool ctrl;
  final bool alt;
  final VoidCallback onCtrl;
  final VoidCallback onAlt;
  final ValueChanged<TerminalKey> onKey;
  final ValueChanged<String> onChar;
  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget key(String label, VoidCallback onTap, {bool active = false, String? semantics}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Semantics(
            button: true,
            label: semantics ?? label,
            child: Material(
              color: active ? theme.colorScheme.primary : theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
              child: InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: onTap,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 42),
                  height: 36,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(label, style: theme.textTheme.labelLarge?.copyWith(color: active ? Colors.white : null)),
                ),
              ),
            ),
          ),
        );
    return SafeArea(
      top: false,
      child: Container(
        color: theme.colorScheme.surfaceContainerLow,
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              key('Esc', () => onKey(TerminalKey.escape), semantics: 'Escape'),
              key('Tab', () => onKey(TerminalKey.tab)),
              key('Ctrl', onCtrl, active: ctrl, semantics: 'Control modifier'),
              key('Alt', onAlt, active: alt, semantics: 'Alt modifier'),
              key('←', () => onKey(TerminalKey.arrowLeft), semantics: 'Left'),
              key('↑', () => onKey(TerminalKey.arrowUp), semantics: 'Up'),
              key('↓', () => onKey(TerminalKey.arrowDown), semantics: 'Down'),
              key('→', () => onKey(TerminalKey.arrowRight), semantics: 'Right'),
              key('Home', () => onKey(TerminalKey.home)),
              key('End', () => onKey(TerminalKey.end)),
              key('PgUp', () => onKey(TerminalKey.pageUp), semantics: 'Page up'),
              key('PgDn', () => onKey(TerminalKey.pageDown), semantics: 'Page down'),
              key('|', () => onChar('|'), semantics: 'Pipe'),
              key('/', () => onChar('/'), semantics: 'Slash'),
              key('-', () => onChar('-'), semantics: 'Dash'),
              key('~', () => onChar('~'), semantics: 'Tilde'),
              key('^C', () => onChar('\x03'), semantics: 'Control C'),
              key('Paste', onPaste),
            ],
          ),
        ),
      ),
    );
  }
}

/// Terminal tab of the server detail page: lists this server's sessions and
/// opens them in the Terminal section (one view per PTY keeps the remote
/// window size consistent).
class TerminalPane extends ConsumerWidget {
  const TerminalPane({super.key, required this.server});
  final ServerConfig server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manager = ref.watch(servicesProvider).terminals;
    final theme = Theme.of(context);
    void open(TerminalSession? s) {
      final session = s ?? manager.open(server);
      manager.activate(session.id);
      ShellController.of(context).select(AppSection.terminal);
    }

    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        final mine = manager.sessions.where((s) => s.server.id == server.id).toList();
        return ListView(
          padding: pagePadding(context),
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionHeader(
                    title: 'Terminal sessions',
                    subtitle: 'Interactive SSH shells with PTY on ${server.name}',
                    icon: Icons.terminal,
                    actions: [
                      FilledButton.icon(onPressed: () => open(null), icon: const Icon(Icons.add, size: 18), label: const Text('New terminal')),
                    ],
                  ),
                  if (mine.isEmpty)
                    Text('No open sessions for this server.', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))
                  else
                    for (final s in mine)
                      ListTile(
                        leading: Icon(Icons.terminal,
                            color: s.state == TerminalSessionState.connected ? AppColors.success : theme.colorScheme.onSurfaceVariant),
                        title: Text(s.title),
                        subtitle: Text(switch (s.state) {
                          TerminalSessionState.connected => 'Connected',
                          TerminalSessionState.connecting => 'Connecting…',
                          TerminalSessionState.closed => 'Closed',
                          TerminalSessionState.failed => s.error ?? 'Failed',
                        }),
                        trailing: TextButton(onPressed: () => open(s), child: const Text('Open')),
                        onTap: () => open(s),
                      ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
