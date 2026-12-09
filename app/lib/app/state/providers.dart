// App-wide state. Screens read the hospital through these providers only, so
// swapping the demo repository for Supabase (issue #16) touches nothing else.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/wl/wl.dart';
import '../../data/auth/auth_gateway.dart';
import '../../data/demo/demo_hospital_repository.dart';
import '../../data/demo/demo_seed.dart';
import '../../data/hospital_repository.dart';
import '../../data/supabase/supabase_hospital_repository.dart';
import '../../domain/failures.dart';
import '../../domain/models.dart';

/// Overridden in main() (and in tests) with a ready repository.
final hospitalRepositoryProvider = Provider<HospitalRepository>(
  (ref) => throw UnimplementedError('Override hospitalRepositoryProvider'),
);

/// The demo repository, when the app runs on demo data (demo controls).
final demoRepositoryProvider = Provider<DemoHospitalRepository?>((ref) {
  final repo = ref.watch(hospitalRepositoryProvider);
  return repo is DemoHospitalRepository ? repo : null;
});

/// Current hospital snapshot; updates on every change.
final hospitalProvider = NotifierProvider<HospitalController, HospitalSnapshot>(
  HospitalController.new,
);

class HospitalController extends Notifier<HospitalSnapshot> {
  StreamSubscription<HospitalSnapshot>? _sub;

  @override
  HospitalSnapshot build() {
    final repo = ref.watch(hospitalRepositoryProvider);
    _sub?.cancel();
    _sub = repo.watch().listen((s) => state = s);
    ref.onDispose(() => _sub?.cancel());
    return repo.current;
  }
}

final patientProvider = Provider.family<Patient?, String>(
  (ref, id) => ref.watch(hospitalProvider.select((s) => s.patient(id))),
);

final patientHistoryProvider = Provider.family<List<HistoryEvent>, String>(
  (ref, id) => ref.watch(hospitalProvider).historyFor(id),
);

// ---------------------------------------------------------------- session

final sessionProvider = NotifierProvider<SessionController, StaffMember?>(
  SessionController.new,
);

/// Supabase Auth in a real build (main.dart); null = demo accounts.
final authGatewayProvider = Provider<AuthGateway?>((ref) => null);

class SessionController extends Notifier<StaffMember?> {
  @override
  StaffMember? build() {
    final auth = ref.watch(authGatewayProvider);
    if (auth != null) {
      // Session ended elsewhere (expired, revoked): back to the login screen.
      final sub = auth.userChanges.listen((u) {
        if (u == null && state != null) unawaited(_forget());
      });
      ref.onDispose(sub.cancel);
      // Our own profile changed on the server (an admin, via Realtime).
      ref.listen(
        hospitalProvider.select((s) => s.staff),
        (_, staff) => _followProfile(staff),
      );
      final restored = auth.currentUser;
      if (restored != null) {
        unawaited(Future.microtask(() => _restore(restored)));
      }
    }
    return null;
  }

  /// Supabase: GoTrue sign-in, then the staff row from `profiles`.
  /// Demo: fictional accounts from the sample data, password
  /// [DemoSeed.demoPassword]. Returns false for wrong credentials; throws
  /// without a connection.
  Future<bool> signIn(String email, String password) async {
    final auth = ref.read(authGatewayProvider);
    if (auth != null) {
      final user = await auth.signIn(email, password);
      if (user == null) return false;
      final member = await _resolve(user);
      if (member == null) {
        // Auth account without a staff profile: not a Wardline user.
        await auth.signOut();
        return false;
      }
      state = member;
      return true;
    }
    final online =
        ref.read(connectivityProvider).state != WlConnectionState.offline;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!online) throw StateError('offline');
    final staff = ref.read(hospitalProvider).staff;
    for (final s in staff) {
      if (s.email == email.trim().toLowerCase() &&
          password == DemoSeed.demoPassword) {
        state = s;
        return true;
      }
    }
    return false;
  }

  /// Loads the hospital (RLS lets us read only now) and finds our profile.
  Future<StaffMember?> _resolve(AuthUser user) async {
    final repo = ref.read(hospitalRepositoryProvider);
    await repo.refresh();
    for (final s in repo.current.staff) {
      if (s.id == user.id) {
        return StaffMember(
          id: s.id,
          name: s.name,
          role: s.role,
          email: user.email,
          homeDepartment: s.homeDepartment,
          shiftLabel: s.shiftLabel,
        );
      }
    }
    return null;
  }

  Future<void> _restore(AuthUser user) async {
    try {
      final member = await _resolve(user);
      if (member != null) state = member;
    } on WlFailure {
      // Offline on start with nothing cached on this phone: stay on the
      // login screen until there is a connection. With a cache, _resolve
      // already succeeded from it (read only, offline banner).
    }
  }

  /// A new role means new permissions: sign out, as the design says ("Applies
  /// immediately and signs the person out"). The server already ended the
  /// session (set_staff_role); this makes the phone notice now, not at the
  /// next token refresh. Name or shift edits are just picked up.
  void _followProfile(List<StaffMember> staff) {
    final me = state;
    if (me == null || staff.isEmpty) return;
    StaffMember? row;
    for (final s in staff) {
      if (s.id == me.id) row = s;
    }
    if (row == null || row.role != me.role) {
      unawaited(signOut());
      return;
    }
    if (row.name != me.name ||
        row.homeDepartment != me.homeDepartment ||
        row.shiftLabel != me.shiftLabel) {
      state = StaffMember(
        id: me.id,
        name: row.name,
        role: me.role,
        email: me.email,
        homeDepartment: row.homeDepartment,
        shiftLabel: row.shiftLabel,
      );
    }
  }

  /// Demo only: switch role without typing (Profile › Demo).
  void signInAs(StaffMember member) => state = member;

  Future<void> signOut() async {
    state = null;
    await ref.read(authGatewayProvider)?.signOut();
    await _forget();
  }

  Future<void> _forget() async {
    state = null;
    final repo = ref.read(hospitalRepositoryProvider);
    if (repo is SupabaseHospitalRepository) await repo.clear();
  }
}

