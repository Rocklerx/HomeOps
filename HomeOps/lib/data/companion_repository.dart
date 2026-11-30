import '../services/companion/companion_models.dart';
import 'database.dart';

/// Settings that are the same on all devices (synced): quiet hours, Home
/// Assistant addresses, companion switches.
class SharedSettings {
  SharedSettings(this._db);
  final AppDatabase _db;

  String? get(String key) {
    final r = _db.db.select('SELECT value FROM shared_settings WHERE key = ?', [key]);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  void set(String key, String value) {
    if (get(key) == value) return;
    _db.db.execute(
      'INSERT INTO shared_settings (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      [key, value, DateTime.now().millisecondsSinceEpoch],
    );
    _db.notifyChanged('shared_settings');
  }

  QuietHours get quietHours => QuietHours(
        enabled: get('quiet.enabled') != 'false',
        start: ReminderRule.isTime(get('quiet.start') ?? '') ? get('quiet.start')! : '23:00',
        end: ReminderRule.isTime(get('quiet.end') ?? '') ? get('quiet.end')! : '07:00',
      );

  set quietHours(QuietHours q) {
    set('quiet.enabled', '${q.enabled}');
    set('quiet.start', q.start);
    set('quiet.end', q.end);
  }

  /// Minutes a "Snooze" waits.
  int get snoozeMinutes => int.tryParse(get('companion.snooze') ?? '')?.clamp(5, 240) ?? 10;
  set snoozeMinutes(int m) => set('companion.snooze', '$m');
}

/// Reminder rules and messages of the companion (both synced).
class CompanionRepository {
  CompanionRepository(this._db, this.shared);
  final AppDatabase _db;
  final SharedSettings shared;

  /// Version of the default rules; raised when new defaults are added.
  static const defaultsVersion = 1;

  List<ReminderRule> rules() => [
        for (final r in _db.db.select('SELECT * FROM reminder_rules ORDER BY sort_order, created_at')) ?ReminderRule.fromRow(r),
      ];

  ReminderRule? rule(String id) {
    final r = _db.db.select('SELECT * FROM reminder_rules WHERE id = ?', [id]);
    return r.isEmpty ? null : ReminderRule.fromRow(r.first);
  }

  void upsertRule(ReminderRule rule) {
    final row = rule.toRow();
    final cols = row.keys.toList();
    _db.db.execute(
      'INSERT INTO reminder_rules (${cols.join(', ')}) VALUES (${List.filled(cols.length, '?').join(', ')}) '
      'ON CONFLICT(id) DO UPDATE SET ${cols.where((c) => c != 'id').map((c) => '$c = excluded.$c').join(', ')}',
      row.values.toList(),
    );
    _db.notifyChanged('reminder_rules');
  }

  void deleteRule(String id) {
    _db.db.execute('DELETE FROM reminder_rules WHERE id = ?', [id]);
    _db.notifyChanged('reminder_rules');
  }

  /// Adds the default rules once (fixed ids, so two devices that start
  /// before their first sync do not create doubles).
  void ensureDefaults({DateTime? now}) {
    final have = int.tryParse(shared.get('companion.defaults') ?? '') ?? 0;
    if (have >= defaultsVersion) return;
    final t = now ?? DateTime.now();
    var order = 0;
    ReminderRule r(String id, RuleKind kind, String title, {List<String> times = const [], List<int> days = const [1, 2, 3, 4, 5, 6, 7], bool important = false, Map<String, Object?> params = const {}}) =>
        ReminderRule(id: 'default.$id', kind: kind, title: title, times: times, days: days, important: important, params: params, sortOrder: order++, createdAt: t, updatedAt: t);
    const weekdays = [1, 2, 3, 4, 5];
    final defaults = [
      r('good_morning', RuleKind.scheduled, 'Good morning', times: ['07:30'], params: {'context': 'morning', 'scene': 'good-morning'}),
      r('nice_day', RuleKind.scheduled, 'Have a nice day', times: ['09:00'], days: weekdays),
      r('medicine_morning', RuleKind.medicine, 'Have you taken your morning tablets?', times: ['09:30'], important: true, params: {'slot': 'morning', 'repeat': 15}),
      r('medicine_night', RuleKind.medicine, 'Have you taken your night tablets?', times: ['21:30'], important: true, params: {'slot': 'night', 'repeat': 15}),
      r('dinner', RuleKind.scheduled, 'Remember to eat dinner', times: ['20:00']),
      r('break', RuleKind.breaks, 'Take a break', days: weekdays, params: {'every': 120, 'from': '10:00', 'to': '18:00'}),
      r('tasks', RuleKind.tasks, 'You have unfinished tasks', times: ['18:00']),
      r('event', RuleKind.event, 'Your next calendar event is approaching', params: {'before': 15}),
      r('rain', RuleKind.rain, 'Rain is expected soon', params: {'within': 60, 'chance': 60}),
      r('server_offline', RuleKind.serverOffline, 'One of your servers is offline', important: true, params: {'after': 10}),
      r('backup', RuleKind.backup, 'Your backup failed', important: true),
      r('disk', RuleKind.disk, 'External drive', params: {'full': 90}),
      r('good_night', RuleKind.scheduled, 'Good night', times: ['22:30'], params: {'context': 'night', 'scene': 'good-night'}),
    ];
    _db.transaction(() {
      for (final d in defaults) {
        if (rule(d.id) == null) {
          final row = d.toRow();
          _db.db.execute('INSERT INTO reminder_rules (${row.keys.join(', ')}) VALUES (${List.filled(row.length, '?').join(', ')})', row.values.toList());
        }
      }
    });
    shared.set('companion.defaults', '$defaultsVersion');
    _db.notifyChanged('reminder_rules');
  }

  AppMessage? message(String id) {
    final r = _db.db.select('SELECT * FROM messages WHERE id = ?', [id]);
    return r.isEmpty ? null : AppMessage.fromRow(r.first);
  }

  void upsertMessage(AppMessage m) {
    final row = m.toRow();
    final cols = row.keys.toList();
    _db.db.execute(
      'INSERT INTO messages (${cols.join(', ')}) VALUES (${List.filled(cols.length, '?').join(', ')}) '
      'ON CONFLICT(id) DO UPDATE SET ${cols.where((c) => c != 'id').map((c) => '$c = excluded.$c').join(', ')}',
      row.values.toList(),
    );
    _db.notifyChanged('messages');
  }

  /// Messages waiting for the user (active or snoozed), newest first.
  List<AppMessage> open() => [
        for (final r in _db.db.select("SELECT * FROM messages WHERE state IN ('active', 'snoozed') ORDER BY due_at DESC")) ?AppMessage.fromRow(r),
      ];

  /// Messages since [since], newest first.
  List<AppMessage> history({required DateTime since, int limit = 500}) => [
        for (final r in _db.db.select('SELECT * FROM messages WHERE due_at >= ? ORDER BY due_at DESC LIMIT ?', [since.millisecondsSinceEpoch, limit]))
          ?AppMessage.fromRow(r),
      ];

  /// Removes messages older than [keep] (default 90 days).
  int purge({Duration keep = const Duration(days: 90), DateTime? now}) {
    final cut = (now ?? DateTime.now()).subtract(keep).millisecondsSinceEpoch;
    _db.db.execute('DELETE FROM messages WHERE due_at < ?', [cut]);
    final n = _db.db.updatedRows;
    if (n > 0) _db.notifyChanged('messages');
    return n;
  }
}
