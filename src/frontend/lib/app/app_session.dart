/// Whether the player is signed in, as the app shell needs to know it.
///
/// It wraps the [AuthController]: every sign-in, sign-out and deletion goes
/// through here so the router and the screens hear about the change. Tokens
/// stay in the controller; nothing here keeps a password or a token.
library;

import 'package:flutter/foundation.dart';

import '../auth/auth_controller.dart';

/// Where the session stands.
enum SessionStatus {
  /// A reloaded tab is checking whether its refresh token still works.
  restoring,

  /// Nobody is signed in.
  signedOut,

  /// A player is signed in.
  signedIn,
}

/// Why the player is looking at Sign in: the banner the screen shows once
/// (ui-brief "Screens").
enum SignInNotice {
  signedOut,
  accountDeleted,
  passwordChanged,
  expired,

  /// A deletion failed earlier in this tab and the account is refused while it
  /// finishes (the server keeps it closed for up to one hour).
  accountBeingDeleted,
}

/// A password reset that starts at step 2: the service asked for it during a
/// sign-in and already sent the code.
class ResetStart {
  const ResetStart(this.email);

  final String email;
}

/// The signed-in state of the app, observable by the router and the screens.
class AppSession extends ChangeNotifier {
  /// [initialStatus] is [SessionStatus.restoring] in the app, which then calls
  /// [restore]; tests that start from a known state pass it directly.
  AppSession({
    required this.auth,
    SessionStatus initialStatus = SessionStatus.restoring,
  }) : _status = initialStatus;

  /// The sign-in controller that owns the tokens.
  final AuthController auth;

  SessionStatus _status;
  bool _newPasswordPending = false;
  SignInNotice? _notice;
  String? _signInEmail;
  ResetStart? _resetStart;

  /// Where the session stands.
  SessionStatus get status => _status;

  /// True when a player is signed in.
  bool get signedIn => _status == SessionStatus.signedIn;

  /// True between a sign-in answered with the temporary-password challenge and
  /// its completion; the challenge lives in memory only.
  bool get newPasswordPending => _newPasswordPending;

  /// The banner of the Sign in screen, until the next sign-in attempt.
  SignInNotice? get notice => _notice;

  /// The email the Sign in screen starts with (after a password reset).
  String? get signInEmail => _signInEmail;

  /// Hides the banner and forgets the email handed to Sign in.
  void clearSignInHints() {
    _notice = null;
    _signInEmail = null;
  }

  /// The password was changed by the reset: Sign in shows its banner with
  /// [email] filled in.
  void passwordChanged(String email) {
    _notice = SignInNotice.passwordChanged;
    _signInEmail = email;
    notifyListeners();
  }

  /// Takes the reset start left by a sign-in the service answered with "reset
  /// required"; null when the player opened Reset password themselves.
  ResetStart? takeResetStart() {
    final start = _resetStart;
    _resetStart = null;
    return start;
  }

  /// A sign-in answered "reset required": Reset password opens at step 2.
  void resetRequired(String email) => _resetStart = ResetStart(email);

  /// Continues the session of a reloaded tab. No request is made when the tab
  /// holds no refresh token.
  Future<void> restore() async {
    if (_status != SessionStatus.restoring) return;
    final hadSession = auth.hasSession;
    var restored = false;
    try {
      restored = await auth.restoreSession();
    } on Object {
      // Any failure while continuing the session leaves the player signed out
      // rather than on the loading screen for good.
    }
    if (!restored && hadSession) _notice = SignInNotice.expired;
    _set(restored ? SessionStatus.signedIn : SessionStatus.signedOut);
  }

  /// Signs in with email and password. Throws `AuthException`.
  Future<SignInStep> signIn(String email, String password) async {
    final step = await auth.signIn(email, password);
    _newPasswordPending = step == SignInStep.newPasswordRequired;
    _set(
      step == SignInStep.signedIn
          ? SessionStatus.signedIn
          : SessionStatus.signedOut,
    );
    return step;
  }

  /// Answers the temporary-password challenge. Throws `AuthException`.
  Future<void> completeNewPassword(String newPassword) async {
    await auth.completeNewPassword(newPassword);
    _newPasswordPending = false;
    _set(SessionStatus.signedIn);
  }

  /// Forgets the temporary-password step (the player went back).
  void discardNewPasswordStep() {
    if (!_newPasswordPending) return;
    _newPasswordPending = false;
    notifyListeners();
  }

  /// Signs out and revokes the refresh token.
  Future<void> signOut() async {
    await auth.signOut();
    _endLocally(SignInNotice.signedOut);
  }

  /// The session ended for good while the player used the app (the sign-in
  /// service or the API refused it and the tokens are already forgotten): Sign
  /// in shows "Your sign-in expired."
  ///
  /// [accountBeingDeleted] is true when a deletion of this account failed in
  /// this tab: the banner then says the account is being deleted.
  void expire({bool accountBeingDeleted = false}) => _endLocally(
    accountBeingDeleted
        ? SignInNotice.accountBeingDeleted
        : SignInNotice.expired,
  );

  /// Ends the session after the account was deleted.
  Future<void> accountDeleted() async {
    await auth.onAccountDeleted();
    _endLocally(SignInNotice.accountDeleted);
  }

  void _endLocally(SignInNotice notice) {
    _newPasswordPending = false;
    _notice = notice;
    _signInEmail = null;
    _set(SessionStatus.signedOut);
  }

  void _set(SessionStatus status) {
    _status = status;
    notifyListeners();
  }
}
