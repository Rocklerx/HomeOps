import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/app.dart';
import 'package:homeops/services/companion/companion_models.dart';
import 'package:material_ui/material_ui.dart';

AppMessage _message({required bool important}) {
  final at = DateTime(2026, 1, 1, 8);
  return AppMessage(
    id: 'm1',
    kind: RuleKind.scheduled,
    title: 'Good morning',
    body: 'Test message',
    important: important,
    dueAt: at,
    state: MessageState.active,
    createdAt: at,
    updatedAt: at,
  );
}

void main() {
  // Found in 1.6.0 testing: the bar for a new message has an "Open" button,
  // and a bar with a button stays until it is closed unless it says
  // otherwise, so it covered the bottom of the screen for good.
  for (final important in [false, true]) {
    testWidgets('the message bar closes by itself (important: $important)', (tester) async {
      final key = GlobalKey<ScaffoldMessengerState>();
      await tester.pumpWidget(MaterialApp(scaffoldMessengerKey: key, home: const Scaffold(body: SizedBox.expand())));
      final bar = messageBar(_message(important: important));
      expect(bar.persist, isFalse);
      expect(bar.duration, Duration(seconds: important ? 10 : 5));
      key.currentState!.showSnackBar(bar);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Good morning · Test message'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      await tester.pump(bar.duration);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Good morning · Test message'), findsNothing, reason: 'gone after ${bar.duration.inSeconds} s');
    });
  }
}
