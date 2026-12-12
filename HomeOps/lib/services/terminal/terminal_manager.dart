import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:xterm/xterm.dart';

import '../../core/app_log.dart';
import '../../models/activity.dart';
import '../../models/connection.dart';
import '../../models/server.dart';
import '../../ssh/connection_manager.dart';
import '../activity_log.dart';

enum TerminalSessionState { connecting, connected, closed, failed }

/// One interactive SSH shell with a PTY, rendered by xterm.dart.
///
/// Remote output is decoded as streaming UTF-8 (multi-byte characters split
/// across packets are handled) and fed to the terminal emulator, which
/// interprets escape sequences (colors, cursor movement, alternate screen,
/// bracketed paste, mouse reporting). Keyboard input and resize events are
/// sent back over the same channel.
class TerminalSession extends ChangeNotifier {
  TerminalSession({
    required this.id,
    required this.server,
    required ConnectionManager connections,
    required ActivityLog activity,
    int scrollback = 10000,
  })  : _connections = connections,
        _activity = activity,
        terminal = Terminal(maxLines: scrollback),
        viewController = TerminalController() {
    terminal.onOutput = _sendInput;
    terminal.onResize = (w, h, pw, ph) {
      try {
        _session?.resizeTerminal(w, h, pw, ph);
      } catch (_) {}
    };
    terminal.onTitleChange = (t) {
      _remoteTitle = t;
      notifyListeners();
    };
  }

  final String id;
  final ServerConfig server;
  final ConnectionManager _connections;
  final ActivityLog _activity;
  final Terminal terminal;
  final TerminalController viewController;

  TerminalSessionState _state = TerminalSessionState.connecting;
  String? _error;
  String? _remoteTitle;
  SSHSession? _session;
  StreamSubscription<String>? _stdout;
  StreamSubscription<String>? _stderr;
  DateTime? connectedAt;
  bool _disposed = false;

  TerminalSessionState get state => _state;
  String? get error => _error;
  String get title => (_remoteTitle != null && _remoteTitle!.trim().isNotEmpty) ? _remoteTitle! : server.name;
  bool get isOpen => _state == TerminalSessionState.connected;

  void _sendInput(String data) {
    final s = _session;
    if (s == null || _state != TerminalSessionState.connected) return;
    try {
      s.write(Uint8List.fromList(utf8.encode(data)));
    } catch (e) {
      log.w('terminal', 'write failed', e);
    }
  }

  Future<void> connect() async {
    if (_disposed) return;
    _setState(TerminalSessionState.connecting);
    terminal.write('\x1b[2m[HomeOps] Connecting to ${server.name} (${server.displayAddress})…\x1b[0m\r\n');
    try {
      final handle = await _connections.of(server).ensure(interactive: true);
      final cols = terminal.viewWidth > 0 ? terminal.viewWidth : 80;
      final rows = terminal.viewHeight > 0 ? terminal.viewHeight : 24;
      final session = await handle.shell(columns: cols, rows: rows);
      if (_disposed) {
        session.close();
        return;
      }
      _session = session;
      connectedAt = DateTime.now();
      _stdout = session.stdout
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(terminal.write, onDone: _onRemoteClosed);
      _stderr = session.stderr
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(terminal.write);
      unawaited(session.done.then((_) => _onRemoteClosed(), onError: (Object _) => _onRemoteClosed()));
      _setState(TerminalSessionState.connected);
      _activity.record(
        category: ActivityCategory.terminal,
        action: 'Terminal opened',
        outcome: ActivityOutcome.success,
        server: server,
        target: handle.address,
      );
    } on ConnectionFailure catch (f) {
      _fail(f.message);
    } catch (e) {
      _fail('Could not open a shell: $e');
    }
  }

  void _fail(String message) {
    _error = message;
    terminal.write('\r\n\x1b[31m[HomeOps] $message\x1b[0m\r\n');
    _setState(TerminalSessionState.failed);
  }

  void _onRemoteClosed() {
    if (_state == TerminalSessionState.closed || _disposed) return;
    _cleanup();
    terminal.write('\r\n\x1b[33m[HomeOps] Session closed. Press Reconnect to start a new shell.\x1b[0m\r\n');
    _setState(TerminalSessionState.closed);
  }

  Future<void> reconnect() async {
    _cleanup();
    terminal.write('\r\n');
    await connect();
  }

  /// Terminates the remote shell.
  void close() {
    final s = _session;
    _cleanup();
    s?.close();
    if (_state != TerminalSessionState.closed) {
      _setState(TerminalSessionState.closed);
    }
  }

  void _cleanup() {
    unawaited(_stdout?.cancel());
    unawaited(_stderr?.cancel());
    _stdout = null;
    _stderr = null;
    _session = null;
  }

