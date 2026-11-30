import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'redactor.dart';

enum LogLevel { debug, info, warning, error }

@immutable
class LogEntry {
  const LogEntry(this.time, this.level, this.tag, this.message);

  final DateTime time;
  final LogLevel level;
  final String tag;
  final String message;

  @override
  String toString() =>
      '${time.toIso8601String()} ${level.name.toUpperCase().padRight(7)} [$tag] $message';
}

/// In-memory diagnostic log. Every message is redacted before it is stored,
/// so diagnostics never contain passwords, private keys or tokens.
class AppLog {
  AppLog._();

  static final AppLog instance = AppLog._();

  static const int maxEntries = 2000;

  final ListQueue<LogEntry> _entries = ListQueue<LogEntry>();

  List<LogEntry> get entries => List.unmodifiable(_entries);

  void log(LogLevel level, String tag, String message, [Object? error]) {
    final text = Redactor.redact(error == null ? message : '$message: $error');
    final entry = LogEntry(DateTime.now(), level, tag, text);
    _entries.addLast(entry);
    while (_entries.length > maxEntries) {
      _entries.removeFirst();
    }
    if (kDebugMode) debugPrint(entry.toString());
  }

  void d(String tag, String message) => log(LogLevel.debug, tag, message);
  void i(String tag, String message) => log(LogLevel.info, tag, message);
  void w(String tag, String message, [Object? error]) =>
      log(LogLevel.warning, tag, message, error);
  void e(String tag, String message, [Object? error]) =>
      log(LogLevel.error, tag, message, error);

  String export() => _entries.map((e) => e.toString()).join('\n');

  void clear() => _entries.clear();
}

final AppLog log = AppLog.instance;