// ----------------------------------------------------------- connectivity

class ConnectivityStatus {
  const ConnectivityStatus({
    required this.state,
    required this.syncedAt,
    this.backOnlineAt,
  });

  final WlConnectionState state;
  final DateTime syncedAt;

  /// Set for ~3s after reconnecting ("Back online · synced 10:47").
  final DateTime? backOnlineAt;

  bool get online => state != WlConnectionState.offline;
}

final connectivityProvider =
    NotifierProvider<ConnectivityController, ConnectivityStatus>(
      ConnectivityController.new,
    );

class ConnectivityController extends Notifier<ConnectivityStatus> {
  Timer? _clearBackOnline;

  @override
  ConnectivityStatus build() {
    ref.onDispose(() => _clearBackOnline?.cancel());
    final repo = ref.watch(hospitalRepositoryProvider);
    if (repo is SupabaseHospitalRepository) {
      final sub = repo.connection.listen(_onChannel);
      ref.onDispose(sub.cancel);
    }
    ref.listen(hospitalProvider, (_, s) {
      if (state.online) {
        state = ConnectivityStatus(
          state: state.state,
          syncedAt: s.syncedAt,
          backOnlineAt: state.backOnlineAt,
        );
      }
    });
    return ConnectivityStatus(
      state: repo is SupabaseHospitalRepository && repo.servingCache
          ? WlConnectionState.offline
          : WlConnectionState.live,
      syncedAt: ref.read(hospitalProvider).syncedAt,
    );
  }

  /// Supabase: the Realtime channel dropped or came back. The repository
  /// refetches everything on its own after a reconnect.
  void _onChannel(bool up) {
    if (!up) {
      if (state.online) {
        state = ConnectivityStatus(
          state: WlConnectionState.offline,
          // The data on screen: last fetch, or the offline cache's sync time.
          syncedAt: ref.read(hospitalRepositoryProvider).current.syncedAt,
        );
      }
      return;
    }
    if (state.online) return;
    state = ConnectivityStatus(
      state: WlConnectionState.live,
      syncedAt: ref.read(hospitalRepositoryProvider).current.syncedAt,
      backOnlineAt: DateTime.now(),
    );
    _clearBackOnline?.cancel();
    _clearBackOnline = Timer(const Duration(seconds: 3), () {
      state = ConnectivityStatus(state: state.state, syncedAt: state.syncedAt);
    });
  }

  /// Demo toggle (Profile › Demo, admin Demo mode). A real build follows the
  /// Realtime channel instead ([_onChannel]).
  Future<void> setOnline(bool online) async {
    final demo = ref.read(demoRepositoryProvider);
    if (!online) {
      demo?.setOnline(false);
      state = ConnectivityStatus(
        state: WlConnectionState.offline,
        syncedAt: state.syncedAt,
      );
      return;
    }
    state = ConnectivityStatus(
      state: WlConnectionState.reconnecting,
      syncedAt: state.syncedAt,
    );
    await Future<void>.delayed(const Duration(milliseconds: 800));
    demo?.setOnline(true);
    await ref.read(hospitalRepositoryProvider).refresh();
    final now = DateTime.now();
    state = ConnectivityStatus(
      state: WlConnectionState.live,
      syncedAt: ref.read(hospitalProvider).syncedAt,
      backOnlineAt: now,
    );
    _clearBackOnline?.cancel();
    _clearBackOnline = Timer(const Duration(seconds: 3), () {
      state = ConnectivityStatus(state: state.state, syncedAt: state.syncedAt);
    });
  }
}

// --------------------------------------------------------------- settings

class AppSettings {
  const AppSettings({
    this.reduceMotion = false,
    this.notifyArrivals = true,
    this.notifyStatus = true,
    this.notifyDischarges = true,
    this.haptics = true,
  });

  final bool reduceMotion;
  final bool notifyArrivals;
  final bool notifyStatus;
  final bool notifyDischarges;
  final bool haptics;

  AppSettings copyWith({
    bool? reduceMotion,
    bool? notifyArrivals,
    bool? notifyStatus,
    bool? notifyDischarges,
    bool? haptics,
  }) => AppSettings(
    reduceMotion: reduceMotion ?? this.reduceMotion,
    notifyArrivals: notifyArrivals ?? this.notifyArrivals,
    notifyStatus: notifyStatus ?? this.notifyStatus,
    notifyDischarges: notifyDischarges ?? this.notifyDischarges,
    haptics: haptics ?? this.haptics,
  );
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);

class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => const AppSettings();

  void update(AppSettings Function(AppSettings) change) =>
      state = change(state);
}

/// Builds the demo repository from the bundled sample data.
DemoHospitalRepository buildDemoRepository(
  String sampleJson, {
  DateTime? now,
}) => DemoHospitalRepository(
  DemoSeed.fromJson(sampleJson, now: now ?? DateTime.now()),
);
