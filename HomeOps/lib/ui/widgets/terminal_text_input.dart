import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Applies modifiers latched on the extra-keys bar to typed text, the way a
/// terminal encodes them. Only the first character is modified: Ctrl turns
/// letters, `@ [ \ ] ^ _`, space and `?` into control codes; Alt puts ESC in
/// front of it.
String applyTerminalModifiers(String text, {bool ctrl = false, bool alt = false}) {
  if (text.isEmpty || (!ctrl && !alt)) return text;
  final c = text.runes.first;
  var first = String.fromCharCode(c);
  final rest = text.substring(first.length);
  if (ctrl) {
    if (c == 0x20 || c == 0x40) {
      first = '\x00';
    } else if (c >= 0x41 && c <= 0x5F) {
      first = String.fromCharCode(c - 0x40); // A-Z [ \ ] ^ _
    } else if (c >= 0x61 && c <= 0x7A) {
      first = String.fromCharCode(c - 0x60); // a-z
    } else if (c == 0x3F) {
      first = '\x7f';
    }
  }
  if (alt) first = '\x1b$first';
  return first + rest;
}

/// Soft-keyboard (IME) input for a terminal, built on Flutter's delta text
/// model.
///
/// Why not xterm's own input widget: xterm 4.0.0 compares every platform
/// update with a fixed base text and then resets the platform text. When a
/// second key reaches the platform before that reset, the next update holds
/// both keys and the first one is sent again (on Android "whoami" arrived as
/// "whhohoami"). Here every change (a delta) carries the text it was made
/// against, so each change is sent exactly once, whenever a reset lands.
///
/// Wrap a `TerminalView(hardwareKeyboardOnly: true)` that uses the same
/// [focusNode]. Key events (hardware keyboards, and keys that soft keyboards
/// send as key events such as Enter) are then handled by the terminal view
/// itself; text that the input method commits arrives through [onText].
class TerminalTextInput extends StatefulWidget {
  const TerminalTextInput({
    super.key,
    required this.focusNode,
    required this.onText,
    required this.onBackspace,
    required this.child,
    this.onAction,
    this.onComposing,
    this.caretRect,
    this.onCursorMove,
    this.cellWidth,
    this.deleteDetection = false,
    this.keyboardType = TextInputType.visiblePassword,
    this.keyboardAppearance = Brightness.dark,
  });

  /// The terminal view's focus node. The input connection is open while it
  /// has focus.
  final FocusNode focusNode;

  /// Text committed by the input method, in order.
  final ValueChanged<String> onText;

  /// The user deleted this many characters.
  final ValueChanged<int> onBackspace;

  /// The keyboard's action key (some keyboards report Enter this way).
  final ValueChanged<TextInputAction>? onAction;

  /// Text the input method is still composing (not sent yet), or null.
  final ValueChanged<String?>? onComposing;

  /// The terminal cursor in global coordinates, used to place IME windows.
  final Rect? Function()? caretRect;

  /// 1.8.0: the keyboard's own cursor control (on the iPhone: touch and
  /// hold the space bar, then slide) moves the shell's cursor by this many
  /// characters (negative: to the left), with arrow keys.
  final ValueChanged<int>? onCursorMove;

  /// The width of one character cell, in logical pixels (for [onCursorMove]).
  final double Function()? cellWidth;

  /// Keeps two spaces before the cursor, so keyboards that report backspace
  /// only as a text deletion (not as a key event) can report it before
  /// anything was typed. Use on mobile.
  final bool deleteDetection;

  final TextInputType keyboardType;
  final Brightness keyboardAppearance;
  final Widget child;

  @override
  State<TerminalTextInput> createState() => TerminalTextInputState();
}

class TerminalTextInputState extends State<TerminalTextInput> with TextInputClient, DeltaTextInputClient {
  /// Typing pause after which the platform text is set back to the base
  /// value. Resetting only in pauses keeps the platform text equal to what
  /// was typed, so word deletion deletes the right number of characters.
  static const resetDelay = Duration(milliseconds: 300);

  TextInputConnection? _connection;
  late TextEditingValue _value = _base;
  String? _composing;
  Timer? _resetTimer;

  TextEditingValue get _base => widget.deleteDetection
      ? const TextEditingValue(text: '  ', selection: TextSelection.collapsed(offset: 2))
      : const TextEditingValue(selection: TextSelection.collapsed(offset: 0));

  bool get hasInputConnection => _connection?.attached ?? false;

