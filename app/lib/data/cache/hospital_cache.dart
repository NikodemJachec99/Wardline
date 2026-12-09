// Offline read cache (issue #48, docs/PLAN.md §2 req. 29, §6.1): the last
// rows the server sent, with the time of that sync. Read-only: nothing is
// ever queued here (the explicit outbox is #67, behind a flag).

import '../supabase/hospital_rows.dart';

/// Rows from the last successful fetch and when it happened.
class CachedHospital {
  const CachedHospital({required this.rows, required this.syncedAt});

  final HospitalRows rows;
  final DateTime syncedAt;
}

abstract interface class HospitalCache {
  /// Null when nothing was cached on this device yet.
  Future<CachedHospital?> load();

  /// Replaces the whole cache with one consistent snapshot.
  Future<void> save(HospitalRows rows, DateTime syncedAt);

  /// Sign-out: the next person on this phone starts from nothing.
  Future<void> clear();
}
