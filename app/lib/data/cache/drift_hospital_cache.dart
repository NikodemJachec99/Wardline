// HospitalCache on Drift (SQLite). One table per server table; each row keeps
// the server JSON as is, so the mapping to the domain stays in one place
// (hospital_rows.dart) and a new column never needs a cache migration.
//
// Regenerate after changing tables:
//   dart run build_runner build

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../supabase/hospital_rows.dart';
import 'hospital_cache.dart';

part 'drift_hospital_cache.g.dart';

/// Departments (`locations`).
class CachedLocations extends Table {
  TextColumn get id => text()();
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Staff (`profiles`).
class CachedProfiles extends Table {
  TextColumn get id => text()();
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class CachedPatients extends Table {
  TextColumn get id => text()();
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// `location_history` and `status_history`, newest first by [position].
class CachedLocationHistory extends Table {
  TextColumn get eventId => text()();
  IntColumn get position => integer()();
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {eventId};
}

class CachedStatusHistory extends Table {
  TextColumn get eventId => text()();
  IntColumn get position => integer()();
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {eventId};
}

/// One row: when the cached snapshot came from the server.
class SyncMeta extends Table {
  IntColumn get id => integer()();
  DateTimeColumn get syncedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(
  tables: [
    CachedLocations,
    CachedProfiles,
    CachedPatients,
    CachedLocationHistory,
    CachedStatusHistory,
    SyncMeta,
  ],
)
class DriftHospitalCache extends _$DriftHospitalCache implements HospitalCache {
  DriftHospitalCache(super.e);

  /// The app's on-device database (`wardline_cache.sqlite`).
  factory DriftHospitalCache.onDevice() =>
      DriftHospitalCache(driftDatabase(name: 'wardline_cache'));

  @override
  int get schemaVersion => 1;

  @override
  Future<CachedHospital?> load() async {
    final meta = await (select(
      syncMeta,
    )..where((m) => m.id.equals(1))).getSingleOrNull();
    if (meta == null) return null;
    List<Row> decode(Iterable<String> json) => [
      for (final j in json) jsonDecode(j) as Row,
    ];
    final lhist = await (select(
      cachedLocationHistory,
    )..orderBy([(t) => OrderingTerm.asc(t.position)])).get();
    final shist = await (select(
      cachedStatusHistory,
    )..orderBy([(t) => OrderingTerm.asc(t.position)])).get();
    return CachedHospital(
      syncedAt: meta.syncedAt,
      rows: HospitalRows(
        locations: decode(
          (await select(cachedLocations).get()).map((r) => r.json),
        ),
        profiles: decode(
          (await select(cachedProfiles).get()).map((r) => r.json),
        ),
        patients: decode(
          (await select(cachedPatients).get()).map((r) => r.json),
        ),
        locationHistory: decode(lhist.map((r) => r.json)),
        statusHistory: decode(shist.map((r) => r.json)),
      ),
    );
  }

  @override
  Future<void> save(HospitalRows rows, DateTime syncedAt) {
    return transaction(() async {
      await _deleteAll();
      await batch((b) {
        b.insertAll(cachedLocations, [
          for (final r in rows.locations)
            CachedLocationsCompanion.insert(
              id: '${r['id']}',
              json: jsonEncode(r),
            ),
        ]);
        b.insertAll(cachedProfiles, [
          for (final r in rows.profiles)
            CachedProfilesCompanion.insert(
              id: '${r['id']}',
              json: jsonEncode(r),
            ),
        ]);
        b.insertAll(cachedPatients, [
          for (final r in rows.patients)
            CachedPatientsCompanion.insert(
              id: '${r['id']}',
              json: jsonEncode(r),
            ),
        ]);
        b.insertAll(cachedLocationHistory, [
          for (final (i, r) in rows.locationHistory.indexed)
            CachedLocationHistoryCompanion.insert(
              eventId: '${r['event_id']}',
              position: i,
              json: jsonEncode(r),
            ),
        ]);
        b.insertAll(cachedStatusHistory, [
          for (final (i, r) in rows.statusHistory.indexed)
            CachedStatusHistoryCompanion.insert(
              eventId: '${r['event_id']}',
              position: i,
              json: jsonEncode(r),
            ),
        ]);
        b.insert(
          syncMeta,
          SyncMetaCompanion.insert(id: const Value(1), syncedAt: syncedAt),
        );
      });
    });
  }

  @override
  Future<void> clear() => transaction(_deleteAll);

  Future<void> _deleteAll() async {
    for (final t in allTables) {
      await delete(t).go();
    }
  }
}