  /// True while the input method is composing text (for example CJK input).
  bool get isComposing => _composingText(_value) != null;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocusChange);
  }

  @override
  void didUpdateWidget(TerminalTextInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChange);
      widget.focusNode.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChange);
    _resetTimer?.cancel();
    if (hasInputConnection) _connection!.close();
    _connection = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;

  /// Shows the soft keyboard; call it when the terminal is tapped.
  void requestKeyboard() {
    if (widget.focusNode.hasFocus) {
      _open();
    } else {
      widget.focusNode.requestFocus();
    }
  }

  void _onFocusChange() {
    if (widget.focusNode.hasFocus) {
      if (widget.focusNode.consumeKeyboardToken()) _open();
    } else {
      _close();
    }
  }

  void _open() {
    if (hasInputConnection) {
      _connection!.show();
      return;
    }
    _connection = TextInput.attach(
      this,
      TextInputConfiguration(
        // Name the window, as EditableText does. Windows delivers text that
        // comes without a key press (input methods, emoji picker, touch
        // keyboard) only to a client that names its window; without it that
        // text was dropped (found in the Windows end-to-end test, 1.0.1).
        viewId: View.maybeOf(context)?.viewId,
        inputType: widget.keyboardType,
        inputAction: TextInputAction.newline,
        keyboardAppearance: widget.keyboardAppearance,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        enableDeltaModel: true,
      ),
    );
    _connection!.show();
    _reset();
    _updateGeometry();
  }

  void _close() {
    _resetTimer?.cancel();
    if (hasInputConnection) _connection!.close();
    _connection = null;
    _value = _base;
    _setComposing(null);
  }

  void _reset() {
    _resetTimer?.cancel();
    _value = _base;
    if (hasInputConnection) _connection!.setEditingState(_base);
  }

  static String? _composingText(TextEditingValue v) {
    final c = v.composing;
    if (!c.isValid || c.isCollapsed || c.end > v.text.length) return null;
    return c.textInside(v.text);
  }

  /// The platform text without the part that is still being composed.
  static String _committed(TextEditingValue v) {
    final c = v.composing;
    if (!c.isValid || c.isCollapsed || c.end > v.text.length) return v.text;
    return v.text.replaceRange(c.start, c.end, '');
  }

  /// Sends the change between two platform values to the terminal: one
  /// backspace per removed character, then the added text.
  void _send(TextEditingValue before, TextEditingValue after) {
    final a = _committed(before);
    final b = _committed(after);
    if (a != b) {
      final max = a.length < b.length ? a.length : b.length;
      var p = 0;
      while (p < max && a.codeUnitAt(p) == b.codeUnitAt(p)) {
        p++;
      }
      // Do not split a surrogate pair (emoji and other non-BMP characters).
      if (p > 0 && _isHighSurrogate(a.codeUnitAt(p - 1))) p--;
      final removed = a.substring(p).runes.length;
      final added = b.substring(p);
      if (removed > 0) widget.onBackspace(removed);
      if (added.isNotEmpty) widget.onText(added);
    }
    _setComposing(_composingText(after));
  }

  static bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

  void _setComposing(String? text) {
    if (text == _composing) return;
    _composing = text;
    widget.onComposing?.call(text);
  }

  void _afterChange() {
    _updateGeometry();
    _resetTimer?.cancel();
    if (isComposing || _value == _base) return;
    if (_value.text.length < _base.text.length) {
      _reset(); // backspace used up the spaces: put them back now
    } else {
      _resetTimer = Timer(resetDelay, _reset);
    }
  }

  void _updateGeometry() {
    final caretRect = widget.caretRect;
    if (!hasInputConnection || caretRect == null || !mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    _connection!.setEditableSizeAndTransform(box.size, box.getTransformTo(null));
    final caret = caretRect();
    if (caret == null) return;
    final local = box.globalToLocal(caret.topLeft) & caret.size;
    _connection!.setComposingRect(local);
    _connection!.setCaretRect(local);
  }

  @override
  TextEditingValue? get currentTextEditingValue => _value;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValueWithDeltas(List<TextEditingDelta> textEditingDeltas) {
    for (final delta in textEditingDeltas) {
      // Each delta names the text it was made against. If a reset was still
      // on its way to the platform, that text is not [_value]; nothing was
      // being composed then, because resets only happen outside composing.
      final before = TextEditingValue(
        text: delta.oldText,
        composing: delta.oldText == _value.text ? _value.composing : TextRange.empty,
      );
      final after = delta.apply(before);
      _send(before, after);
      _value = after;
    }
    _afterChange();
  }

  /// Only used where the platform does not support the delta model.
  @override
  void updateEditingValue(TextEditingValue value) {
    _send(_value, value);
    _value = value;
    _afterChange();
  }

  @override
  void performAction(TextInputAction action) => widget.onAction?.call(action);

  @override
  void connectionClosed() {
    _resetTimer?.cancel();
    _connection = null;
    _value = _base;
    _setComposing(null);
  }

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  /// Where the slide on the space bar began, and how many characters the
  /// cursor has been moved since.
  Offset? _floatStart;
  int _floatMoved = 0;

  /// The iPhone keyboard's space-bar trackpad (iOS sends it as a floating
  /// cursor): one arrow key per character width of sliding. Up and down are
  /// left out (in a shell they would page through the history).
  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {
    final move = widget.onCursorMove;
    if (move == null) return;
    switch (point.state) {
      case FloatingCursorDragState.Start:
        _floatStart = point.offset ?? Offset.zero;
        _floatMoved = 0;
      case FloatingCursorDragState.Update:
        final start = _floatStart;
        final w = widget.cellWidth?.call() ?? 0;
        if (start == null || point.offset == null || w <= 0) return;
        final steps = ((point.offset!.dx - start.dx) / w).truncate();
        if (steps != _floatMoved) {
          move(steps - _floatMoved);
          _floatMoved = steps;
        }
      case FloatingCursorDragState.End:
        _floatStart = null;
        _floatMoved = 0;
    }
  }

  @override
  void showAutocorrectionPromptRect(int start, int end) {}
}