  void _setState(TerminalSessionState s) {
    _state = s;
    if (!_disposed) notifyListeners();
  }

  /// Text of the current selection, if any: without the spaces a terminal
  /// keeps at the end of its lines and without empty lines at the end
  /// (1.8.0: "Select all" takes the whole history and the empty screen
  /// below the prompt).
  String? selectedText() {
    final sel = viewController.selection;
    if (sel == null) return null;
    final text = tidyTerminalText(terminal.buffer.getText(sel));
    return text.isEmpty ? null : text;
  }

  /// Selects everything: the history and the screen (1.8.0; xterm's own
  /// "select all" takes only the visible screen).
  void selectAll() {
    final b = terminal.buffer;
    viewController.setSelection(b.createAnchor(0, 0), b.createAnchor(terminal.viewWidth, b.height - 1), mode: SelectionMode.line);
  }

  @override
  void dispose() {
    _disposed = true;
    final s = _session;
    _cleanup();
    s?.close();
    viewController.dispose();
    super.dispose();
  }
}

/// Tabs of terminal sessions.
class TerminalManager extends ChangeNotifier {
  TerminalManager({
    required ConnectionManager connections,
    required ActivityLog activity,
    required int Function() scrollback,
  })  : _connections = connections,
        _activity = activity,
        _scrollback = scrollback;

  final ConnectionManager _connections;
  final ActivityLog _activity;
  final int Function() _scrollback;
  static const _uuid = Uuid();

  final List<TerminalSession> _sessions = [];
  String? _activeId;

  List<TerminalSession> get sessions => List.unmodifiable(_sessions);
  TerminalSession? get active => _sessions.where((s) => s.id == _activeId).firstOrNull ?? _sessions.lastOrNull;

  TerminalSession open(ServerConfig server) {
    final s = TerminalSession(
      id: _uuid.v4(),
      server: server,
      connections: _connections,
      activity: _activity,
      scrollback: _scrollback(),
    );
    s.addListener(notifyListeners);
    _sessions.add(s);
    _activeId = s.id;
    notifyListeners();
    unawaited(s.connect());
    return s;
  }

  void activate(String id) {
    if (_sessions.any((s) => s.id == id)) {
      _activeId = id;
      notifyListeners();
    }
  }

  void closeSession(String id) {
    final idx = _sessions.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    final s = _sessions.removeAt(idx);
    s.removeListener(notifyListeners);
    s.close();
    s.dispose();
    if (_activeId == id) {
      _activeId = _sessions.isEmpty ? null : _sessions[(idx - 1).clamp(0, _sessions.length - 1)].id;
    }
    notifyListeners();
  }

  void closeAllFor(String serverId) {
    for (final s in _sessions.where((s) => s.server.id == serverId).toList()) {
      closeSession(s.id);
    }
  }

  @override
  void dispose() {
    for (final s in _sessions) {
      s.removeListener(notifyListeners);
      s.dispose();
    }
    _sessions.clear();
    super.dispose();
  }
}

/// Copied terminal text as people expect it: no spaces at the ends of the
/// lines (a terminal fills its lines to the width) and no empty lines at
/// the end.
String tidyTerminalText(String text) {
  final lines = [for (final l in text.split('\n')) l.trimRight()];
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  return lines.join('\n');
}

/// 1.8.0 (owner: "there is no cursor"): a tap on the command line puts the
/// shell's cursor there, by sending the arrow keys it takes. Only on the
/// line of the cursor, with the shell itself showing (not a full-screen
/// program such as vim or htop, not when the program reads the mouse
/// itself), and no further than the typed text. Returns how many
/// characters to move: negative is to the left, 0 for none.
int cursorMoveForTap(Terminal terminal, CellOffset tap) {
  if (terminal.isUsingAltBuffer || terminal.mouseMode != MouseMode.none) return 0;
  final b = terminal.buffer;
  if (tap.y != b.absoluteCursorY) return 0;
  final line = b.lines[b.absoluteCursorY];
  // The end of what is written on the line (the typed text ends there).
  var end = 0;
  for (var i = 0; i < line.length; i++) {
    if (line.getCodePoint(i) != 0) end = i + 1;
  }
  final from = b.cursorX;
  final to = tap.x.clamp(0, end > from ? end : from);
  if (to == from) return 0;
  // Characters, not cells: a wide character (CJK) takes two cells and one
  // arrow key; its second cell is empty.
  var n = 0;
  final lo = to < from ? to : from;
  final hi = to < from ? from : to;
  for (var i = lo; i < hi; i++) {
    if (line.getCodePoint(i) != 0) n++;
  }
  return to < from ? -n : n;
}
