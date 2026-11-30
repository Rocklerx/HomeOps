import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/medication_repository.dart';
import 'package:homeops/data/repositories.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('a 1.0 database (schema v1) is upgraded without losing servers', () {
    final dir = Directory.systemTemp.createTempSync('homeops_migration');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = p.join(dir.path, 'old.db');

    final raw = sqlite3.open(path);
    for (final stmt in AppDatabase.schemaV1ForTesting) {
      raw.execute(stmt);
    }
    raw.execute(
      "INSERT INTO servers (id, name, host, port, username, auth_method, created_at, updated_at) "
      "VALUES ('s1', 'homeserver', '192.168.1.10', 22, 'admin', 'password', 1, 1)",
    );
    raw.userVersion = 1;
    raw.close();

    final db = AppDatabase.open(path);
    addTearDown(db.close);
    expect(db.db.userVersion, AppDatabase.schemaVersion);
    final repo = ServerRepository(db);
    final s = repo.get('s1')!;
    expect(s.name, 'homeserver');
    expect(s.wolPort, 9);
    expect(s.wolMac, isNull);
    expect(s.wolRelayIds, isEmpty);
    expect(s.wolManual, isFalse);

    repo.upsert(s.copyWith(wolMac: '3c:7c:3f:12:ab:cd', wolRelayIds: ['s2'], wolTools: ['python3'], wolCheckedAt: DateTime(2026, 11, 27)));
    final again = repo.get('s1')!;
    expect(again.wolMac, '3c:7c:3f:12:ab:cd');
    expect(again.wolRelayIds, ['s2']);
    expect(again.wolTools, ['python3']);
    expect(again.wolCheckedAt, DateTime(2026, 11, 27));

    final links = WebLinkRepository(db);
    links.set('s1', 'jellyfin', 'http://192.168.1.10:8096');
    expect(links.forServer('s1'), {'jellyfin': 'http://192.168.1.10:8096'});
    repo.delete('s1');
    expect(links.forServer('s1'), isEmpty, reason: 'links are removed with their server');

    // v3 (1.2): medicine log and sync bookkeeping.
    final meds = MedicationRepository(db);
    final m = meds.create(name: 'Test medicine', slots: [DoseSlot.morning]);
    meds.logDose(m.id, DoseSlot.morning, day: '2026-11-28');
    expect(meds.day('2026-11-28'), hasLength(1));
    expect(db.db.select('SELECT COUNT(*) AS n FROM sync_records').first['n'], 0);

    // v4 (1.3): the new tables exist and are empty; servers keep working.
    for (final t in ['weather_places', 'weather_cache', 'reminder_rules', 'messages', 'backup_jobs', 'backup_state', 'home_devices', 'home_groups', 'scenes', 'google_cache', 'shared_settings']) {
      expect(db.db.select('SELECT COUNT(*) AS n FROM $t').first['n'], 0, reason: t);
    }
    final cols = db.db.select('PRAGMA table_info(home_devices)').map((r) => r['name']).toSet();
    expect(cols, containsAll(['entity_id', 'name', 'kind', 'essential', 'confirm_off', 'extra']));
    expect(repo.all(), isEmpty);
  });

  test('medicine log: log, undo, history, remove', () {
    final db = AppDatabase.inMemory();
    addTearDown(db.close);
    final meds = MedicationRepository(db);
    final a = meds.create(name: 'A', dose: '500 mg', slots: [DoseSlot.morning, DoseSlot.night]);
    final b = meds.create(name: 'B', slots: [DoseSlot.night]);
    expect(meds.all().map((m) => m.name), ['A', 'B']);
    expect(a.title, 'A · 500 mg');

    meds.logDose(a.id, DoseSlot.morning, day: '2026-11-27', at: DateTime(2026, 11, 27, 7, 30));
    meds.logDose(a.id, DoseSlot.night, day: '2026-11-27', at: DateTime(2026, 11, 27, 22));
    meds.logDose(b.id, DoseSlot.night, day: '2026-11-28', at: DateTime(2026, 11, 28, 21));
    // Logging the same dose twice keeps one entry (the newer time).
    meds.logDose(b.id, DoseSlot.night, day: '2026-11-28', at: DateTime(2026, 11, 28, 21, 30));
    expect(meds.entries(fromDay: '2026-11-27', toDay: '2026-11-28'), hasLength(3));
    expect(meds.day('2026-11-28').values.single.takenAt, DateTime(2026, 11, 28, 21, 30));

    meds.unlogDose(a.id, DoseSlot.night, '2026-11-27');
    expect(meds.day('2026-11-27').keys, [DoseEntry.entryId(a.id, '2026-11-27', DoseSlot.morning)]);

    meds.upsert(a.copyWith(active: false));
    expect(meds.all(includeInactive: false).map((m) => m.name), ['B']);
    meds.delete(a.id);
    expect(meds.all().map((m) => m.name), ['B']);
    expect(meds.entries(fromDay: '2026-11-27', toDay: '2026-11-27'), isEmpty, reason: 'log removed with the medicine');
  });
}
