// HospitalRepository on Supabase (issues #16, #42). Reads = the five tables
// under RLS; writes = only the two RPCs (docs/PLAN.md §5.3); Realtime ticks
// trigger a refetch, and a reconnect does a full refetch because Realtime
// does not replay missed events (PLAN §5.4).

import 'dart:async';

import '../../domain/failures.dart';
import '../../domain/models.dart';
import '../hospital_repository.dart';
import 'hospital_backend.dart';
import 'hospital_rows.dart';
import 'supabase_errors.dart';

class SupabaseHospitalRepository implements HospitalRepository {
  SupabaseHospitalRepository(
    this._backend, {
    DateTime Function()? clock,
    this.realtimeDebounce = const Duration(milliseconds: 250),
    this.rpcTimeoutAfter = rpcTimeout,
  }) : _clock = clock ?? DateTime.now {
    _current = _empty();
    _subs.add(_backend.changes.listen((_) => _scheduleRefresh()));
    _subs.add(_backend.connection.listen(_onConnection));
  }

  final HospitalBackend _backend;
  final DateTime Function() _clock;
  final Duration realtimeDebounce;
  final Duration rpcTimeoutAfter;

  final _changes = StreamController<HospitalSnapshot>.broadcast();
  final _online = StreamController<bool>.broadcast();
  final List<StreamSubscription<Object?>> _subs = [];

  late HospitalSnapshot _current;

  /// Event ids written by this device: never shown as "someone else's".
  final Set<String> _own = {};
  bool _loaded = false;
  bool _active = false;
  bool _channelUp = true;
  Timer? _debounce;
  Future<void>? _inFlight;

  HospitalSnapshot _empty() => HospitalSnapshot(
    departments: const [],
    staff: const [],
    patients: const [],
    events: const [],
    syncedAt: _clock(),
  );

  /// Realtime channel state while signed in (true = live).
  Stream<bool> get connection => _online.stream;

  @override
  HospitalSnapshot get current => _current;

  @override
  Stream<HospitalSnapshot> watch() async* {
    yield _current;
    yield* _changes.stream;
  }

  void _emit(HospitalSnapshot s) {
    _current = s;
    if (!_changes.isClosed) _changes.add(s);
  }

  // ------------------------------------------------------------------ reads

  @override
  Future<void> refresh() =>
      _inFlight ??= _load().whenComplete(() => _inFlight = null);

  Future<void> _load() async {
    final HospitalRows rows;
    try {
      rows = await _backend.fetchAll().timeout(fetchTimeout);
    } catch (e) {
      throw failureFromError(e);
    }
    final previous = {for (final e in _current.events) e.id};
    var lastRemote = _current.lastRemoteEvent;
    final next = snapshotFromRows(rows, syncedAt: _clock());
    if (_loaded) {
      for (final e in next.events) {
        // Newest first: the first unseen event by someone else wins.
        if (!previous.contains(e.id) && !_own.contains(e.id)) {
          lastRemote = e;
          break;
        }
      }
    }
    _loaded = true;
    if (!_active) {
      _active = true;
      _backend.subscribe();
    }
    _emit(
      HospitalSnapshot(
        departments: next.departments,
        staff: next.staff,
        patients: next.patients,
        events: next.events,
        syncedAt: next.syncedAt,
        lastRemoteEvent: lastRemote,
      ),
    );
  }

  void _scheduleRefresh() {
    if (!_active) return;
    _debounce?.cancel();
    _debounce = Timer(realtimeDebounce, () => unawaited(_quietRefresh()));
  }

  /// Refetch that starts after this call (an older in-flight fetch may
  /// predate our write), swallowing failures.
  Future<void> _quietRefresh() async {
    try {
      final older = _inFlight;
      if (older != null) await older.catchError((Object _) {});
      await refresh();
    } on WlFailure {
      // Next tick or reconnect tries again; the screen keeps the last data.
    }
  }

  void _onConnection(bool up) {
    if (!_active) return;
    final wasDown = !_channelUp;
    _channelUp = up;
    if (!_online.isClosed) _online.add(up);
    if (up && wasDown) unawaited(_quietRefresh());
  }

