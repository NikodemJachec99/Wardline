// Copy for Add patient and Program wristband (design/handoff/copy.md,
// "Add patient" and "Program wristband" sections).

abstract final class AddPatientCopy {
  static const String title = 'Add patient'; // patient.add.title
  static const String action = 'Add patient'; // patient.add.action
  static const String adding = 'Adding…'; // patient.add.adding
  static const String codeLabel = 'Wristband ID'; // patient.add.code
  static const String codeHint =
      'From the scanned card. The patient gets this ID.'; // patient.add.codeHint
  static const String codeAuto =
      'Wardline assigns the ID. You can write it to a blank wristband next.'; // patient.add.codeAuto
  static const String firstName = 'First name'; // patient.add.firstName
  static const String lastName = 'Last name'; // patient.add.lastName
  static const String age = 'Age'; // patient.add.age
  static const String condition = 'Condition'; // patient.add.condition
  static const String conditionHint =
      'e.g. Pneumonia'; // patient.add.conditionHint
  static const String department = 'Admit to'; // patient.add.department
  static const String chooseDepartment =
      'Choose department'; // patient.add.chooseDepartment
  static const String note =
      'Fictional data only. The patient starts as Admitted.'; // patient.add.note

  static const String missingName =
      'Enter the first and last name.'; // patient.add.error.name
  static const String badAge =
      'Enter an age from 0 to 120.'; // patient.add.error.age
  static const String missingCondition =
      'Enter the condition.'; // patient.add.error.condition
  static String codeTaken(String code) =>
      '$code is already registered.'; // patient.add.error.taken
  static const String openPatient = 'Open patient'; // patient.add.openPatient
  static const String timeout =
      "No answer in time. Try again: the patient won't be added twice."; // patient.add.error.timeout
  static const String failed =
      "Patient not added. Check the connection and try again."; // patient.add.error.failed
  static const String forbidden =
      "Your role can't add patients."; // patient.add.error.forbidden

  static String added(String name) => '$name added'; // patient.add.done

  // Program wristband (real write, PLAN 9.4).
  static const String tagTitle = 'Program wristband'; // tag.title
  static const String tagHold =
      'Hold a blank wristband to the phone'; // tag.hold
  static const String tagWriting =
      'Writing… keep the tag still'; // admin.tag.writing
  static const String tagRule =
      'Only the patient ID is written. Tags that already hold an ID are '
      'never overwritten.'; // tag.rule
  static const String tagStart = 'Start writing'; // tag.start
  static const String tagStartLoading = 'Writing…';
  static const String tagIosAlert =
      'Hold near the blank wristband'; // tag.iosAlert
  static const String tagReady = 'Wristband ready'; // tag.ready
  static const String tagMatched = 'Read back and matched.'; // tag.matched
  static String tagOther(String code) =>
      'This tag already holds $code. Use a blank tag.'; // tag.error.other
  static const String tagNotWritable =
      "This tag can't be written. It may be locked or not an NFC Forum tag."; // tag.error.notWritable
  static const String tagMismatch =
      'The tag moved away before the check. Hold it again.'; // tag.error.mismatch
  static const String tagFormatted =
      'Tag prepared. Hold it to the phone again to check.'; // tag.formatted
  static const String tagFailed =
      "Couldn't write the tag. Hold it still and try again."; // tag.error.failed
  static const String noNfcTitle =
      "This phone can't write NFC tags"; // tag.noNfc.title
  static const String noNfcBody =
      'Scan this QR code instead, or print a card for the patient. '
      'It holds the same ID.'; // tag.noNfc.body
  static const String skip = 'Skip for now'; // tag.skip
  static const String done = 'Done';
  static const String programAnother = 'Program another';
  static const String writeTag = 'Write NFC tag'; // profile.writeTag
  static const String register = 'Register patient'; // scan.unknown.register
}
