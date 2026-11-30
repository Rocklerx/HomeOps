import 'dart:convert';

import '../../core/validators.dart';
import '../../models/systemd.dart';

abstract final class SystemdParsers {
  static final RegExp _ws = RegExp(r'\s+');

  /// Parses the combined output of `systemctl list-units --type=service --all
  /// --plain --no-legend` and `systemctl list-unit-files --type=service
  /// --no-legend`, separated by a `@@files` marker line.
  static List<SystemdUnit> parseUnits(String output) {
    final parts = output.split('@@files');
    final units = <String, SystemdUnit>{};
    for (final line in const LineSplitter().convert(parts.first)) {
      var t = line.trim();
      if (t.isEmpty) continue;
      // Defensive: strip status bullets if --plain was ignored.
      if (t.startsWith('●') || t.startsWith('*')) t = t.substring(1).trim();
      final p = t.split(_ws);
      if (p.length < 4) continue;
      final name = p[0];
      if (!Validators.isServiceUnit(name)) continue;
      units[name] = SystemdUnit(
        name: name,
        load: p[1],
        active: p[2],
        sub: p[3],
        description: p.length > 4 ? p.sublist(4).join(' ') : '',
      );
    }
    if (parts.length > 1) {
      for (final line in const LineSplitter().convert(parts[1])) {
        final p = line.trim().split(_ws);
        if (p.length < 2) continue;
        final name = p[0];
        if (!Validators.isServiceUnit(name)) continue;
        final state = p[1];
        final existing = units[name];
        if (existing != null) {
          units[name] = existing.copyWith(unitFileState: state);
        } else if (!name.endsWith('@.service')) {
          units[name] = SystemdUnit(name: name, load: 'unloaded', active: 'inactive', sub: 'dead', unitFileState: state);
        }
      }
    }
    final list = units.values.toList()
      ..sort((a, b) {
        int rank(SystemdUnit u) => u.isFailed ? 0 : (u.isActive ? 1 : 2);
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.name.compareTo(b.name);
      });
    return list;
  }

  /// Parses `systemctl show -p ...` key=value output.
  static Map<String, String> parseShow(String output) {
    final out = <String, String>{};
    for (final line in const LineSplitter().convert(output)) {
      final i = line.indexOf('=');
      if (i > 0) out[line.substring(0, i)] = line.substring(i + 1);
    }
    return out;
  }

  static bool isPermissionError(String text) {
    final t = text.toLowerCase();
    return t.contains('interactive authentication required') ||
        t.contains('access denied') ||
        t.contains('permission denied') ||
        t.contains('authentication is required') ||
        t.contains('a password is required') ||
        t.contains('not in the sudoers') ||
        t.contains('incorrect password');
  }

  static bool isJournalRestricted(String text) {
    final t = text.toLowerCase();
    return t.contains('no journal files were opened due to insufficient permissions') ||
        t.contains('you are currently not seeing messages from other users and the system');
  }
}
