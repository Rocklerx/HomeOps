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
