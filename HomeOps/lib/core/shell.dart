/// POSIX shell helpers used to build remote commands safely.
///
/// Every value that originates from the UI or from remote listings must be
/// passed through [shQuote] before it is placed into a command line. Command
/// templates themselves are constants defined in the service classes.
library;

final RegExp _safeBare = RegExp(r'^[A-Za-z0-9_@%+=:,./-]+$');

/// Quotes [value] for safe use as a single word in a POSIX `sh` command line.
///
/// Throws [ArgumentError] when the value contains a NUL byte, which cannot be
/// represented in a shell argument and usually indicates hostile input.
String shQuote(String value) {
  if (value.contains('\u0000')) {
    throw ArgumentError.value(value, 'value', 'contains a NUL byte');
  }
  if (value.isEmpty) return "''";
  if (_safeBare.hasMatch(value) && !value.startsWith('-')) return value;
  return "'${value.replaceAll("'", r"'\''")}'";
}

/// Joins already-validated argument words with [shQuote].
String shJoin(Iterable<String> words) => words.map(shQuote).join(' ');