  /// Sign-out: stop Realtime and forget everything (RLS data of that user).
  Future<void> clear() async {
    _debounce?.cancel();
    _active = false;
    _loaded = false;
    _channelUp = true;
    _own.clear();
    await _backend.unsubscribe();
    _emit(_empty());
  }

  @override
  Future<Patient?> findByCode(String code) async {
    Patient? lookup() {
      for (final p in _current.patients) {
        if (p.code == code) return p;
      }
      return null;
    }

    final hit = lookup();
    if (hit != null) return hit;
    // Admitted after our last fetch? Read again (reads only: scan never writes).
    try {
      await refresh();
    } on WlFailure {
      return null;
    }
    return lookup();
  }

  // ----------------------------------------------------------------- writes

  Future<Row> _call(String fn, Map<String, dynamic> params, String requestId) {
    return _backend
        .rpc(fn, params)
        .timeout(rpcTimeoutAfter)
        .catchError(
          (Object e) => throw failureFromError(e, requestId: requestId),
          test: (e) => !_isConflict(e),
        );
  }

  static bool _isConflict(Object e) => conflictDetail(e) != null;

  /// Admin: RPC `set_staff_role(p_user_id, p_role)` (migration 0005).
  /// Throws a WlFailure (PT403 not an admin, PT422 own role, PT404 unknown).
  /// Saving the same role again is a no-op on the server, so a retry after
  /// a timeout is safe. The new role arrives with the refetch here and via
  /// Realtime on everyone else's phone.
  Future<void> setStaffRole(String staffId, UserRole role) async {
    try {
      await _backend
          .rpc('set_staff_role', {'p_user_id': staffId, 'p_role': role.name})
          .timeout(rpcTimeoutAfter);
    } catch (e) {
      throw failureFromError(e);
    }
    await _quietRefresh();
  }

  @override
  Future<LocationEvent> transferPatient({
    required String patientId,
    required String to,
    required int expectedVersion,
    required String requestId,
    required StaffMember by,
    String? identifiedBy,
  }) async {
    final Row row;
    try {
      row = await _call('transfer_patient', {
        'p_patient_id': patientId,
        'p_to': to,
        'p_expected_version': expectedVersion,
        'p_request_id': requestId,
        'p_identified_by': identifiedBy,
      }, requestId);
    } catch (e) {
      if (_isConflict(e)) throw await _conflict(patientId);
      rethrow;
    }
    final evt = locationEventFromRow(row, {by.id: by});
    _own.add(evt.id);
    await _quietRefresh();
    return evt;
  }

  @override
  Future<StatusEvent> setPatientStatus({
    required String patientId,
    required PatientStatus status,
    required int expectedVersion,
    required String requestId,
    required StaffMember by,
    String? reason,
  }) async {
    final Row row;
    try {
      row = await _call('set_patient_status', {
        'p_patient_id': patientId,
        'p_status': status.dbName,
        'p_expected_version': expectedVersion,
        'p_request_id': requestId,
        'p_reason': reason,
      }, requestId);
    } catch (e) {
      if (_isConflict(e)) throw await _conflict(patientId);
      rethrow;
    }
    final evt = statusEventFromRow(row, {by.id: by});
    _own.add(evt.id);
    await _quietRefresh();
    return evt;
  }

  /// PT409: refetch, then describe the change that beat us (who, when,
  /// from → to) for the conflict screen. Never retries.
  Future<ConflictFailure> _conflict(String patientId) async {
    await _quietRefresh();
    HistoryEvent? last;
    for (final e in _current.events) {
      if (e.patientId == patientId) {
        last = e;
        break;
      }
    }
    if (last == null) return const ConflictFailure();
    String? name(String? code) =>
        code == null ? null : (_current.department(code)?.name ?? code);
    final role = switch (last.byRole) {
      UserRole.nurse => 'Nurse',
      UserRole.doctor => 'Doctor',
      UserRole.admin => 'Admin',
    };
    return switch (last) {
      LocationEvent(:final from, :final to) => ConflictFailure(
        byName: last.byName,
        byRoleLabel: role,
        at: last.at,
        from: name(from),
        to: name(to),
      ),
      StatusEvent() => ConflictFailure(
        byName: last.byName,
        byRoleLabel: role,
        at: last.at,
      ),
    };
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _backend.dispose();
    _changes.close();
    _online.close();
  }
}
