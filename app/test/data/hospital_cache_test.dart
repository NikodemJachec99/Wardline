// Offline cache (#48): the Drift tables round-trip the server rows, and the
// repository falls back to them without a connection (read only).

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardline/data/cache/drift_hospital_cache.dart';
import 'package:wardline/data/cache/hospital_cache.dart';
import 'package:wardline/data/supabase/hospital_rows.dart';
import 'package:wardline/data/supabase/supabase_hospital_repository.dart';
import 'package:wardline/domain/failures.dart';

import 'supabase_repository_test.dart' show FakeBackend;

/// In-memory HospitalCache, for repository tests.
class MemoryCache implements HospitalCache {
  CachedHospital? stored;
  int saves = 0;

  @override
  Future<CachedHospital?> load() async => stored;

  @override
  Future<void> save(HospitalRows rows, DateTime syncedAt) async {
    saves++;
    stored = CachedHospital(rows: rows, syncedAt: syncedAt);
  }

  @override
  Future<void> clear() async => stored = null;
}

void main() {
  group('DriftHospitalCache', () {
    late DriftHospitalCache db;
    setUp(() => db = DriftHospitalCache(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('empty device → null', () async {
      expect(await db.load(), isNull);
    });

    test('save → load gives the same rows, history order kept', () async {
      final rows = await FakeBackend().fetchAll();
      final at = DateTime.utc(2026, 12, 9, 10, 42);
      await db.save(rows, at);
      final got = (await db.load())!;
      expect(got.syncedAt.toUtc(), at);
      expect(got.rows.locations, rows.locations);
      expect(got.rows.profiles, rows.profiles);
      expect(got.rows.patients, rows.patients);
      expect(got.rows.locationHistory, rows.locationHistory);
      expect(got.rows.statusHistory, rows.statusHistory);
    });

    test('a new save replaces the old snapshot; clear empties it', () async {
      final backend = FakeBackend();
      await db.save(await backend.fetchAll(), DateTime.utc(2026, 12, 9));
      backend.otherNurseMoves('e2', 'CAR', '2026-12-07T09:00:00Z');
      await db.save(await backend.fetchAll(), DateTime.utc(2026, 12, 10));
      final got = (await db.load())!;
      expect(got.syncedAt.toUtc(), DateTime.utc(2026, 12, 10));
      expect(got.rows.locationHistory.map((r) => r['event_id']), ['e2', 'e1']);
      expect(got.rows.patients.single['current_location'], 'CAR');
      await db.clear();
      expect(await db.load(), isNull);
    });
  });

  group('repository + cache', () {
    late FakeBackend backend;
    late MemoryCache cache;
    late SupabaseHospitalRepository repo;

    setUp(() {
      backend = FakeBackend();
      cache = MemoryCache();
      repo = SupabaseHospitalRepository(
        backend,
        cache: cache,
        realtimeDebounce: Duration.zero,
        clock: () => DateTime.utc(2026, 12, 9, 10, 42),
      );
    });

    test('every fetch is written to the cache', () async {
      await repo.refresh();
      await pumpEventQueue();
      expect(cache.saves, 1);
      expect(
        cache.stored!.rows.patients.single['patient_code'],
        'HPT-7K3M9QX2',
      );
      expect(repo.servingCache, isFalse);
    });

    test('offline start with a cache → cached data, marked offline', () async {
      cache.stored = CachedHospital(
        rows: await backend.fetchAll(),
        syncedAt: DateTime.utc(2026, 12, 8, 18),
      );
      backend.fetchError = const SocketException('no network');
      final online = <bool>[];
      final sub = repo.connection.listen(online.add);

      await repo.refresh(); // no throw: the cache answered
      await pumpEventQueue();

      expect(repo.current.patients.single.code, 'HPT-7K3M9QX2');
      expect(repo.current.syncedAt, DateTime.utc(2026, 12, 8, 18));
      expect(repo.servingCache, isTrue);
      expect(online, [false]);
      expect(backend.subscribed, isTrue, reason: 'reconnect triggers refetch');

      // Connection back: Realtime joins, full refetch, live again.
      backend.fetchError = null;
      backend.connectionCtrl.add(true);
      await pumpEventQueue();
      expect(repo.servingCache, isFalse);
      expect(repo.current.syncedAt, DateTime.utc(2026, 12, 9, 10, 42));
      expect(
        repo.current.lastRemoteEvent,
        isNull,
        reason: 'the first real fetch after the cache is not "news"',
      );
      expect(online.last, isTrue);
      await sub.cancel();
    });

    test(
      'offline start without a cache → OfflineFailure (connect first)',
      () async {
        backend.fetchError = const SocketException('no network');
        await expectLater(repo.refresh(), throwsA(isA<OfflineFailure>()));
        expect(repo.current.patients, isEmpty);
        expect(repo.servingCache, isFalse);
      },
    );

    test(
      'offline later (data in memory) keeps memory, no cache read',
      () async {
        await repo.refresh();
        cache.stored = null; // would make a cache read visible
        backend.fetchError = const SocketException('no network');
        await expectLater(repo.refresh(), throwsA(isA<OfflineFailure>()));
        expect(repo.current.patients, isNotEmpty);
      },
    );

    test('sign-out clears the cache', () async {
      await repo.refresh();
      await pumpEventQueue();
      await repo.clear();
      expect(cache.stored, isNull);
    });
  });
}
