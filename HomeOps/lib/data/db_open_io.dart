import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart';

/// Windows, Android, iPhone: SQLite in the app's own folder.
Future<void> prepareSqlite() async {}

CommonDatabase openSqliteFile(String path) => sqlite3.open(path);

CommonDatabase openSqliteMemory() => sqlite3.openInMemory();
