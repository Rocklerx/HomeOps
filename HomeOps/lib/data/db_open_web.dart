import 'package:sqlite3/wasm.dart';

/// HomeOps Web (1.7.0): SQLite compiled to WebAssembly (web/sqlite3.wasm,
/// from the sqlite3 package's release of the same version). The browser
/// keeps no database of its own: each visit starts empty and the encrypted
/// sync brings the data, as on a new device.
WasmSqlite3? _sqlite;

Future<void> prepareSqlite() async {
  if (_sqlite != null) return;
  final s = await WasmSqlite3.loadFromUrl(Uri.base.resolve('sqlite3.wasm'));
  s.registerVirtualFileSystem(InMemoryFileSystem(), makeDefault: true);
  _sqlite = s;
}

WasmSqlite3 get _ready => _sqlite ?? (throw StateError('prepareSqlite() must run first.'));

CommonDatabase openSqliteFile(String path) => _ready.openInMemory();

CommonDatabase openSqliteMemory() => _ready.openInMemory();
