/// The logic behind the sign-in, new password and reset screens: what is sent,
/// what is checked locally first, and which outcome the screen shows
/// (requirements 2.3, 2.4, 14.2).
///
/// Passwords are only parameters here: never fields, never logged.
library;

import 'package:flutter/foundation.dart';

import '../app/app_session.dart';
import 'auth_controller.dart' show SignInStep;
import 'auth_errors.dart';

/// True when [password] is long enough for the sign-in service (requirement
/// 2.1: at least 12 characters). Which character classes it needs is left to
/// the service, whose answer is the final word; a local check of them could
/// refuse a password the service accepts.
bool meetsPasswordLength(String password) => password.length >= 12;

/// What a sign-in attempt led to.
enum SignInResult {
  /// The player is signed in; the router takes over.
  signedIn,

  /// The account has a temporary password; the router opens the new-password
  /// step.
  newPassword,

  /// The service asked for a password reset and sent the code: open Reset
  /// password at step 2.
  resetRequired,

  /// The attempt failed; [CredentialForm.outcome] says why.
  failed,
}

/// The state every form of this file shares: a request in flight and the
/// problem to show.
abstract class CredentialForm extends ChangeNotifier {
  CredentialForm(this.session);

  /// The session the form signs in with.
  final AppSession session;

  bool _busy = false;
  bool _mismatch = false;
  bool _missing = false;
  AuthOutcome? _outcome;
  bool _disposed = false;

  /// True while a request runs; the screen locks its main action.
  bool get busy => _busy;

  /// True when the two passwords typed are not the same.
  bool get mismatch => _mismatch;

  /// True when a required field was left empty (nothing was sent).
  bool get missing => _missing;

  /// The outcome of the last failed request or local check, if any.
  AuthOutcome? get outcome => _outcome;

  /// True when something is wrong and the screen shows a message.
  bool get hasProblem => _mismatch || _missing || _outcome != null;

  /// Forgets the message of the last attempt.
  void clearProblem() {
    _missing = false;
    _mismatch = false;
    _outcome = null;
    _notify();
  }

  /// Runs [request], keeping [busy] true meanwhile. Returns the outcome when it
  /// throws [AuthException], otherwise null.
  @protected
  Future<AuthOutcome?> run(Future<void> Function() request) async {
    _busy = true;
    _missing = false;
    _mismatch = false;
    _outcome = null;
    _notify();
    try {
      await request();
      return null;
    } on AuthException catch (error) {
      _outcome = error.outcome;
      return error.outcome;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Records that a required field is empty: the screen says so and nothing is
  /// sent.
  void markMissing() {
    _missing = true;
    _mismatch = false;
    _outcome = null;
    _notify();
  }

  /// Checks the new password against the match and the policy before anything
  /// is sent. True when it can be sent.
  @protected
  bool checkNewPassword(String password, String repeat) {
    _missing = false;
    _mismatch = false;
    _outcome = null;
    if (password != repeat) {
      _mismatch = true;
    } else if (!meetsPasswordLength(password)) {
      _outcome = AuthOutcome.passwordPolicy;
    }
    _notify();
    return !hasProblem;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Sign in with email and password.
class SignInForm extends CredentialForm {
  SignInForm(super.session);

  /// Signs in. The caller has checked that both fields have text.
  Future<SignInResult> submit(String email, String password) async {
    final address = email.trim();
    var result = SignInResult.failed;
    final outcome = await run(() async {
      final step = await session.signIn(address, password);
      result = step == SignInStep.signedIn
          ? SignInResult.signedIn
          : SignInResult.newPassword;
    });
    if (outcome == AuthOutcome.passwordResetRequired) {
      session.resetRequired(address);
      _clearOutcome();
      return SignInResult.resetRequired;
    }
    return outcome == null ? result : SignInResult.failed;
  }

  void _clearOutcome() {
    _outcome = null;
    _notify();
  }
}

/// The new password of the temporary-password step.
class NewPasswordForm extends CredentialForm {
  NewPasswordForm(super.session);

  /// Saves the new password and signs in. True on success.
  Future<bool> submit(String password, String repeat) async {
    if (!checkNewPassword(password, repeat)) return false;
    return await run(() => session.completeNewPassword(password)) == null;
  }
}

/// The two steps of a password reset.
class ResetForm extends CredentialForm {
  /// Starts at step 1, or at step 2 when [start] says the service already sent
  /// the code.
  ResetForm(super.session, {ResetStart? start})
    : _email = start?.email ?? '',
      _step = start == null ? 1 : 2,
      _requiredByService = start != null;

  String _email;
  int _step;
  bool _requiredByService;
  bool _newCodeSent = false;

  /// 1 while the email is asked for, 2 once the code was sent.
  int get step => _step;

  /// The email the code went to (as typed, trimmed).
  String get email => _email;

  /// True when the service forced the reset during a sign-in: step 2 says so.
  bool get requiredByService => _requiredByService;

  /// True after "Send a new code" worked: step 2 says so until the next
  /// action.
  bool get newCodeSent => _newCodeSent;

  /// Sends the code for [email] and moves to step 2 (also to send a new one).
  Future<bool> sendCode(String email) async {
    final address = email.trim();
    if (address.isEmpty) {
      markMissing();
      return false;
    }
    final resend = _step == 2;
    _newCodeSent = false;
    final outcome = await run(() => session.auth.requestPasswordReset(address));
    if (outcome != null) return false;
    _email = address;
    _step = 2;
    _requiredByService = false;
    _newCodeSent = resend;
    clearProblem();
    return true;
  }

  /// Goes back to step 1 (the email field).
  void backToEmail() {
    _step = 1;
    _newCodeSent = false;
    _requiredByService = false;
    clearProblem();
  }

  /// Sets the new password with the emailed code. True on success: the session
  /// then holds the banner and the email for Sign in.
  Future<bool> confirm(String code, String password, String repeat) async {
    _newCodeSent = false;
    if (code.trim().isEmpty) {
      markMissing();
      return false;
    }
    if (!checkNewPassword(password, repeat)) return false;
    final outcome = await run(
      () => session.auth.confirmPasswordReset(
        email: _email,
        code: code,
        newPassword: password,
      ),
    );
    if (outcome != null) return false;
    session.passwordChanged(_email);
    return true;
  }
}
