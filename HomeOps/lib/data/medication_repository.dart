import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import 'database.dart';

/// Times of day a medicine is taken. HomeOps only records what the user
/// logs: there are no reminders and no advice.
enum DoseSlot {
  morning('Morning'),
  night('Night');

  const DoseSlot(this.label);
  final String label;

  static DoseSlot? tryParse(String? v) => DoseSlot.values.where((e) => e.name == v).firstOrNull;
}

@immutable
class Medication {
  const Medication({
    required this.id,
    required this.name,
    this.dose = '',
    this.slots = const [DoseSlot.morning],
    this.sortOrder = 0,
    this.active = true,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;

  /// Free text such as "1 tablet".
  final String dose;
  final List<DoseSlot> slots;
  final int sortOrder;

  /// Inactive medicines keep their history but leave today's list.
  final bool active;
  final DateTime createdAt;
  final DateTime updatedAt;

  String get title => dose.trim().isEmpty ? name : '$name · ${dose.trim()}';

  Medication copyWith({String? name, String? dose, List<DoseSlot>? slots, int? sortOrder, bool? active}) => Medication(
        id: id,
        name: name ?? this.name,
        dose: dose ?? this.dose,
        slots: slots ?? this.slots,
        sortOrder: sortOrder ?? this.sortOrder,
        active: active ?? this.active,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'name': name,
        'dose': dose,
        'slots': jsonEncode([for (final s in slots) s.name]),
        'sort_order': sortOrder,
        'active': active ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory Medication.fromRow(Map<String, Object?> r) {
    List<DoseSlot> slots;
    try {
      slots = [for (final s in jsonDecode((r['slots'] as String?) ?? '[]') as List) ?DoseSlot.tryParse('$s')];
    } catch (_) {
      slots = const [];
    }
    return Medication(
      id: r['id']! as String,
      name: r['name']! as String,
      dose: (r['dose'] as String?) ?? '',
      slots: slots,
      sortOrder: (r['sort_order'] as int?) ?? 0,
      active: (r['active'] as int? ?? 1) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at']! as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at']! as int),
    );
  }
}

/// One logged dose.
@immutable
class DoseEntry {
  const DoseEntry({required this.medicationId, required this.day, required this.slot, required this.takenAt});

  final String medicationId;

  /// Local calendar day, `yyyy-MM-dd`.
  final String day;
  final DoseSlot slot;
  final DateTime takenAt;

  String get id => entryId(medicationId, day, slot);

  static String entryId(String medicationId, String day, DoseSlot slot) => '$medicationId:$day:${slot.name}';
}

/// Medicines and the intake log (device database; synced end-to-end
/// encrypted when Google sync is on).
class MedicationRepository {
  MedicationRepository(this._db);
  final AppDatabase _db;
  static const _uuid = Uuid();
  static final DateFormat _dayFormat = DateFormat('yyyy-MM-dd');

  static String dayOf(DateTime t) => _dayFormat.format(t);

  List<Medication> all({bool includeInactive = true}) => _db.db
      .select('SELECT * FROM medications ${includeInactive ? '' : 'WHERE active = 1 '}ORDER BY sort_order, name COLLATE NOCASE')
      .map((r) => Medication.fromRow(Map<String, Object?>.from(r)))
      .toList();

  Medication? get(String id) {
    final rows = _db.db.select('SELECT * FROM medications WHERE id = ?', [id]);
    return rows.isEmpty ? null : Medication.fromRow(Map<String, Object?>.from(rows.first));
  }

  Medication create({required String name, String dose = '', required List<DoseSlot> slots}) {
    final now = DateTime.now();
    final order = _db.db.select('SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM medications').first['n'] as int;
    final m = Medication(
      id: _uuid.v4(),
      name: name.trim(),
      dose: dose.trim(),
      slots: slots,
      sortOrder: order,
      createdAt: now,
      updatedAt: now,
    );
    upsert(m);
    return m;
  }

  void upsert(Medication m) {
    final row = m.toRow();
    final cols = row.keys.toList();
    _db.db.execute(
      'INSERT INTO medications (${cols.join(', ')}) VALUES (${List.filled(cols.length, '?').join(', ')}) '
      'ON CONFLICT(id) DO UPDATE SET ${cols.where((c) => c != 'id').map((c) => '$c = excluded.$c').join(', ')}',
      row.values.toList(),
    );
    _db.notifyChanged('medications');
  }

  /// Removes a medicine and its log.
  void delete(String id) {
    _db.transaction(() {
      _db.db.execute('DELETE FROM medication_log WHERE medication_id = ?', [id]);
      _db.db.execute('DELETE FROM medications WHERE id = ?', [id]);
    });
    _db.notifyChanged('medications');
    _db.notifyChanged('medication_log');
  }

  // ---- log -------------------------------------------------------------

  void logDose(String medicationId, DoseSlot slot, {DateTime? at, String? day}) {
    final t = at ?? DateTime.now();
    final d = day ?? dayOf(t);
    _db.db.execute(
      'INSERT OR REPLACE INTO medication_log (id, medication_id, day, slot, taken_at) VALUES (?, ?, ?, ?, ?)',
      [DoseEntry.entryId(medicationId, d, slot), medicationId, d, slot.name, t.millisecondsSinceEpoch],
    );
    _db.notifyChanged('medication_log');
  }

  void unlogDose(String medicationId, DoseSlot slot, String day) {
    _db.db.execute('DELETE FROM medication_log WHERE id = ?', [DoseEntry.entryId(medicationId, day, slot)]);
    _db.notifyChanged('medication_log');
  }

  /// Entries from [fromDay] to [toDay] (inclusive, `yyyy-MM-dd`).
  List<DoseEntry> entries({required String fromDay, required String toDay}) => _db.db
      .select('SELECT * FROM medication_log WHERE day >= ? AND day <= ? ORDER BY day, slot', [fromDay, toDay])
      .map((r) => DoseEntry(
            medicationId: r['medication_id'] as String,
            day: r['day'] as String,
            slot: DoseSlot.tryParse(r['slot'] as String?) ?? DoseSlot.morning,
            takenAt: DateTime.fromMillisecondsSinceEpoch(r['taken_at'] as int),
          ))
      .toList();

  /// Today's entries keyed by [DoseEntry.id].
  Map<String, DoseEntry> day(String day) => {for (final e in entries(fromDay: day, toDay: day)) e.id: e};
}
