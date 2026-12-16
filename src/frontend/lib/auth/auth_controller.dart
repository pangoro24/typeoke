/// The sign-in session: sign-in steps, the access token for API calls, refresh
/// and sign-out (requirements 2.3, 2.4, 2.6, 14.2, 14.6, 14.9).
///
/// Time comes from the injected clock. Passwords are only parameters and
/// locals: never fields, never logged. Tokens are never logged or printed.
library;

import 'dart:async';

import 'package:http/http.dart' show ClientException;

import 'auth_errors.dart';
import 'cognito_client.dart';
import 'token_store.dart';

/// The current time; tests replace it.
typedef Clock = DateTime Function();

/// Where a password sign-in stands.
enum SignInStep {
  /// The user is signed in.
  signedIn,

  /// The account has a temporary password: ask for a new one.
  newPasswordRequired,
}

/// Owns the tokens of the signed-in user and keeps them fresh.
class AuthController {
  AuthController({
    required this.client,
    required this.store,
    required this.clock,
    this.refreshMargin = const Duration(seconds: 60),
    this.challengeLifetime = const Duration(minutes: 5),
  });

  /// The sign-in service.
  final CognitoClient client;

  /// The session tokens.
  final TokenStore store;

  /// The time source (injected so tests control it).
  final Clock clock;

  /// How long before the access token's `exp` the refresh starts.
  final Duration refreshMargin;

  /// How long the new-password challenge session is kept (the service allows
  /// 5 minutes).
  final Duration challengeLifetime;

  _Challenge? _challenge;
  Future<void>? _refreshing;
  int _generation = 0;

  /// True when there is a session to continue (after a reload this is true
  /// until the first refresh fails).
  bool get hasSession => store.hasSession;

  /// Signs in with email and password. Throws [AuthException].
  ///
  /// When the service requires a password reset it is asked to send the code
  /// first, then the exception with [AuthOutcome.passwordResetRequired] is
  /// thrown, so the screen can go to reset step 2.
  Future<SignInStep> signIn(String email, String password) async {
    _challenge = null;
    final address = email.trim();
    final SignInResponse response;
    try {
      response = await client.signIn(address, password);
    } on AuthException catch (error) {
      if (error.outcome == AuthOutcome.passwordResetRequired) {
        await _sendResetCode(address);
      }
      rethrow;
    }
    switch (response) {
      case SignedIn(:final tokens):
        _acceptNewSession(tokens);
        return SignInStep.signedIn;
      case NewPasswordRequired(:final session, :final username):
        _challenge = _Challenge(
          session: session,
          username: username,
          expiresAt: clock().add(challengeLifetime),
        );
        return SignInStep.newPasswordRequired;
    }
  }

  /// Answers the temporary-password challenge and signs in. Throws
  /// [AuthException]; [AuthOutcome.stepTookTooLong] when the challenge session
  /// is gone or older than [challengeLifetime].
  Future<void> completeNewPassword(String newPassword) async {
    final challenge = _challenge;
    if (challenge == null || !clock().isBefore(challenge.expiresAt)) {
      _challenge = null;
      throw const AuthException(AuthOutcome.stepTookTooLong);
    }
    final AuthTokens tokens;
    try {
      tokens = await client.respondNewPassword(
        session: challenge.session,
        username: challenge.username,
        newPassword: newPassword,
      );
    } on AuthException catch (error) {
      if (error.outcome == AuthOutcome.stepTookTooLong) _challenge = null;
      rethrow;
    }
    _challenge = null;
    _acceptNewSession(tokens);
  }

  /// Asks for a reset code. Answers the same for every email (requirement
  /// 2.4); throws [AuthException] only for rate limits and unreachable service.
  Future<void> requestPasswordReset(String email) =>
      client.forgotPassword(email.trim());

