// SupabaseHospitalRepository against a fake backend: mapping, RPC params,
// PT error mapping, conflict details, timeout, realtime refetch, remote events.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:wardline/data/hospital_repository.dart';
import 'package:wardline/data/supabase/hospital_backend.dart';
import 'package:wardline/data/supabase/hospital_rows.dart';
import 'package:wardline/data/supabase/supabase_errors.dart';
import 'package:wardline/data/supabase/supabase_hospital_repository.dart';
import 'package:wardline/domain/failures.dart';
import 'package:wardline/domain/models.dart';

const nurseId = '00000000-0000-4000-8000-000000000001';
const doctorId = '00000000-0000-4000-8000-000000000002';
const otherNurseId = '00000000-0000-4000-8000-000000000003';
const patientId = '10000000-0000-4000-8000-000000000001';

Row _loc(String id, String name, int floor) => {
  'id': id,
  'display_name': name,
  'short_name': null,
  'kind': id == 'ER' ? 'emergency' : 'ward',
  'floor': floor,
  'beds': 12,
  'map_x': 1,
  'map_y': 2.5,
  'map_w': 3,
  'map_h': 2,
};

Row _profile(String id, String name, String role) => {
  'id': id,
  'full_name': name,
  'role': role,
  'initials': 'XX',
  'home_location': 'ER',
  'shift_label': 'Day',
};

Row _move(String id, String? from, String to, String at, String by) => {
  'event_id': id,
  'patient_id': patientId,
  'from_location': from,
  'to_location': to,
  'created_at': at,
  'updated_by': by,
  'identified_by': 'NFC',
  'client_request_id': null,
};

class FakeBackend implements HospitalBackend {
  FakeBackend() {
    locationHistory = [
      _move('e1', null, 'ER', '2026-12-07T08:00:00Z', nurseId),
    ];
  }

  late List<Row> locationHistory;
  List<Row> statusHistory = [];
  String location = 'ER';
  String status = 'admitted';
  String nurseRole = 'nurse';
  String nurseName = 'Anna Nowak';
  int version = 1;
  int fetches = 0;
  final calls = <(String, Map<String, dynamic>)>[];
  Object? rpcError;
  Row? rpcResult;
  Duration rpcDelay = Duration.zero;
  bool subscribed = false;
  final changesCtrl = StreamController<void>.broadcast();
  final connectionCtrl = StreamController<bool>.broadcast();

  /// Set to make the next fetches fail (e.g. SocketException = offline).
  Object? fetchError;

  @override
  Future<HospitalRows> fetchAll() async {
    fetches++;
    if (fetchError != null) throw fetchError!;
    return HospitalRows(
      locations: [_loc('ER', 'Emergency', 0), _loc('CAR', 'Cardiology', 2)],
      profiles: [
        _profile(nurseId, nurseName, nurseRole),
        _profile(doctorId, 'Piotr Zając', 'doctor'),
        _profile(otherNurseId, 'Marek Kowal', 'nurse'),
      ],
      patients: [
        {
          'id': patientId,
          'patient_code': 'HPT-7K3M9QX2',
          'first_name': 'Jan',
          'last_name': 'Testowy',
          'age': 54,
          'condition': 'Chest pain',
          'admission_date': '2026-12-07T08:00:00Z',
          'current_location': location,
          'status': status,
          'last_updated': '2026-12-07T08:00:00Z',
          'location_updated_at': locationHistory.first['created_at'],
          'version': version,
        },
      ],
      locationHistory: [...locationHistory.reversed],
      statusHistory: statusHistory,
    );
  }

  @override
  Future<Row> rpc(String function, Map<String, dynamic> params) async {
    calls.add((function, params));
    if (rpcDelay > Duration.zero) await Future<void>.delayed(rpcDelay);
    if (rpcError != null) throw rpcError!;
    return rpcResult!;
  }

  @override
  Stream<void> get changes => changesCtrl.stream;
  @override
  Stream<bool> get connection => connectionCtrl.stream;
  @override
  void subscribe() => subscribed = true;
  @override
  Future<void> unsubscribe() async => subscribed = false;
  @override
  void dispose() {}

  /// Someone else moves the patient (server side).
  void otherNurseMoves(String id, String to, String at) {
    locationHistory.add(_move(id, location, to, at, otherNurseId));
    location = to;
    version++;
  }
}

const nurse = StaffMember(
  id: nurseId,
  name: 'Anna Nowak',
  role: UserRole.nurse,
);
const doctor = StaffMember(
  id: doctorId,
  name: 'Piotr Zając',
  role: UserRole.doctor,
);

