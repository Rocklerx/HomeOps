import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/terminal/terminal_manager.dart';
import 'package:homeops/state/providers.dart';
import 'package:homeops/ui/screens/terminal_screen.dart';
import 'package:homeops/ui/widgets/terminal_text_input.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

// Soft-keyboard input for the terminal. Background: on Android, text typed
// quickly arrived repeated ("whoami" -> "whhohoami"). See
// lib/ui/widgets/terminal_text_input.dart.

const _empty = TextRange.empty;

TextEditingDeltaInsertion ins(String old, String text, {int? at, TextRange composing = _empty}) {
  final offset = at ?? old.length;
  return TextEditingDeltaInsertion(
    oldText: old,
    textInserted: text,
    insertionOffset: offset,
    selection: TextSelection.collapsed(offset: offset + text.length),
    composing: composing,
  );
}

TextEditingDeltaDeletion del(String old, int start, int end) => TextEditingDeltaDeletion(
      oldText: old,
      deletedRange: TextRange(start: start, end: end),
      selection: TextSelection.collapsed(offset: start),
      composing: _empty,
    );

TextEditingDeltaReplacement rep(String old, int start, int end, String text, {TextRange composing = _empty}) =>
    TextEditingDeltaReplacement(
      oldText: old,
      replacementText: text,
      replacedRange: TextRange(start: start, end: end),
      selection: TextSelection.collapsed(offset: start + text.length),
      composing: composing,
    );

/// What the widget sent: typed text, with one "⌫" per backspace.
class Sent {
  final out = StringBuffer();
  final composing = <String?>[];
  final actions = <TextInputAction>[];
  @override
  String toString() => out.toString();
}

class Harness {
  Harness(this.input, this.sent, this.node);
  final TerminalTextInputState input;
  final Sent sent;
  final FocusNode node;

  void deltas(List<TextEditingDelta> d) => input.updateEditingValueWithDeltas(d);
}

Future<Harness> pumpInput(WidgetTester tester, {bool deleteDetection = true}) async {
  final sent = Sent();
  final node = FocusNode();
  await tester.pumpWidget(Directionality(
    textDirection: TextDirection.ltr,
    child: TerminalTextInput(
      focusNode: node,
      deleteDetection: deleteDetection,
      onText: sent.out.write,
      onBackspace: (n) => sent.out.write('⌫' * n),
      onAction: sent.actions.add,
      onComposing: sent.composing.add,
      child: Focus(focusNode: node, child: const SizedBox.expand()),
    ),
  ));
  node.requestFocus();
  await tester.pump();
  return Harness(tester.state<TerminalTextInputState>(find.byType(TerminalTextInput)), sent, node);
}

Future<void> finish(WidgetTester tester, Harness h) async {
  await tester.pumpWidget(const SizedBox.shrink());
  h.node.dispose();
}

List<String?> resets(WidgetTester tester) => [
      for (final c in tester.testTextInput.log)
        if (c.method == 'TextInput.setEditingState') (c.arguments as Map)['text'] as String?,
    ];

/// Sends deltas the way the engine does (platform channel message).
Future<void> platformDeltas(WidgetTester tester, List<Map<String, Object?>> deltas) async {
  final setClient = tester.testTextInput.log.lastWhere((c) => c.method == 'TextInput.setClient');
  final id = (setClient.arguments as List)[0] as int;
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.textInput.name,
    SystemChannels.textInput.codec.encodeMethodCall(MethodCall('TextInputClient.updateEditingStateWithDeltas', [
      id,
      {'deltas': deltas},
    ])),
    (_) {},
  );
}

Map<String, Object?> insJson(String old, String text) => {
      'oldText': old,
      'deltaText': text,
      'deltaStart': old.length,
      'deltaEnd': old.length,
      'selectionBase': old.length + text.length,
      'selectionExtent': old.length + text.length,
      'selectionAffinity': 'TextAffinity.downstream',
      'selectionIsDirectional': false,
      'composingBase': -1,
      'composingExtent': -1,
    };

