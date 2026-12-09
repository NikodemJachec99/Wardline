// The pure parts of writing a tag: encoding, the "never overwrite another
// patient" rule and the read-back check (features/scan/data/nfc_writer.dart).

import 'package:flutter_test/flutter_test.dart';
import 'package:nfc_manager/ndef_record.dart';
import 'package:wardline/core/id/patient_code.dart';
import 'package:wardline/features/scan/data/ndef_text.dart';
import 'package:wardline/features/scan/data/nfc_writer.dart';

NdefMessage _msg(String text) => NdefMessage(records: [encodeNdefText(text)]);

void main() {
  final code = PatientCode.tryParse('HPT-NEW00001')!;

  test('encodes one Text record, language en, that the reader decodes', () {
    final r = encodeNdefText(code.value);
    expect(r.typeNameFormat, TypeNameFormat.wellKnown);
    expect(r.type, [0x54]);
    expect(r.payload.first, 2); // UTF-8, "en"
    expect(decodeNdefText(r), 'HPT-NEW00001');
    expect(firstNdefText(_msg(code.value)), 'HPT-NEW00001');
  });

  test('a blank tag or the same ID may be written', () {
    expect(checkBeforeWrite(null, code), isNull);
    expect(checkBeforeWrite(const NdefMessage(records: []), code), isNull);
    expect(checkBeforeWrite(_msg('hello'), code), isNull);
    expect(checkBeforeWrite(_msg('hpt-new00001'), code), isNull);
  });

  test("another patient's tag is never overwritten", () {
    final r = checkBeforeWrite(_msg('HPT-7K3M9QX2'), code);
    expect(r, isA<NfcWriteOtherPatient>());
    expect((r! as NfcWriteOtherPatient).code, 'HPT-7K3M9QX2');
  });

  test('read-back must match what was written', () {
    expect(verifyReadBack(_msg('HPT-NEW00001'), code), isA<NfcWriteOk>());
    expect(verifyReadBack(null, code), isA<NfcWriteMismatch>());
    expect(verifyReadBack(_msg('HPT-NEW00002'), code), isA<NfcWriteMismatch>());
  });
}
