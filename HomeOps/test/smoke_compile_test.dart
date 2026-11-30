import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:xterm/xterm.dart';

void main() {
  test('sqlite3 native library loads', () {
    final db = sqlite3.openInMemory();
    db.execute('CREATE TABLE t (x INTEGER)');
    db.execute('INSERT INTO t VALUES (42)');
    expect(db.select('SELECT x FROM t').first['x'], 42);
    db.close();
  });

  test('dartssh2 types are available', () {
    expect(const SSHPtyConfig().type, 'xterm-256color');
  });

  testWidgets('xterm TerminalView renders', (tester) async {
    final terminal = Terminal(maxLines: 1000);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: TerminalView(terminal))),
    );
    terminal.write('hello \x1b[31mred\x1b[0m world\r\n');
    await tester.pump();
    expect(terminal.buffer.lines[0].toString(), contains('hello red world'));
  });
}