void main() {
  group('applyTerminalModifiers', () {
    test('Ctrl makes control codes', () {
      expect(applyTerminalModifiers('c', ctrl: true), '\x03');
      expect(applyTerminalModifiers('C', ctrl: true), '\x03');
      expect(applyTerminalModifiers('d', ctrl: true), '\x04');
      expect(applyTerminalModifiers('[', ctrl: true), '\x1b');
      expect(applyTerminalModifiers(' ', ctrl: true), '\x00');
      expect(applyTerminalModifiers('?', ctrl: true), '\x7f');
      expect(applyTerminalModifiers('/', ctrl: true), '/');
    });
    test('Alt adds ESC; only the first character is modified', () {
      expect(applyTerminalModifiers('b', alt: true), '\x1bb');
      expect(applyTerminalModifiers('x', ctrl: true, alt: true), '\x1b\x18');
      expect(applyTerminalModifiers('cd', ctrl: true), '\x03d');
      expect(applyTerminalModifiers('😀x', alt: true), '\x1b😀x');
    });
    test('no modifier or no text: unchanged', () {
      expect(applyTerminalModifiers('ls'), 'ls');
      expect(applyTerminalModifiers('', ctrl: true), '');
    });
  });

  group('TerminalTextInput', () {
    testWidgets('opens a delta-model connection with two spaces before the cursor', (tester) async {
      final h = await pumpInput(tester);
      final config = tester.testTextInput.setClientArgs!;
      expect(config['enableDeltaModel'], isTrue);
      expect(config['viewId'], tester.view.viewId, reason: 'Windows drops IME text for clients without a view id');
      expect((config['inputType'] as Map)['name'], 'TextInputType.visiblePassword');
      expect(config['autocorrect'], isFalse);
      expect(config['enableSuggestions'], isFalse);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.testTextInput.editingState!['text'], '  ');
      await finish(tester, h);
    });

    testWidgets('keys that reach the platform before a reset are sent once', (tester) async {
      final h = await pumpInput(tester);
      // The platform keeps adding to its text while our reset is on the way.
      h.deltas([ins('  ', 'w')]);
      h.deltas([ins('  w', 'h')]);
      h.deltas([ins('  wh', 'o')]);
      // The reset has arrived.
      h.deltas([ins('  ', 'a')]);
      h.deltas([ins('  a', 'm'), ins('  am', 'i')]);
      expect(h.sent.toString(), 'whoami');
      await tester.pump(const Duration(seconds: 1));
      await finish(tester, h);
    });

    testWidgets('resets the platform text after a pause, not after every key', (tester) async {
      final h = await pumpInput(tester);
      tester.testTextInput.log.clear();
      h.deltas([ins('  ', 'l')]);
      h.deltas([ins('  l', 's')]);
      expect(resets(tester), isEmpty);
      await tester.pump(TerminalTextInputState.resetDelay + const Duration(milliseconds: 50));
      expect(resets(tester), ['  ']);
      expect(h.sent.toString(), 'ls');
      await finish(tester, h);
    });

    testWidgets('backspace: one per deleted character; spaces restored at once', (tester) async {
      final h = await pumpInput(tester);
      h.deltas([ins('  ', 'abc')]);
      h.deltas([del('  abc', 4, 5)]);
      h.deltas([del('  ab', 2, 4)]); // word deletion
      expect(h.sent.toString(), 'abc⌫⌫⌫');
      tester.testTextInput.log.clear();
      h.deltas([del('  ', 1, 2)]); // nothing typed: deletes a space
      expect(h.sent.toString(), 'abc⌫⌫⌫⌫');
      expect(resets(tester), ['  ']);
      await finish(tester, h);
    });

    testWidgets('composed text (CJK) is sent once, when it is committed', (tester) async {
      final h = await pumpInput(tester);
      tester.testTextInput.log.clear();
      h.deltas([ins('  ', 'n', composing: const TextRange(start: 2, end: 3))]);
      expect(h.input.isComposing, isTrue);
      h.deltas([rep('  n', 2, 3, 'ni', composing: const TextRange(start: 2, end: 4))]);
      await tester.pump(TerminalTextInputState.resetDelay * 2);
      expect(h.sent.toString(), '');
      expect(resets(tester), isEmpty, reason: 'no reset while composing');
      h.deltas([rep('  ni', 2, 4, '你')]);
      expect(h.sent.toString(), '你');
      expect(h.sent.composing, ['n', 'ni', null]);
      expect(h.input.isComposing, isFalse);
      await tester.pump(const Duration(seconds: 1));
      await finish(tester, h);
    });

    testWidgets('replacement sends only the changed tail; emoji count as one character', (tester) async {
      final h = await pumpInput(tester);
      h.deltas([ins('  ', 'teh')]);
      h.deltas([rep('  teh', 2, 5, 'the')]);
      expect(h.sent.toString(), 'teh⌫⌫he');
      h.deltas([ins('  the', '😀')]);
      h.deltas([del('  the😀', 5, 7)]);
      expect(h.sent.toString(), 'teh⌫⌫he😀⌫');
      await tester.pump(const Duration(seconds: 1));
      await finish(tester, h);
    });

    testWidgets('desktop: empty base text; actions and focus loss', (tester) async {
      final h = await pumpInput(tester, deleteDetection: false);
      expect(tester.testTextInput.editingState!['text'], '');
      h.deltas([ins('', 'a')]);
      h.input.performAction(TextInputAction.newline);
      expect(h.sent.toString(), 'a');
      expect(h.sent.actions, [TextInputAction.newline]);
      h.node.unfocus();
      await tester.pump();
      expect(h.input.hasInputConnection, isFalse);
      await finish(tester, h);
    });
  });

  group('terminal screen wiring', () {
    testWidgets('hardware keys and soft-keyboard deltas reach the shell once', (tester) async {
      final services = AppServices.forTesting();
      final server = services.newServer(name: 'lab', host: '127.0.0.1', username: 'u', authMethod: AuthMethod.password);
      final session = TerminalSession(id: 't1', server: server, connections: services.connections, activity: services.activity);
      final sent = StringBuffer();
      session.terminal.onOutput = sent.write;
      await tester.pumpWidget(ProviderScope(
        overrides: [servicesProvider.overrideWithValue(services)],
        child: MaterialApp(home: Scaffold(body: TerminalSessionView(session: session))),
      ));
      await tester.pump();
      await tester.pump();
      expect(tester.testTextInput.setClientArgs?['enableDeltaModel'], isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyA); // hardware keyboard
      await platformDeltas(tester, [insJson('', 'w')]); // soft keyboard (desktop base text is empty)
      await platformDeltas(tester, [insJson('w', 'h')]); // made before the reset reached the platform
      await platformDeltas(tester, [insJson('wh', 'o')]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sent.toString(), 'awho\r');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      session.dispose();
      services.dispose();
    });

    // 1.8.0 (owner): "terminal do not have select all, copy and paste were
    // not working properly, there is no cursor, make it proper, i use it a
    // lot".
    group('select all, copy, paste and the cursor (1.8.0)', () {
      late AppServices services;
      late TerminalSession session;
      late StringBuffer sent;
      String? clipboard;

      Future<void> pumpTerminal(WidgetTester tester) async {
        services = AppServices.forTesting();
        final server = services.newServer(name: 'lab', host: '127.0.0.1', username: 'u', authMethod: AuthMethod.password);
        session = TerminalSession(id: 't1', server: server, connections: services.connections, activity: services.activity);
        sent = StringBuffer();
        session.terminal.onOutput = sent.write;
        clipboard = null;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
          if (c.method == 'Clipboard.setData') clipboard = (c.arguments as Map)['text'] as String?;
          if (c.method == 'Clipboard.getData') return clipboard == null ? null : {'text': clipboard};
          if (c.method == 'Clipboard.hasStrings') return {'value': clipboard != null};
          return null;
        });
        tester.view.physicalSize = const Size(900, 600);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(ProviderScope(
          overrides: [servicesProvider.overrideWithValue(services)],
          child: MaterialApp(home: Scaffold(body: TerminalSessionView(session: session))),
        ));
        await tester.pump();
        await tester.pump();
        // Output of the shell: a line with the spaces a terminal fills in,
        // another line, the prompt with a typed command.
        session.terminal.write('line one   \r\nline two\r\n\$ echo abc');
        await tester.pump();
      }

      Future<void> done(WidgetTester tester) async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
        session.dispose();
        services.dispose();
        tester.view.reset();
      }

      Future<void> keys(WidgetTester tester, List<LogicalKeyboardKey> held, LogicalKeyboardKey key) async {
        for (final k in held) {
          await tester.sendKeyDownEvent(k);
        }
        await tester.sendKeyEvent(key);
        for (final k in held.reversed) {
          await tester.sendKeyUpEvent(k);
        }
        await tester.pump();
      }

      /// The middle of the cell at [col] on the cursor's line, on screen.
      Offset cell(WidgetTester tester, int col) {
        final r = tester.state<TerminalViewState>(find.byType(TerminalView)).renderTerminal;
        final size = r.cellSize;
        final row = session.terminal.buffer.absoluteCursorY;
        return r.localToGlobal(Offset((col + 0.5) * size.width, (row + 0.5) * size.height));
      }

      testWidgets('Select all takes the whole history; Ctrl+C copies it (no interrupt), then is the interrupt again', (tester) async {
        await pumpTerminal(tester);
        await keys(tester, [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft], LogicalKeyboardKey.keyA);
        expect(session.viewController.selection, isNotNull);
        await keys(tester, [LogicalKeyboardKey.controlLeft], LogicalKeyboardKey.keyC);
        await tester.pump();
        expect(clipboard, 'line one\nline two\n\$ echo abc', reason: 'no padding spaces, no empty lines below the prompt');
        expect(sent.toString(), isNot(contains('\x03')), reason: 'with text selected Ctrl+C copies');
        expect(session.viewController.selection, isNull, reason: 'the selection ends with the copy');
        await keys(tester, [LogicalKeyboardKey.controlLeft], LogicalKeyboardKey.keyC);
        expect(sent.toString(), contains('\x03'), reason: 'without a selection Ctrl+C stops the program');
        await done(tester);
      });

      testWidgets('the toolbar has Select all, Copy and Paste; Paste asks before many lines', (tester) async {
        await pumpTerminal(tester);
        await tester.tap(find.byTooltip('Select all (Ctrl+Shift+A)'));
        await tester.pump();
        await tester.tap(find.byIcon(Icons.copy));
        await tester.pump();
        expect(clipboard, 'line one\nline two\n\$ echo abc');

        clipboard = 'uptime';
        await tester.tap(find.byIcon(Icons.paste));
        await tester.pump();
        expect(sent.toString(), endsWith('uptime'));

        clipboard = 'ls\nrm -r tmp';
        await keys(tester, [LogicalKeyboardKey.controlLeft], LogicalKeyboardKey.keyV);
        await tester.pumpAndSettle();
        expect(find.text('Paste multiple lines?'), findsOneWidget, reason: 'Ctrl+V asks too (before 1.8.0 only the button did)');
        await tester.tap(find.widgetWithText(FilledButton, 'Paste'));
        await tester.pumpAndSettle();
        expect(sent.toString(), contains('ls\rrm -r tmp'));
        await done(tester);
      });

      testWidgets('right-click: Copy only with a selection, Paste, Select all', (tester) async {
        await pumpTerminal(tester);
        await tester.tapAt(cell(tester, 3), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(find.text('Select all'), findsOneWidget);
        expect(find.text('Paste'), findsOneWidget);
        expect(tester.widget<PopupMenuItem<String>>(find.widgetWithText(PopupMenuItem<String>, 'Copy')).enabled, isFalse);
        await tester.tap(find.text('Select all'));
        await tester.pumpAndSettle();
        expect(session.selectedText(), 'line one\nline two\n\$ echo abc');
        await done(tester);
      });

      testWidgets('a finger on the command line puts the cursor there (arrow keys), a mouse click does not', (tester) async {
        await pumpTerminal(tester);
        expect(session.terminal.buffer.cursorX, 10);
        await tester.tapAt(cell(tester, 4), kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 400));
        expect(sent.toString(), isEmpty);
        await tester.tapAt(cell(tester, 4), kind: PointerDeviceKind.touch);
        await tester.pump(const Duration(milliseconds: 400));
        expect(sent.toString(), '\x1b[D' * 6, reason: 'from after "abc" to the "h" of echo');
        // Past the end of the typed text: no further than the end.
        sent.clear();
        await tester.tapAt(cell(tester, 40), kind: PointerDeviceKind.touch);
        await tester.pump(const Duration(milliseconds: 400));
        expect(sent.toString(), isEmpty, reason: 'the cursor is at the end already (the shell did not echo the moves)');
        await done(tester);
      });

      testWidgets('a tap brings the soft keyboard back after it was closed (Back on Android)', (tester) async {
        await pumpTerminal(tester);
        expect(tester.testTextInput.hasAnyClients, isTrue);
        // The keyboard is closed by the phone (the engine ends the connection).
        tester.testTextInput.closeConnection();
        await tester.pump();
        tester.testTextInput.log.clear();
        await tester.tapAt(cell(tester, 20), kind: PointerDeviceKind.touch);
        await tester.pump();
        expect(tester.testTextInput.log.map((c) => c.method), containsAll(['TextInput.setClient', 'TextInput.show']),
            reason: 'xterm 4.0.0 never calls TerminalView.onTapUp, so before 1.8.0 a tap did not open the keyboard again');
        await done(tester);
      });

      testWidgets('the iPhone space-bar trackpad moves the cursor one character per cell width', (tester) async {
        await pumpTerminal(tester);
        final input = tester.state<TerminalTextInputState>(find.byType(TerminalTextInput));
        final w = tester.state<TerminalViewState>(find.byType(TerminalView)).renderTerminal.cellSize.width;
        input.updateFloatingCursor(RawFloatingCursorPoint(state: FloatingCursorDragState.Start, offset: const Offset(50, 0)));
        input.updateFloatingCursor(RawFloatingCursorPoint(state: FloatingCursorDragState.Update, offset: Offset(50 + w * 3.4, 2)));
        expect(sent.toString(), '\x1b[C' * 3);
        sent.clear();
        input.updateFloatingCursor(RawFloatingCursorPoint(state: FloatingCursorDragState.Update, offset: Offset(50 - w * 1.2, 0)));
        expect(sent.toString(), '\x1b[D' * 4);
        input.updateFloatingCursor(RawFloatingCursorPoint(state: FloatingCursorDragState.End, offset: Offset.zero));
        await done(tester);
      });

      testWidgets('a quick double tap with a finger selects a word and offers Copy, Select all and Paste', (tester) async {
        // Found on the emulator (real finger events, 1.8.0): xterm selects
        // the word of a double tap whose second tap is shorter than the
        // 100 ms press timeout only when the finger lifts, after this
        // screen's pointer-up handler had already decided "no selection".
        await pumpTerminal(tester);
        final at = cell(tester, 3);
        final first = await tester.startGesture(at, kind: PointerDeviceKind.touch);
        await tester.pump(const Duration(milliseconds: 50));
        await first.up();
        await tester.pump(const Duration(milliseconds: 120));
        final second = await tester.startGesture(at, kind: PointerDeviceKind.touch);
        await tester.pump(const Duration(milliseconds: 50));
        await second.up();
        await tester.pumpAndSettle();
        expect(session.selectedText(), 'echo');
        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('Select all'), findsOneWidget);
        expect(find.text('Paste'), findsOneWidget);
        await tester.tap(find.text('Copy'));
        await tester.pumpAndSettle();
        expect(clipboard, 'echo');
        await done(tester);
      });

      testWidgets('touch and hold selects a word; lifting the finger offers Copy, Select all and Paste', (tester) async {
        await pumpTerminal(tester);
        await tester.longPressAt(cell(tester, 3));
        await tester.pumpAndSettle();
        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('Select all'), findsOneWidget);
        expect(find.text('Paste'), findsOneWidget);
        await tester.tap(find.text('Copy'));
        await tester.pumpAndSettle();
        expect(clipboard, 'echo');
        await done(tester);
      });
    });

    test('copied terminal text: no padding spaces at line ends, no empty lines at the end', () {
      expect(tidyTerminalText('a  \nb\t \n\n  \n'), 'a\nb');
      expect(tidyTerminalText('  indented'), '  indented');
      expect(tidyTerminalText(''), '');
    });

    testWidgets('xterm 4.0.0 built-in IME path repeats keys that arrive before its reset (the original bug)', (tester) async {
      // Characterisation of the upstream behaviour that TerminalTextInput
      // works around. If this starts failing after an xterm upgrade, the
      // upstream code changed and the workaround can be re-evaluated.
      final terminal = Terminal();
      final sent = StringBuffer();
      terminal.onOutput = sent.write;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TerminalView(terminal, autofocus: true, deleteDetection: true)),
      ));
      await tester.pump();
      for (final text in ['  w', '  wh', '  who']) {
        tester.testTextInput.updateEditingValue(TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length)));
        await tester.pump();
      }
      expect(sent.toString(), 'wwhwho');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
