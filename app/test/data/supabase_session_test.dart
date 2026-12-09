// SessionController on Supabase Auth (#17): sign-in loads the hospital and
// the staff profile; no profile = not a Wardline user; sign-out clears data.

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardline/app/state/providers.dart';
import 'package:wardline/data/auth/auth_gateway.dart';
import 'package:wardline/data/cache/hospital_cache.dart';
import 'package:wardline/data/supabase/supabase_hospital_repository.dart';
import 'package:wardline/domain/failures.dart';
import 'package:wardline/domain/models.dart';

import 'hospital_cache_test.dart' show MemoryCache;
import 'supabase_repository_test.dart' show FakeBackend, nurseId;

class FakeAuth implements AuthGateway {
  AuthUser? user;
  bool offline = false;
  int signOuts = 0;
  final ctrl = StreamController<AuthUser?>.broadcast();

  @override
  AuthUser? get currentUser => user;

  @override
  Future<AuthUser?> signIn(String email, String password) async {
    if (offline) throw const OfflineFailure();
    if (password != 'right') return null;
    return user = AuthUser(
      id: email.startsWith('ghost') ? 'no-profile' : nurseId,
      email: email,
    );
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    user = null;
  }

  @override
  Stream<AuthUser?> get userChanges => ctrl.stream;
}

void main() {
  late FakeBackend backend;
  late SupabaseHospitalRepository repo;
  late FakeAuth auth;
  late ProviderContainer c;

  setUp(() {
    backend = FakeBackend();
    repo = SupabaseHospitalRepository(backend);
    auth = FakeAuth();
    c = ProviderContainer(
      overrides: [
        hospitalRepositoryProvider.overrideWithValue(repo),
        authGatewayProvider.overrideWithValue(auth),
      ],
    );
    addTearDown(c.dispose);
  });

  test('sign-in loads data and the profile with the auth email', () async {
    final ok = await c
        .read(sessionProvider.notifier)
        .signIn('anna@wardline.test', 'right');
    expect(ok, isTrue);
    final me = c.read(sessionProvider)!;
    expect(me.name, 'Anna Nowak');
    expect(me.role, UserRole.nurse);
    expect(me.email, 'anna@wardline.test');
    expect(repo.current.patients, isNotEmpty);
    expect(c.read(demoRepositoryProvider), isNull);
  });

  test('wrong password → false, nothing fetched', () async {
    final ok = await c.read(sessionProvider.notifier).signIn('a@b.c', 'bad');
    expect(ok, isFalse);
    expect(backend.fetches, 0);
  });

  test('account without a profile is signed out again', () async {
    final ok = await c
        .read(sessionProvider.notifier)
        .signIn('ghost@wardline.test', 'right');
    expect(ok, isFalse);
    expect(auth.signOuts, 1);
    expect(c.read(sessionProvider), isNull);
  });

  test('offline sign-in throws (login shows "no connection")', () async {
    auth.offline = true;
    await expectLater(
      c.read(sessionProvider.notifier).signIn('a@b.c', 'right'),
      throwsA(isA<OfflineFailure>()),
    );
  });

  test('restores a saved session on start', () async {
    auth.user = const AuthUser(id: nurseId, email: 'anna@wardline.test');
    expect(c.read(sessionProvider), isNull);
    await pumpEventQueue();
    expect(c.read(sessionProvider)?.name, 'Anna Nowak');
  });

  test('sign-out clears session, data and Realtime', () async {
    await c.read(sessionProvider.notifier).signIn('a@wardline.test', 'right');
    await c.read(sessionProvider.notifier).signOut();
    expect(c.read(sessionProvider), isNull);
    expect(auth.signOuts, 1);
    expect(repo.current.patients, isEmpty);
    expect(backend.subscribed, isFalse);
  });

  test('an admin changed my role → signed out (new permissions)', () async {
    await c.read(sessionProvider.notifier).signIn('a@wardline.test', 'right');
    backend.nurseRole = 'doctor';
    await repo.refresh(); // what a Realtime tick on profiles does
    await pumpEventQueue();
    expect(c.read(sessionProvider), isNull);
    expect(auth.signOuts, 1);
  });

  test('my name changed → picked up, still signed in', () async {
    await c.read(sessionProvider.notifier).signIn('a@wardline.test', 'right');
    backend.nurseName = 'Anna Nowak-Lis';
    await repo.refresh();
    await pumpEventQueue();
    final me = c.read(sessionProvider)!;
    expect(me.name, 'Anna Nowak-Lis');
    expect(me.email, 'a@wardline.test');
    expect(auth.signOuts, 0);
  });

  test('offline start with a cache → signed in from the cache', () async {
    final cache = MemoryCache()
      ..stored = CachedHospital(
        rows: await backend.fetchAll(),
        syncedAt: DateTime.utc(2026, 12, 8, 18),
      );
    backend.fetchError = const SocketException('no network');
    final offlineRepo = SupabaseHospitalRepository(backend, cache: cache);
    auth.user = const AuthUser(id: nurseId, email: 'anna@wardline.test');
    final c2 = ProviderContainer(
      overrides: [
        hospitalRepositoryProvider.overrideWithValue(offlineRepo),
        authGatewayProvider.overrideWithValue(auth),
      ],
    );
    addTearDown(c2.dispose);
    c2.read(sessionProvider);
    await pumpEventQueue();
    expect(c2.read(sessionProvider)?.name, 'Anna Nowak');
    expect(c2.read(connectivityProvider).online, isFalse);
    expect(
      c2.read(connectivityProvider).syncedAt,
      DateTime.utc(2026, 12, 8, 18),
    );
  });

  test('offline start without a cache → stays on login', () async {
    backend.fetchError = const SocketException('no network');
    auth.user = const AuthUser(id: nurseId, email: 'anna@wardline.test');
    c.read(sessionProvider);
    await pumpEventQueue();
    expect(c.read(sessionProvider), isNull);
  });

  test('session ended elsewhere → back to login', () async {
    await c.read(sessionProvider.notifier).signIn('a@wardline.test', 'right');
    auth.ctrl.add(null);
    await pumpEventQueue();
    expect(c.read(sessionProvider), isNull);
  });
}