void main() {
  late FakeBackend backend;
  late SupabaseHospitalRepository repo;

  setUp(() {
    backend = FakeBackend();
    repo = SupabaseHospitalRepository(
      backend,
      realtimeDebounce: Duration.zero,
      rpcTimeoutAfter: const Duration(milliseconds: 50),
    );
  });

  test('starts empty; refresh maps rows and subscribes to Realtime', () async {
    expect(repo.current.patients, isEmpty);
    expect(backend.subscribed, isFalse);
    await repo.refresh();
    final s = repo.current;
    expect(backend.subscribed, isTrue);
    expect(s.departments.map((d) => d.code), ['ER', 'CAR']);
    expect(s.departments.first.kind, DepartmentKind.emergency);
    expect(s.departments.first.map.y, 2.5);
    expect(s.staff.map((m) => m.role), [
      UserRole.nurse,
      UserRole.doctor,
      UserRole.nurse,
    ]);
    final p = s.patients.single;
    expect(p.code, 'HPT-7K3M9QX2');
    expect(p.location, 'ER');
    expect(p.locationBy, 'Anna Nowak');
    expect(p.status, PatientStatus.admitted);
    expect(p.version, 1);
    final e = s.events.single as LocationEvent;
    expect(e.isAdmission, isTrue);
    expect(e.byName, 'Anna Nowak');
    expect(s.lastRemoteEvent, isNull, reason: 'first load is not "news"');
  });

  test('statusSince comes from the newest status_history row', () async {
    backend.statusHistory = [
      {
        'event_id': 's1',
        'patient_id': patientId,
        'from_status': 'admitted',
        'to_status': 'in_treatment',
        'reason': null,
        'created_at': '2026-12-07T09:30:00Z',
        'changed_by': doctorId,
        'client_request_id': null,
      },
    ];
    backend.status = 'in_treatment';
    await repo.refresh();
    final p = repo.current.patients.single;
    expect(p.status, PatientStatus.inTreatment);
    expect(p.statusSince, DateTime.parse('2026-12-07T09:30:00Z').toLocal());
    expect(repo.current.events.first, isA<StatusEvent>());
  });

  test(
    'transfer sends the RPC contract and returns the server event',
    () async {
      await repo.refresh();
      backend.rpcResult = _move(
        'e2',
        'ER',
        'CAR',
        '2026-12-07T10:00:00Z',
        nurseId,
      );
      final evt = await repo.transferPatient(
        patientId: patientId,
        to: 'CAR',
        expectedVersion: 1,
        requestId: 'req-1',
        by: nurse,
        identifiedBy: 'NFC',
      );
      expect(backend.calls.single.$1, 'transfer_patient');
      expect(backend.calls.single.$2, {
        'p_patient_id': patientId,
        'p_to': 'CAR',
        'p_expected_version': 1,
        'p_request_id': 'req-1',
        'p_identified_by': 'NFC',
      });
      expect(evt.to, 'CAR');
      expect(evt.byName, 'Anna Nowak');
      expect(backend.fetches, 2, reason: 'refetch after a successful write');
    },
  );

  test('own write is never reported as a remote event', () async {
    await repo.refresh();
    backend.rpcResult = _move(
      'e2',
      'ER',
      'CAR',
      '2026-12-07T10:00:00Z',
      nurseId,
    );
    backend.locationHistory.add(backend.rpcResult!);
    backend.location = 'CAR';
    backend.version = 2;
    await repo.transferPatient(
      patientId: patientId,
      to: 'CAR',
      expectedVersion: 1,
      requestId: 'req-1',
      by: nurse,
    );
    expect(repo.current.patients.single.location, 'CAR');
    expect(repo.current.lastRemoteEvent, isNull);
  });

  test('status RPC uses the Postgres enum name', () async {
    await repo.refresh();
    backend.rpcResult = {
      'event_id': 's1',
      'patient_id': patientId,
      'from_status': 'admitted',
      'to_status': 'ready_for_discharge',
      'reason': null,
      'created_at': '2026-12-07T10:00:00Z',
      'changed_by': doctorId,
      'client_request_id': 'req-2',
    };
    final evt = await repo.setPatientStatus(
      patientId: patientId,
      status: PatientStatus.readyForDischarge,
      expectedVersion: 1,
      requestId: 'req-2',
      by: doctor,
    );
    expect(backend.calls.single.$2['p_status'], 'ready_for_discharge');
    expect(evt.to, PatientStatus.readyForDischarge);
    expect(evt.from, PatientStatus.admitted);
  });

  test('PT409 → ConflictFailure with who/when/from→to, no retry', () async {
    await repo.refresh();
    backend.otherNurseMoves('e9', 'CAR', '2026-12-07T09:55:00Z');
    backend.rpcError = const PostgrestException(
      message: 'STALE_VERSION',
      code: 'PT409',
      details: '{"current_location":"CAR","status":"admitted","version":2}',
    );
    await expectLater(
      repo.transferPatient(
        patientId: patientId,
        to: 'CAR',
        expectedVersion: 1,
        requestId: 'req-3',
        by: nurse,
      ),
      throwsA(
        isA<ConflictFailure>()
            .having((f) => f.byName, 'byName', 'Marek Kowal')
            .having((f) => f.byRoleLabel, 'role', 'Nurse')
            .having((f) => f.from, 'from', 'Emergency')
            .having((f) => f.to, 'to', 'Cardiology')
            .having(
              (f) => f.at,
              'at',
              DateTime.parse('2026-12-07T09:55:00Z').toLocal(),
            ),
      ),
    );
    expect(backend.calls, hasLength(1), reason: 'never auto-retry');
    expect(repo.current.patients.single.version, 2, reason: 'refetched');
  });

  test('PT codes map to typed failures', () async {
    await repo.refresh();
    for (final (code, matcher) in [
      ('PT401', isA<UnauthenticatedFailure>()),
      ('PT403', isA<ForbiddenFailure>()),
      ('PT404', isA<NotFoundFailure>()),
      ('PT422', isA<InvalidRequestFailure>()),
      ('42501', isA<ForbiddenFailure>()),
      ('PGRST303', isA<UnauthenticatedFailure>()),
    ]) {
      backend.rpcError = PostgrestException(message: 'x', code: code);
      await expectLater(
        repo.transferPatient(
          patientId: patientId,
          to: 'CAR',
          expectedVersion: 1,
          requestId: 'req-$code',
          by: nurse,
        ),
        throwsA(matcher),
        reason: code,
      );
    }
  });

  test('no answer in time → TimeoutFailure keeping the request id', () async {
    await repo.refresh();
    backend.rpcDelay = const Duration(milliseconds: 200);
    backend.rpcResult = _move(
      'e2',
      'ER',
      'CAR',
      '2026-12-07T10:00:00Z',
      nurseId,
    );
    await expectLater(
      repo.transferPatient(
        patientId: patientId,
        to: 'CAR',
        expectedVersion: 1,
        requestId: 'req-t',
        by: nurse,
      ),
      throwsA(isA<TimeoutFailure>().having((f) => f.requestId, 'id', 'req-t')),
    );
  });

  test('network errors → OfflineFailure', () {
    expect(
      failureFromError(const SocketException('down')),
      isA<OfflineFailure>(),
    );
    expect(
      failureFromError(AuthRetryableFetchException()),
      isA<OfflineFailure>(),
    );
    expect(failureFromError(TimeoutException('read')), isA<OfflineFailure>());
  });

  test('fetch failure surfaces as WlFailure', () async {
    final failing = SupabaseHospitalRepository(_ThrowingBackend());
    await expectLater(failing.refresh(), throwsA(isA<OfflineFailure>()));
  });

  test('Realtime tick refetches and flags someone else\'s change', () async {
    await repo.refresh();
    final snapshots = <HospitalSnapshot>[];
    final sub = repo.watch().listen(snapshots.add);
    backend.otherNurseMoves('e5', 'CAR', '2026-12-07T10:05:00Z');
    backend.changesCtrl.add(null);
    await pumpEventQueue();
    await sub.cancel();
    final last = snapshots.last;
    expect(last.patients.single.location, 'CAR');
    expect(last.lastRemoteEvent?.id, 'e5');
    expect(last.lastRemoteEvent?.byName, 'Marek Kowal');
  });

  test('channel lost → connection false; back → full refetch', () async {
    await repo.refresh();
    final states = <bool>[];
    final sub = repo.connection.listen(states.add);
    final before = backend.fetches;
    backend.connectionCtrl.add(false);
    await pumpEventQueue();
    expect(backend.fetches, before, reason: 'nothing to fetch while down');
    backend.connectionCtrl.add(true);
    await pumpEventQueue();
    await sub.cancel();
    expect(states, [false, true]);
    expect(backend.fetches, before + 1);
  });

  test(
    'device network (#49): down → offline at once; up → refetch, then live',
    () async {
      final net = StreamController<bool>.broadcast();
      final r = SupabaseHospitalRepository(
        backend,
        realtimeDebounce: Duration.zero,
        network: net.stream,
      );
      await r.refresh();
      final states = <bool>[];
      final sub = r.connection.listen(states.add);
      final before = backend.fetches;

      net.add(false);
      await pumpEventQueue();
      expect(states, [false], reason: 'no waiting for the Realtime heartbeat');
      expect(backend.fetches, before);

      // Interface up but still no internet: stays offline.
      backend.fetchError = const SocketException('captive portal');
      net.add(true);
      await pumpEventQueue();
      expect(states, [false]);

      // Internet really back: refetch first, then live.
      backend.fetchError = null;
      net.add(false);
      net.add(true);
      await pumpEventQueue();
      expect(states.last, isTrue);
      expect(backend.fetches, before + 2);
      await sub.cancel();
      await net.close();
    },
  );

  test('findByCode reads only (no RPC)', () async {
    await repo.refresh();
    expect((await repo.findByCode('HPT-7K3M9QX2'))?.id, patientId);
    expect(await repo.findByCode('HPT-00000000'), isNull);
    expect(backend.calls, isEmpty);
  });

  test('setStaffRole calls set_staff_role, then refetches', () async {
    await repo.refresh();
    final before = backend.fetches;
    backend.rpcResult = {};
    await repo.setStaffRole(otherNurseId, UserRole.doctor);
    final (fn, params) = backend.calls.single;
    expect(fn, 'set_staff_role');
    expect(params, {'p_user_id': otherNurseId, 'p_role': 'doctor'});
    expect(backend.fetches, before + 1);
  });

  test('setStaffRole: PT403 / PT422 become typed failures', () async {
    backend.rpcError = const PostgrestException(message: 'x', code: 'PT403');
    await expectLater(
      repo.setStaffRole(otherNurseId, UserRole.admin),
      throwsA(isA<ForbiddenFailure>()),
    );
    backend.rpcError = const PostgrestException(message: 'x', code: 'PT422');
    await expectLater(
      repo.setStaffRole(nurseId, UserRole.admin),
      throwsA(isA<InvalidRequestFailure>()),
    );
  });

  Row newPatientRow() => {
    'id': '10000000-0000-4000-8000-0000000000aa',
    'patient_code': 'HPT-NEW00001',
    'first_name': 'Ola',
    'last_name': 'Nowa',
    'age': 30,
    'condition': 'Pneumonia',
    'admission_date': '2026-12-09T10:00:00Z',
    'current_location': 'ER',
    'status': 'admitted',
    'last_updated': '2026-12-09T10:00:00Z',
    'location_updated_at': '2026-12-09T10:00:00Z',
    'version': 1,
  };

  Future<Patient> createOla() => repo.createPatient(
    firstName: 'Ola',
    lastName: 'Nowa',
    age: 30,
    condition: 'Pneumonia',
    location: 'ER',
    requestId: 'req-ola',
    by: nurse,
    code: 'HPT-NEW00001',
    identifiedBy: 'QR',
  );

  test('createPatient calls create_patient once, then refetches', () async {
    await repo.refresh();
    final before = backend.fetches;
    backend.rpcResult = newPatientRow();
    final p = await createOla();
    final (fn, params) = backend.calls.single;
    expect(fn, 'create_patient');
    expect(params, {
      'p_first_name': 'Ola',
      'p_last_name': 'Nowa',
      'p_age': 30,
      'p_condition': 'Pneumonia',
      'p_location': 'ER',
      'p_request_id': 'req-ola',
      'p_patient_code': 'HPT-NEW00001',
      'p_identified_by': 'QR',
    });
    expect(p.code, 'HPT-NEW00001');
    expect(p.status, PatientStatus.admitted);
    expect(backend.fetches, before + 1);
  });

  test('createPatient: CODE_TAKEN and PT403 become typed failures', () async {
    backend.rpcError = const PostgrestException(
      message: 'CODE_TAKEN',
      code: 'PT422',
    );
    await expectLater(
      createOla(),
      throwsA(
        isA<InvalidRequestFailure>().having(
          (f) => f.isCodeTaken,
          'isCodeTaken',
          isTrue,
        ),
      ),
    );
    backend.rpcError = const PostgrestException(message: 'x', code: 'PT403');
    await expectLater(createOla(), throwsA(isA<ForbiddenFailure>()));
  });

  test('createPatient: no answer in time keeps the request id', () async {
    backend.rpcResult = newPatientRow();
    backend.rpcDelay = const Duration(milliseconds: 200);
    await expectLater(
      createOla(),
      throwsA(
        isA<TimeoutFailure>().having((f) => f.requestId, 'id', 'req-ola'),
      ),
    );
  });

  test('clear() on sign-out drops data and Realtime', () async {
    await repo.refresh();
    await repo.clear();
    expect(repo.current.patients, isEmpty);
    expect(backend.subscribed, isFalse);
    backend.changesCtrl.add(null);
    await pumpEventQueue();
    expect(repo.current.patients, isEmpty, reason: 'ticks ignored');
  });
}

class _ThrowingBackend extends FakeBackend {
  @override
  Future<HospitalRows> fetchAll() async => throw const SocketException('x');
}