  /// Sets a new password with the emailed code. Throws [AuthException].
  Future<void> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  }) => client.confirmForgotPassword(
    email: email.trim(),
    code: code.trim(),
    newPassword: newPassword,
  );

  /// Continues the session of a reloaded tab. Returns false when there is none
  /// or the refresh token is no longer accepted.
  Future<bool> restoreSession() async {
    if (store.accessToken != null) return true;
    if (store.refreshToken == null) return false;
    try {
      await _refresh();
      return true;
    } on SignInAgainException {
      return false;
    }
  }

  /// The access token for an API call, refreshed first when it is within
  /// [refreshMargin] of its expiry. Throws [SignInAgainException].
  Future<String> accessToken() async {
    final expiry = store.accessExpiry;
    final stale =
        store.accessToken == null ||
        expiry == null ||
        !clock().isBefore(expiry.subtract(refreshMargin));
    if (stale) await _refresh();
    return store.accessToken!;
  }

  /// Runs an API request with the access token.
  ///
  /// The [request] throws [UnauthorizedResponse] for an API 401. On a 401, or
  /// on a network error right after the token expired, the token is refreshed
  /// and the request is sent once more. When the refresh fails or the second
  /// try is a 401, [SignInAgainException] carries a replay of this request, so
  /// it is not lost (requirement 14.6).
  Future<T> run<T>(Future<T> Function(String accessToken) request) async {
    final String token;
    try {
      token = await accessToken();
    } on SignInAgainException catch (error) {
      throw SignInAgainException(
        replay: () => run(request),
        sessionKept: error.sessionKept,
      );
    }
    try {
      return await request(token);
    } on UnauthorizedResponse {
      return _retry(request, token);
    } on ClientException {
      if (_expired) return _retry(request, token);
      rethrow;
    } on TimeoutException {
      if (_expired) return _retry(request, token);
      rethrow;
    }
  }

  /// Signs out: forgets the tokens, then revokes the refresh token (best
  /// effort: the service may be unreachable).
  Future<void> signOut() => _endSession();

  /// Ends the session after the account was deleted (requirement 2.6).
  Future<void> onAccountDeleted() => _endSession();

  bool get _expired {
    final expiry = store.accessExpiry;
    return expiry != null && !clock().isBefore(expiry);
  }

  Future<T> _retry<T>(
    Future<T> Function(String accessToken) request,
    String usedToken,
  ) async {
    Future<Object?> replay() => run(request);
    // Another caller may have refreshed already: then only retry.
    if (store.accessToken == usedToken) {
      try {
        await _refresh();
      } on SignInAgainException catch (error) {
        throw SignInAgainException(
          replay: replay,
          sessionKept: error.sessionKept,
        );
      }
    }
    final fresh = store.accessToken;
    if (fresh == null) throw SignInAgainException(replay: replay);
    try {
      return await request(fresh);
    } on UnauthorizedResponse {
      // The API refused a fresh token: end the session like a sign-out.
      await _endSession();
      throw SignInAgainException(replay: replay);
    }
  }

  /// One refresh at a time: concurrent callers share the same future.
  Future<void> _refresh() {
    final running = _refreshing;
    if (running != null) return running;
    late final Future<void> own;
    own = _doRefresh().whenComplete(() {
      if (identical(_refreshing, own)) _refreshing = null;
    });
    return _refreshing = own;
  }

  Future<void> _doRefresh() async {
    final generation = _generation;
    final refreshToken = store.refreshToken;
    if (refreshToken == null) throw const SignInAgainException();
    final AuthTokens tokens;
    try {
      tokens = await client.refresh(refreshToken);
    } on AuthException catch (error) {
      // Only a refusal of the token ends the session; any other failure
      // (unreachable, server error, rate limit) keeps the refresh token so a
      // later try can work.
      final refused = error.outcome == AuthOutcome.wrongCredentials;
      if (refused && generation == _generation) store.clear();
      throw SignInAgainException(sessionKept: !refused);
    }
    if (generation != _generation) {
      // A sign-in or sign-out happened meanwhile: this answer is stale. A newer
      // session, if any, is left as it is.
      if (store.accessToken != null) return;
      throw const SignInAgainException();
    }
    _accept(tokens);
  }

  /// A new sign-in supersedes any refresh still in flight.
  void _acceptNewSession(AuthTokens tokens) {
    _generation++;
    _refreshing = null;
    _accept(tokens);
  }

  /// The expiry is the local clock plus the reported lifetime, so a wrong
  /// device clock does not shift it; the token's own `exp` is not read.
  void _accept(AuthTokens tokens) {
    final expiry = clock().add(tokens.expiresIn);
    store.save(
      accessToken: tokens.accessToken,
      idToken: tokens.idToken,
      accessExpiry: expiry,
      refreshToken: tokens.refreshToken,
    );
  }

  Future<void> _sendResetCode(String email) async {
    try {
      await client.forgotPassword(email);
    } on AuthException {
      // The reset step offers "Send a new code" if this one did not go out.
    }
  }

  Future<void> _endSession() async {
    final refreshToken = store.refreshToken;
    _generation++;
    _refreshing = null;
    _challenge = null;
    store.clear();
    if (refreshToken == null) return;
    try {
      await client.revoke(refreshToken);
    } on AuthException {
      // The local session is already gone; revocation is best effort.
    }
  }
}

class _Challenge {
  const _Challenge({
    required this.session,
    required this.username,
    required this.expiresAt,
  });

  final String session;
  final String username;
  final DateTime expiresAt;
}
