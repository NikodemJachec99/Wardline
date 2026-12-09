// Writes a patient ID to a blank NFC tag (PLAN 9.4) and reads it back.
// Separate from scanning on purpose: a scan never writes (product rule 1);
// this runs only after a nurse or doctor taps "Start writing".
//
// Rules: one NDEF Text record with the ID only (docs/ID_FORMAT.md), a tag
// that already holds another patient's ID is never overwritten, and tags are
// never locked (a lock cannot be undone).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nfc_manager/ndef_record.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:nfc_manager/nfc_manager_android.dart';
import 'package:nfc_manager/nfc_manager_ios.dart';
import 'package:nfc_manager_ndef/nfc_manager_ndef.dart';

import '../../../core/id/patient_code.dart';
import 'ndef_text.dart';
import 'nfc_reader.dart';

sealed class NfcWriteResult {
  const NfcWriteResult();
}

/// Written, read back and matched.
final class NfcWriteOk extends NfcWriteResult {
  const NfcWriteOk(this.readBack);
  final String readBack;
}

/// The tag already holds a different Wardline ID. Nothing was written.
final class NfcWriteOtherPatient extends NfcWriteResult {
  const NfcWriteOtherPatient(this.code);
  final String code;
}

/// A factory-blank tag was NDEF-formatted with the ID. Android cannot read
/// it back in the same tap, so the user holds it once more to check.
final class NfcWriteFormatted extends NfcWriteResult {
  const NfcWriteFormatted();
}

/// Read-only, locked, too small or not an NDEF tag. Nothing was written.
final class NfcWriteNotWritable extends NfcWriteResult {
  const NfcWriteNotWritable();
}

/// Written, but the read-back did not match (tag moved away too early).
final class NfcWriteMismatch extends NfcWriteResult {
  const NfcWriteMismatch(this.readBack);
  final String? readBack;
}

/// The user closed the iOS system sheet or left the screen.
final class NfcWriteCancelled extends NfcWriteResult {
  const NfcWriteCancelled();
}

/// The session failed (timeout, system busy, tag lost).
final class NfcWriteFailed extends NfcWriteResult {
  const NfcWriteFailed(this.message);
  final String message;
}

abstract interface class NfcWriter {
  Future<NfcSupport> availability();

  /// Waits for one tag, writes [code] and reads it back.
  Future<NfcWriteResult> writeOnce(
    PatientCode code, {
    required String iosAlertMessage,
  });

  /// Ends a running session. Safe to call when nothing is running.
  Future<void> stop();
}

final nfcWriterProvider = Provider<NfcWriter>((ref) => NfcManagerWriter());

/// Whether this phone can write tags right now. Checked once per screen
/// (invalidate to re-check after the user turns NFC on).
final nfcWriteSupportProvider = FutureProvider.autoDispose<NfcSupport>(
  (ref) => ref.watch(nfcWriterProvider).availability(),
);

/// What a tag's current content means for a write of [code].
/// Exposed for tests: the decision is pure, the I/O around it is not.
NfcWriteResult? checkBeforeWrite(NdefMessage? current, PatientCode code) {
  final existing = PatientCode.tryParse(firstNdefText(current));
  if (existing != null && existing != code) {
    return NfcWriteOtherPatient(existing.value);
  }
  return null;
}

/// Compares the read-back with what was written.
NfcWriteResult verifyReadBack(NdefMessage? readBack, PatientCode code) {
  final text = firstNdefText(readBack);
  return PatientCode.tryParse(text) == code
      ? NfcWriteOk(code.value)
      : NfcWriteMismatch(text);
}

class NfcManagerWriter implements NfcWriter {
  NfcManagerWriter([this._manager]);

  final NfcManager? _manager;
  NfcManager get _nfc => _manager ?? NfcManager.instance;

  Completer<NfcWriteResult>? _pending;

  static bool get _platformSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @override
  Future<NfcSupport> availability() async {
    if (!_platformSupported) return NfcSupport.unsupported;
    try {
      return switch (await _nfc.checkAvailability()) {
        NfcAvailability.enabled => NfcSupport.ready,
        NfcAvailability.disabled => NfcSupport.disabled,
        NfcAvailability.unsupported => NfcSupport.unsupported,
      };
    } on Object {
      // No plugin (tests, desktop) or the iOS entitlement is missing.
      return NfcSupport.unsupported;
    }
  }

  @override
  Future<NfcWriteResult> writeOnce(
    PatientCode code, {
    required String iosAlertMessage,
  }) async {
    await stop();
    final completer = Completer<NfcWriteResult>();
    _pending = completer;
    final message = NdefMessage(records: [encodeNdefText(code.value)]);

    Future<void> finish(NfcWriteResult result) async {
      if (!completer.isCompleted) completer.complete(result);
      await _stopSession(error: result is! NfcWriteOk);
    }

    await _nfc.startSession(
      pollingOptions: {NfcPollingOption.iso14443, NfcPollingOption.iso15693},
      alertMessageIos: iosAlertMessage,
      onSessionErrorIos: (error) {
        if (completer.isCompleted) return;
        completer.complete(
          error.code ==
                  NfcReaderErrorCodeIos
                      .readerSessionInvalidationErrorUserCanceled
              ? const NfcWriteCancelled()
              : NfcWriteFailed(error.message),
        );
      },
      onDiscovered: (tag) async {
        try {
          final ndef = Ndef.from(tag);
          if (ndef == null) {
            // Factory-blank tag without NDEF formatting (Android only).
            final formatable = NdefFormatableAndroid.from(tag);
            if (formatable == null) {
              await finish(const NfcWriteNotWritable());
              return;
            }
            await formatable.format(message);
            // No Ndef handle until the tag is presented again.
            await finish(const NfcWriteFormatted());
            return;
          }
          final blocked = checkBeforeWrite(
            ndef.cachedMessage ?? await ndef.read(),
            code,
          );
          if (blocked != null) {
            await finish(blocked);
            return;
          }
          if (!ndef.isWritable ||
              (ndef.maxSize > 0 && ndef.maxSize < message.byteLength)) {
            await finish(const NfcWriteNotWritable());
            return;
          }
          await ndef.write(message: message);
          await finish(verifyReadBack(await ndef.read(), code));
        } on Object catch (e) {
          await finish(NfcWriteFailed(e.toString()));
        }
      },
    );
    return completer.future;
  }

  @override
  Future<void> stop() async {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(const NfcWriteCancelled());
      await _stopSession(error: false);
    }
  }

  Future<void> _stopSession({required bool error}) async {
    _pending = null;
    try {
      await _nfc.stopSession(errorMessageIos: error ? 'Tag not written' : null);
    } on Object {
      // Already closed by the system.
    }
  }
}
