// Add patient (Nurse, Doctor; migration 0007) and the paths into it:
// Patients "+" and a scan of an unknown, valid ID. Then Program wristband
// writes the new ID and reads it back.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wardline/app/router.dart';
import 'package:wardline/core/widgets/wl/wl.dart';
import 'package:wardline/domain/models.dart';
import 'package:wardline/features/admin/presentation/program_tag_screen.dart';
import 'package:wardline/features/patients/presentation/add_patient_screen.dart';
import 'package:wardline/features/patients/presentation/patient_profile_screen.dart';
import 'package:wardline/features/scan/data/nfc_reader.dart';
import 'package:wardline/features/scan/data/nfc_writer.dart';

import '../scan/scan_fakes.dart';

Finder _button(String label) => find.widgetWithText(WlButton, label);

Future<void> _fill(WidgetTester tester, List<String> values) async {
  final fields = find.byType(TextField);
  for (final (i, v) in values.indexed) {
    await tester.enterText(fields.at(i), v);
  }
  await tester.pump();
}

void main() {
  for (final (who, shown) in [
    ('Anna Nowak', true),
    ('Dr Piotr Zając', true),
    ('Katarzyna Wilk', false),
  ]) {
    testWidgets('Patients "+" for $who: ${shown ? 'shown' : 'hidden'}', (
      tester,
    ) async {
      final rig = ScanRig(as: who);
      await rig.open(tester, route: Routes.dashboard);
      rig.container.read(routerProvider).go(Routes.patients);
      await ScanRig.settle(tester);
      expect(
        find.bySemanticsLabel('Add patient'),
        shown ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('form: validation, then add → write tag → read back → record', (
    tester,
  ) async {
    final rig = ScanRig();
    await rig.open(tester, route: Routes.addPatient());
    expect(find.byType(AddPatientScreen), findsOneWidget);
    final before = rig.repo.current.patients.length;

    await tester.tap(_button('Add patient'));
    await ScanRig.settle(tester);
    expect(find.text('Enter the first and last name.'), findsOneWidget);
    expect(find.text('Enter an age from 0 to 120.'), findsOneWidget);
    expect(find.text('Enter the condition.'), findsOneWidget);
    expect(rig.repo.current.patients, hasLength(before));

    await _fill(tester, ['Ola', 'Nowa', '30', 'Pneumonia']);
    await tester.tap(_button('Add patient'));
    await tester.pump();
    expect(find.text('Adding…'), findsOneWidget);
    // Double tap while saving: still one patient (one request id).
    await tester.tap(find.text('Adding…'));
    await ScanRig.settle(tester);

    expect(rig.repo.current.patients, hasLength(before + 1));
    final ola = rig.repo.current.patients.firstWhere(
      (p) => p.fullName == 'Ola Nowa',
    );
    expect(find.byType(ProgramTagScreen), findsOneWidget);
    expect(find.text('Ola Nowa added'), findsOneWidget);

    await tester.tap(find.text('Start writing'));
    await tester.pump();
    expect(rig.writer.written, [ola.code]);
    rig.writer.emit(NfcWriteOk(ola.code));
    await ScanRig.settle(tester);
    expect(find.text('Wristband ready'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await ScanRig.settle(tester);
    expect(find.byType(PatientProfileScreen), findsOneWidget);
    expect(find.textContaining('Ola Nowa'), findsWidgets);
  });

  testWidgets('offline: submit replaced by "Changes need a connection"', (
    tester,
  ) async {
    final rig = ScanRig();
    await rig.open(tester, route: Routes.addPatient(), online: false);
    expect(find.text('Changes need a connection'), findsOneWidget);
    expect(_button('Add patient'), findsNothing);
  });

  testWidgets('unknown scanned ID → Register patient with that ID', (
    tester,
  ) async {
    final rig = ScanRig();
    await rig.open(tester);
    rig.reader.emit(const NfcReadText('HPT-NEW00001'));
    await ScanRig.settle(tester);
    expect(find.text('Register patient'), findsOneWidget);
    // The scan itself added nothing.
    expect(
      rig.repo.current.patients.where((p) => p.code == 'HPT-NEW00001'),
      isEmpty,
    );

    await tester.tap(find.text('Register patient'));
    await ScanRig.settle(tester);
    expect(find.byType(AddPatientScreen), findsOneWidget);
    expect(find.text('HPT-NEW00001'), findsOneWidget);

    await _fill(tester, ['Adam', 'Nowy', '41', 'Observation']);
    await tester.tap(_button('Add patient'));
    await ScanRig.settle(tester);
    final adam = rig.repo.current.patients.singleWhere(
      (p) => p.code == 'HPT-NEW00001',
    );
    expect(adam.fullName, 'Adam Nowy');
    expect(
      rig.repo.current
          .historyFor(adam.id)
          .whereType<LocationEvent>()
          .single
          .identifiedBy,
      'NFC',
    );
  });

  testWidgets('Admin scanning an unknown ID gets no Register', (tester) async {
    final rig = ScanRig(as: 'Katarzyna Wilk');
    await rig.open(tester);
    rig.reader.emit(const NfcReadText('HPT-NEW00001'));
    await ScanRig.settle(tester);
    expect(
      find.text("HPT-NEW00001 isn't registered", findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Register patient'), findsNothing);
  });

  testWidgets('a registered ID typed in by hand is CODE_TAKEN → Open patient', (
    tester,
  ) async {
    final rig = ScanRig();
    final jan = rig.repo.current.patients.first;
    await rig.open(
      tester,
      route: Routes.addPatient(code: jan.code, via: 'QR'),
    );
    await _fill(tester, ['Ola', 'Nowa', '30', 'Pneumonia']);
    await tester.tap(_button('Add patient'));
    await ScanRig.settle(tester);
    expect(find.text('${jan.code} is already registered.'), findsOneWidget);
    await tester.tap(_button('Open patient'));
    await ScanRig.settle(tester);
    expect(find.byType(PatientProfileScreen), findsOneWidget);
  });

  for (final (support, shown) in [
    (NfcSupport.ready, true),
    (NfcSupport.unsupported, false),
  ]) {
    testWidgets('profile "Write NFC tag" with NFC $support', (tester) async {
      final rig = ScanRig(writer: FakeNfcWriter(support: support));
      final jan = rig.repo.current.patients.first;
      await rig.open(tester, route: Routes.patientRecord(jan.id));
      expect(find.text('Write NFC tag'), shown ? findsOneWidget : findsNothing);
    });
  }
}
