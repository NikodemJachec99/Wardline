// Sign-in backend (issue #17). Null in demo mode: SessionController then
// uses the fictional demo accounts.

import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/failures.dart';

/// Who is signed in, as far as the auth server knows.
class AuthUser {
  const AuthUser({required this.id, this.email});

  final String id;
  final String? email;
}

abstract interface class AuthGateway {
  /// Restored session on app start (null = signed out).
  AuthUser? get currentUser;

  /// Null on wrong credentials. Throws [OfflineFailure] without a connection.
  Future<AuthUser?> signIn(String email, String password);

  Future<void> signOut();

  /// Emits null when the session ends outside the app (expired, revoked).
  Stream<AuthUser?> get userChanges;
}

class SupabaseAuthGateway implements AuthGateway {
  SupabaseAuthGateway(this._auth);

  final GoTrueClient _auth;

  static AuthUser? _map(User? u) =>
      u == null ? null : AuthUser(id: u.id, email: u.email);

  @override
  AuthUser? get currentUser => _map(_auth.currentUser);

  @override
  Future<AuthUser?> signIn(String email, String password) async {
    try {
      final res = await _auth.signInWithPassword(
        email: email.trim().toLowerCase(),
        password: password,
      );
      return _map(res.user);
    } on AuthRetryableFetchException {
      throw const OfflineFailure();
    } on AuthException {
      return null; // invalid_credentials, email_not_confirmed, …
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await _auth.signOut();
    } on AuthException {
      // Offline sign-out still clears the local session.
    }
  }

  @override
  Stream<AuthUser?> get userChanges => _auth.onAuthStateChange
      .where(
        (s) =>
            s.event == AuthChangeEvent.signedIn ||
            s.event == AuthChangeEvent.signedOut,
      )
      .map((s) => _map(s.session?.user));
}
