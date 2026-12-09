// DemoHospitalRepository.createPatient mirrors RPC create_patient (0006):
// Nurse and Doctor yes, Admin no; generated or scanned code; CODE_TAKEN;
// idempotent by request id; admission rows in both histories.

import 'package:flutter_test/flutter_test.dart';
import 'package:wardline/domain/failures.dart';
import 'package:wardline/domain/models.dart';

import '../helpers/harness.dart';

void main() {
  test('nurse adds a patient with a generated, valid, unique code', () async {
    final repo = demoRepository();
    final before = repo.current.patients.length;
    final p = await repo.createPatient(
      firstName: ' Ola ',
      lastName: 'Nowa',
      age: 30,
      condition: 'Pneumonia',
      location: 'ER',
      requestId: 'req-1',
      by: staff(repo, 'Anna Nowak'),
    );
    expect(p.code, matches(RegExp(r'^HPT-[0-9A-HJKMNP-TV-Z]{8}$')));
    expect(p.firstName, 'Ola');
    expect(p.status, PatientStatus.admitted);
    expect(p.location, 'ER');
    expect(repo.current.patients, hasLength(before + 1));
    expect(repo.current.patients.where((x) => x.code == p.code), hasLength(1));

    final history = repo.current.historyFor(p.id);
    expect(history.whereType<LocationEvent>().single.isAdmission, isTrue);
    expect(history.whereType<StatusEvent>().single.from, isNull);
  });

  test(
    'doctor adds with a scanned code; retry returns the same patient',
    () async {
      final repo = demoRepository();
      final doc = staff(repo, 'Dr Piotr Zając');
      Future<Patient> add() => repo.createPatient(
        firstName: 'Adam',
        lastName: 'Nowy',
        age: 41,
        condition: 'Observation',
        location: 'INT',
        requestId: 'req-2',
        by: doc,
        code: ' hpt-new00001 ',
        identifiedBy: 'QR',
      );
      final first = await add();
      final again = await add();
      expect(first.code, 'HPT-NEW00001');
      expect(again.id, first.id);
      expect(
        repo.current.patients.where((p) => p.code == 'HPT-NEW00001'),
        hasLength(1),
      );
      final admission = repo.current
          .historyFor(first.id)
          .whereType<LocationEvent>()
          .single;
      expect(admission.identifiedBy, 'QR');
    },
  );

  test('admin is refused, a registered code is CODE_TAKEN', () async {
    final repo = demoRepository();
    await expectLater(
      repo.createPatient(
        firstName: 'A',
        lastName: 'B',
        age: 1,
        condition: 'C',
        location: 'ER',
        requestId: 'req-3',
        by: staff(repo, 'Katarzyna Wilk'),
      ),
      throwsA(isA<ForbiddenFailure>()),
    );
    final taken = repo.current.patients.first.code;
    await expectLater(
      repo.createPatient(
        firstName: 'A',
        lastName: 'B',
        age: 1,
        condition: 'C',
        location: 'ER',
        requestId: 'req-4',
        by: staff(repo, 'Anna Nowak'),
        code: taken,
      ),
      throwsA(
        isA<InvalidRequestFailure>().having(
          (f) => f.isCodeTaken,
          'isCodeTaken',
          isTrue,
        ),
      ),
    );
  });

  test('offline: not added, no queue', () async {
    final repo = demoRepository();
    final before = repo.current.patients.length;
    repo.setOnline(false);
    await expectLater(
      repo.createPatient(
        firstName: 'A',
        lastName: 'B',
        age: 1,
        condition: 'C',
        location: 'ER',
        requestId: 'req-5',
        by: staff(repo, 'Anna Nowak'),
      ),
      throwsA(isA<OfflineFailure>()),
    );
    expect(repo.current.patients, hasLength(before));
  });
}
