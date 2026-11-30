import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../services/home/home_models.dart';
import 'companion_repository.dart';
import 'database.dart';

/// Devices shown on the Home page, groups and scenes (all synced).
class HomeRepository {
  HomeRepository(this._db, this._shared);
  final AppDatabase _db;
  final SharedSettings _shared;
  static const _uuid = Uuid();

  /// Version of the default scenes; a synced marker, so scenes the user
  /// deleted are not created again (also not by another device).
  static const defaultScenesVersion = 1;
  static const _scenesKey = 'home.defaultScenes';

  int get _now => DateTime.now().millisecondsSinceEpoch;

  // ---- devices ----------------------------------------------------------

  List<HomeDevice> devices() => [for (final r in _db.db.select('SELECT * FROM home_devices ORDER BY sort_order, name, entity_id')) HomeDevice.fromRow(r)];

  HomeDevice? device(String entityId) {
    final r = _db.db.select('SELECT * FROM home_devices WHERE entity_id = ?', [entityId]);
    return r.isEmpty ? null : HomeDevice.fromRow(r.first);
  }

  void saveDevice(HomeDevice d) {
    _db.db.execute(
      'INSERT INTO home_devices (entity_id, name, kind, hidden, essential, confirm_off, extra, sort_order, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(entity_id) DO UPDATE SET name = excluded.name, kind = excluded.kind, hidden = excluded.hidden, essential = excluded.essential, '
      'confirm_off = excluded.confirm_off, extra = excluded.extra, sort_order = excluded.sort_order, updated_at = excluded.updated_at',
      [d.entityId, d.name, d.kind.name, d.hidden ? 1 : 0, d.essential ? 1 : 0, d.confirmOff ? 1 : 0, jsonEncode(d.extra), d.sortOrder, _now],
    );
    _db.notifyChanged('home_devices');
  }

  int nextDeviceOrder() {
    final r = _db.db.select('SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM home_devices');
    return r.first['n'] as int;
  }

  void removeDevice(String entityId) {
    _db.db.execute('DELETE FROM home_devices WHERE entity_id = ?', [entityId]);
    _db.notifyChanged('home_devices');
  }

  // ---- groups -----------------------------------------------------------

  List<HomeGroup> groups() => [for (final r in _db.db.select('SELECT * FROM home_groups ORDER BY sort_order, name')) HomeGroup.fromRow(r)];

  HomeGroup saveGroup({String? id, required String name, required List<String> entities}) {
    final gid = id ?? _uuid.v4();
    final order = id == null ? (_db.db.select('SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM home_groups').first['n'] as int) : null;
    _db.db.execute(
      'INSERT INTO home_groups (id, name, entities, sort_order, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET name = excluded.name, entities = excluded.entities, updated_at = excluded.updated_at',
      [gid, name, jsonEncode(entities), order ?? 0, _now, _now],
    );
    _db.notifyChanged('home_groups');
    return groups().firstWhere((g) => g.id == gid);
  }

  void removeGroup(String id) {
    _db.db.execute('DELETE FROM home_groups WHERE id = ?', [id]);
    _db.notifyChanged('home_groups');
  }

  // ---- scenes -----------------------------------------------------------

  List<Scene> scenes() => [for (final r in _db.db.select('SELECT * FROM scenes ORDER BY sort_order, name')) Scene.fromRow(r)];

  Scene? scene(String id) {
    final r = _db.db.select('SELECT * FROM scenes WHERE id = ?', [id]);
    return r.isEmpty ? null : Scene.fromRow(r.first);
  }

  void saveScene(Scene s) {
    _db.db.execute(
      'INSERT INTO scenes (id, name, icon, steps, confirm, enabled, schedule, sort_order, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET name = excluded.name, icon = excluded.icon, steps = excluded.steps, confirm = excluded.confirm, '
      'enabled = excluded.enabled, schedule = excluded.schedule, sort_order = excluded.sort_order, updated_at = excluded.updated_at',
      [s.id, s.name, s.icon, s.stepsJson, s.confirm ? 1 : 0, s.enabled ? 1 : 0, s.schedule, s.sortOrder, _now, _now],
    );
    _db.notifyChanged('scenes');
  }

  Scene newScene(String name) {
    final order = _db.db.select('SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM scenes').first['n'] as int;
    final s = Scene(id: _uuid.v4(), name: name, icon: 'scene', sortOrder: order);
    saveScene(s);
    return s;
  }

  void removeScene(String id) {
    _db.db.execute('DELETE FROM scenes WHERE id = ?', [id]);
    _db.notifyChanged('scenes');
  }

  /// Adds the default scenes once (fixed ids: the same rows on every device).
  void ensureDefaultScenes() {
    final have = int.tryParse(_shared.get(_scenesKey) ?? '') ?? 0;
    if (have >= defaultScenesVersion) return;
    for (final s in Scene.defaults()) {
      final exists = _db.db.select('SELECT 1 FROM scenes WHERE id = ?', [s.id]).isNotEmpty;
      if (!exists) saveScene(s);
    }
    _shared.set(_scenesKey, '$defaultScenesVersion');
  }
}
