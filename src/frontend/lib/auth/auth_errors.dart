/// Sign-in service errors and their mapping to the outcomes of the UI brief
/// ("Sign-in service answers").
///
/// The mapping uses the exception names of the Cognito API (threat model
/// section 6). Message texts are NOT VERIFIED, so a text is only used to tell
/// apart two outcomes of the same exception; an unknown text falls back to the
/// generic outcome of that exception. A message text is never kept or shown.
library;

/// What the sign-in screens show; each value is one row of the brief.
enum AuthOutcome {
  /// Wrong email or password, or unknown email.
  wrongCredentials,

  /// Too many attempts.
  tooManyAttempts,

  /// The sign-in service could not be reached.
  unreachable,

  /// The new password does not meet the policy.
  passwordPolicy,

  /// The temporary password expired.
  temporaryPasswordExpired,

  /// The challenge step took too long (the 5 minute session ended).
  stepTookTooLong,

  /// The reset code is wrong.
  wrongResetCode,

  /// The reset code expired.
  resetCodeExpired,

  /// The service requires a password reset (goes to reset step 2).
  passwordResetRequired,

  /// Any other answer: the generic server error.
  serverError,
}

/// The operations of the sign-in service the app calls.
enum AuthOperation {
  signIn,
  refresh,
  newPasswordChallenge,
  forgotPassword,
  confirmForgotPassword,
  revoke,
}

/// A failed call to the sign-in service, reduced to its outcome.
class AuthException implements Exception {
  const AuthException(this.outcome);

  final AuthOutcome outcome;

  @override
  String toString() => 'AuthException(${outcome.name})';
}

/// The session cannot continue: the user must sign in again.
///
/// [replay] runs the request that was waiting when the refresh failed, so the
/// caller can send it again after the user signs in; it is never dropped
/// (requirement 14.6). It is null when no request was pending.
///
/// [sessionKept] tells the screens why: false when the session ended (the
/// refresh token was refused or revoked, or the API refused a fresh token), so
/// they open "Sign in"; true when the refresh failed for a transient reason
/// (service unreachable, server error, rate limit) and the refresh token is
/// still stored, so they can say the service could not be reached and let the
/// user try again without signing in.
///
/// [unanswered] is true when the API request was sent and got no answer before
/// the session failed, so the server may have carried it out.
class SignInAgainException implements Exception {
  const SignInAgainException({
    this.replay,
    this.sessionKept = false,
    this.unanswered = false,
  });

  final Future<Object?> Function()? replay;

  final bool sessionKept;

  final bool unanswered;

  @override
  String toString() => 'SignInAgainException';
}

/// An API answer of 401, raised by the API client (task 7.3) inside a request
/// given to `AuthController.run`.
class UnauthorizedResponse implements Exception {
  const UnauthorizedResponse();

  @override
  String toString() => 'UnauthorizedResponse';
}

/// Maps one error answer to an outcome.
///
/// [name] is the exception name without namespace (null when the answer had
/// none), [message] the service text (only used where noted), [status] the
/// HTTP status.
AuthOutcome mapAuthError(
  AuthOperation operation, {
  required String? name,
  String? message,
  int? status,
}) {
  final text = (message ?? '').toLowerCase();
  final lockedOut = text.contains('attempts exceeded');

  switch (name) {
    case 'TooManyRequestsException':
    case 'LimitExceededException':
    case 'TooManyFailedAttemptsException':
      return AuthOutcome.tooManyAttempts;
    case 'InvalidPasswordException':
      return AuthOutcome.passwordPolicy;
    case 'PasswordResetRequiredException':
      return operation == AuthOperation.signIn
          ? AuthOutcome.passwordResetRequired
          : AuthOutcome.serverError;
    case 'CodeMismatchException':
      return operation == AuthOperation.confirmForgotPassword
          ? AuthOutcome.wrongResetCode
          : AuthOutcome.serverError;
    case 'ExpiredCodeException':
      return operation == AuthOperation.confirmForgotPassword
          ? AuthOutcome.resetCodeExpired
          : AuthOutcome.serverError;
    case 'UserNotFoundException':
      return switch (operation) {
        AuthOperation.signIn ||
        AuthOperation.refresh => AuthOutcome.wrongCredentials,
        AuthOperation.confirmForgotPassword => AuthOutcome.wrongResetCode,
        _ => AuthOutcome.serverError,
      };
    case 'NotAuthorizedException':
      return _notAuthorized(operation, text, lockedOut);
    case null when status == 429:
      return AuthOutcome.tooManyAttempts;
  }
  return AuthOutcome.serverError;
}

AuthOutcome _notAuthorized(
  AuthOperation operation,
  String text,
  bool lockedOut,
) {
  switch (operation) {
    case AuthOperation.signIn:
      if (lockedOut) return AuthOutcome.tooManyAttempts;
      if (text.contains('temporary password has expired')) {
        return AuthOutcome.temporaryPasswordExpired;
      }
      return AuthOutcome.wrongCredentials;
    case AuthOperation.newPasswordChallenge:
      return AuthOutcome.stepTookTooLong;
    case AuthOperation.confirmForgotPassword:
      return lockedOut ? AuthOutcome.tooManyAttempts : AuthOutcome.serverError;
    case AuthOperation.refresh:
      // The refresh token was revoked, expired or is not valid.
      return AuthOutcome.wrongCredentials;
    case AuthOperation.forgotPassword:
    case AuthOperation.revoke:
      return AuthOutcome.serverError;
  }
}
