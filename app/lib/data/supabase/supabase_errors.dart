// Errors from the Supabase client → WlFailure (docs/PLAN.md §5.3).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/failures.dart';

/// How long a write waits for the server before "Check status".
const rpcTimeout = Duration(seconds: 10);

/// Reads take a little longer on a cold start.
const fetchTimeout = Duration(seconds: 15);

/// Maps anything a Supabase call can throw. [requestId] is set for writes:
/// a timeout keeps it so "Check status" resends the same intent.
WlFailure failureFromError(Object error, {String? requestId}) {
  if (error is WlFailure) return error;
  if (error is TimeoutException) {
    return requestId == null
        ? const OfflineFailure()
        : TimeoutFailure(requestId);
  }
  if (error is SocketException ||
      error is HandshakeException ||
      error is ClientException ||
      error is AuthRetryableFetchException) {
    return const OfflineFailure();
  }
  if (error is PostgrestException) {
    final code = error.code;
    if (code == 'PGRST301' || code == 'PGRST303') {
      return const UnauthenticatedFailure(); // expired / invalid JWT
    }
    if (code == '42501') return const ForbiddenFailure(); // no grant
    return failureFromCode(code, detail: error.message);
  }
  return InvalidRequestFailure(error.toString());
}

/// The PT409 `detail` JSON: `{current_location, status, version}`.
Map<String, dynamic>? conflictDetail(Object error) {
  if (error is! PostgrestException || error.code != 'PT409') return null;
  final details = error.details;
  if (details is Map<String, dynamic>) return details;
  if (details is String) {
    try {
      final decoded = jsonDecode(details);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      return null;
    }
  }
  return null;
}
