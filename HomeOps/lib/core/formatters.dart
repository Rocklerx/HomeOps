import 'package:intl/intl.dart';

/// Human-readable formatting helpers. All functions are pure and safe to call
/// with any input; unknown values are rendered as an em dash.
abstract final class Fmt {
  static const String unknown = '—';

  static const List<String> _units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];

  /// Formats a byte count using binary multiples (1 KB = 1024 B).
  static String bytes(num? value, {int decimals = 1}) {
    if (value == null || value.isNaN || value < 0) return unknown;
    var v = value.toDouble();
    var unit = 0;
    while (v >= 1024 && unit < _units.length - 1) {
      v /= 1024;
      unit++;
    }
    if (unit == 0) return '${v.toInt()} B';
    final digits = v >= 100 ? 0 : decimals;
    return '${v.toStringAsFixed(digits)} ${_units[unit]}';
  }

  /// Formats a transfer rate in bytes per second.
  static String rate(num? bytesPerSecond) {
    if (bytesPerSecond == null || bytesPerSecond.isNaN || bytesPerSecond < 0) {
      return unknown;
    }
    return '${bytes(bytesPerSecond)}/s';
  }

  static String percent(num? value, {int decimals = 0}) {
    if (value == null || value.isNaN || value.isInfinite) return unknown;
    return '${value.toStringAsFixed(decimals)}%';
  }

  static String number(num? value, {int decimals = 2}) {
    if (value == null || value.isNaN) return unknown;
    return value.toStringAsFixed(decimals);
  }

  /// Formats a duration compactly, e.g. `3d 4h`, `5h 12m`, `42s`.
  static String duration(Duration? d) {
    if (d == null) return unknown;
    if (d.isNegative) d = Duration.zero;
    final days = d.inDays;
    final hours = d.inHours % 24;
    final minutes = d.inMinutes % 60;
    final seconds = d.inSeconds % 60;
    if (days > 0) return '${days}d ${hours}h';
    if (hours > 0) return '${hours}h ${minutes}m';
    if (minutes > 0) return '${minutes}m ${seconds}s';
    return '${seconds}s';
  }

  static String uptime(num? seconds) {
    if (seconds == null || seconds.isNaN) return unknown;
    return duration(Duration(seconds: seconds.round()));
  }

  /// Relative time such as `just now`, `5 min ago`, `3 h ago`, `2 d ago`.
  static String relative(DateTime? time, {DateTime? now}) {
    if (time == null) return unknown;
    final ref = now ?? DateTime.now();
    final diff = ref.difference(time);
    if (diff.isNegative || diff.inSeconds < 10) return 'just now';
    if (diff.inSeconds < 60) return '${diff.inSeconds} s ago';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours} h ago';
    if (diff.inDays < 30) return '${diff.inDays} d ago';
    return dateTime(time);
  }

  /// Times are shown on a 12-hour clock ("9:41 PM", the owner's choice in
  /// 1.5.0) unless the 24-hour setting is on (set from the settings at start
  /// and on every change). Stored times stay "HH:mm".
  static bool use24h = false;

  static String get _clockPattern => use24h ? 'HH:mm' : 'h:mm a';
  static String get _clockSecondsPattern => use24h ? 'HH:mm:ss' : 'h:mm:ss a';

  static String dateTime(DateTime? t) =>
      t == null ? unknown : DateFormat('yyyy-MM-dd $_clockSecondsPattern').format(t.toLocal());
  static String dateTimeShort(DateTime? t) =>
      t == null ? unknown : DateFormat('yyyy-MM-dd $_clockPattern').format(t.toLocal());
  static String time(DateTime? t) =>
      t == null ? unknown : DateFormat(_clockSecondsPattern).format(t.toLocal());
  static String hourMinute(DateTime? t) =>
      t == null ? unknown : DateFormat(_clockPattern).format(t.toLocal());
  static String dayHourMinute(DateTime? t) =>
      t == null ? unknown : DateFormat('MMM d $_clockPattern').format(t.toLocal());

  /// "9:41 PM" (or "21:41").
  static String clock(DateTime? t) => hourMinute(t);

  /// A date pattern followed by the clock: `dateClock('EEE d MMM,', t)` ->
  /// "Mon 30 Nov, 9:41 PM".
  static String dateClock(String datePattern, DateTime t) => DateFormat('$datePattern $_clockPattern').format(t.toLocal());

  /// A stored "HH:mm" shown on the clock in use ("21:30" -> "9:30 PM");
  /// anything else is returned unchanged.
  static String clockText(String hhmm) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hhmm.trim());
    if (m == null) return hhmm;
    final h = int.parse(m[1]!), min = int.parse(m[2]!);
    if (h > 23 || min > 59) return hhmm;
    return clock(DateTime(2000, 1, 1, h, min));
  }

  static String celsius(num? value) {
    if (value == null || value.isNaN) return unknown;
    return '${value.toStringAsFixed(0)} °C';
  }

  /// Unix permission bits (e.g. 0o755) to `rwxr-xr-x`.
  static String permissions(int? mode) {
    if (mode == null) return unknown;
    const chars = 'rwxrwxrwx';
    final buf = StringBuffer();
    for (var i = 0; i < 9; i++) {
      final bit = 1 << (8 - i);
      buf.write((mode & bit) != 0 ? chars[i] : '-');
    }
    return buf.toString();
  }

  static String octal(int? mode) {
    if (mode == null) return unknown;
    return (mode & 0x1FF).toRadixString(8).padLeft(3, '0');
  }

  /// Shortens long identifiers, e.g. container ids, to [length] characters.
  static String shortId(String? id, {int length = 12}) {
    if (id == null || id.isEmpty) return unknown;
    return id.length <= length ? id : id.substring(0, length);
  }
}
