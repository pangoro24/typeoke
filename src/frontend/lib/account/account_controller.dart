/// The state and actions of the Account screen: the summary, voucher
/// redemption with the plan switch confirmation, sign-out and account deletion
/// (requirements 14.4, 14.5, 14.8, 14.9, 10.1, 10.3, 10.4, 5.6, 2.6).
///
/// No widget code lives here. Time comes from the injected clock. The voucher
/// code is held in memory only while a switch confirmation is pending and is
/// never logged or printed.
library;

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/api_errors.dart';
import '../api/api_models.dart';
import '../app/app_session.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_errors.dart';

DateTime _systemLocal(DateTime utc) => utc.toLocal();

/// What went wrong, in the terms the screen has a message for.
enum AccountProblem {
  /// No answer from the server.
  unreachable,

  /// Too many requests in a short time.
  rateLimited,

  /// The plan could not be read right now.
  planUnavailable,

  /// The request was not valid.
  validation,

  /// The voucher code is not valid (unknown, used or expired).
  voucherInvalid,

  /// Five wrong codes today.
  voucherAttempts,

  /// Some deletion step failed; trying again finishes it.
  deletionIncomplete,

  /// Any other answer: the generic server error.
  server,
}

/// The problem an API failure stands for.
AccountProblem problemOf(ApiException error) => switch (error.code) {
  ApiErrorCode.unreachable => AccountProblem.unreachable,
  ApiErrorCode.rateLimited => AccountProblem.rateLimited,
  ApiErrorCode.planUnavailable => AccountProblem.planUnavailable,
  ApiErrorCode.validationError => AccountProblem.validation,
  ApiErrorCode.voucherInvalid => AccountProblem.voucherInvalid,
  ApiErrorCode.voucherAttempts => AccountProblem.voucherAttempts,
  ApiErrorCode.deletionIncomplete => AccountProblem.deletionIncomplete,
  _ => AccountProblem.server,
};

/// How a redemption ended.
enum RedeemResult {
  /// The voucher was redeemed and the summary shows the new plan.
  redeemed,

  /// The voucher is for another plan than the active paid one: the player must
  /// confirm the switch ([AccountController.confirmation]).
  needsConfirmation,

  /// The request failed ([AccountController.voucherProblem]), or the session
  /// ended and the screen is going away.
  failed,
}

/// Where the summary stands.
enum SummaryState { loading, ready, failed }

/// The state of the Account screen.
class AccountController extends ChangeNotifier {
  AccountController({
    required this.api,
    required this.session,
    required this.clock,
    this.toLocal = _systemLocal,
  });

  final ApiClient api;
  final AppSession session;

  /// The current time (injected so tests control it).
  final Clock clock;

  /// Turns a UTC time into the player's local time (injected so golden images
  /// do not depend on the zone of the machine that makes them).
  final DateTime Function(DateTime utc) toLocal;

  SummaryState _summaryState = SummaryState.loading;
  Account? _account;
  AccountProblem? _summaryProblem;
  int _loadSerial = 0;

  bool _redeeming = false;
  AccountProblem? _voucherProblem;
  VoucherConfirmation? _confirmation;
  String? _pendingCode;
  VoucherRedeemed? _lastRedeemed;

  bool _todayStale = false;

  bool _deleting = false;
  bool _deleteFailed = false;
  bool _deletionMayHaveStarted = false;
  AccountProblem? _deleteProblem;
  bool _signingOut = false;
  bool _disposed = false;

  /// Where the summary stands.
  SummaryState get summaryState => _summaryState;

  /// The last summary received, kept while a newer one is fetched.
  Account? get account => _account;

  /// Why the summary could not be loaded.
  AccountProblem? get summaryProblem => _summaryProblem;

  /// True while a voucher request is running.
  bool get redeeming => _redeeming;

  /// Why the last redemption failed; cleared by the next try.
  AccountProblem? get voucherProblem => _voucherProblem;

  /// The switch the player is asked to confirm, when there is one.
  VoucherConfirmation? get confirmation => _confirmation;

  /// The plan and end date of the last redemption, for the success message.
  VoucherRedeemed? get lastRedeemed => _lastRedeemed;

  /// True when the counters (today's plays and new songs) may belong to the
  /// plan before a redemption: the screen hides them until a fresh summary
  /// arrives.
  bool get todayStale => _todayStale;

  /// What to tell the player after a failed deletion try: the network or
  /// try-later message when the request never got an answer, otherwise that the
  /// deletion is incomplete.
  AccountProblem? get deleteProblem => _deleteProblem;

  /// True while the deletion request runs.
  bool get deleting => _deleting;

  /// True when the last deletion try failed (the player can try again).
  bool get deleteFailed => _deleteFailed;

  /// True while the sign-out runs.
  bool get signingOut => _signingOut;

  /// Whole days left of the paid plan, counting a started day as a day, or
  /// null for the free plan. The server's own figure in the switch dialog is
  /// rounded down; the summary rounds up so a plan redeemed for 30 days reads
  /// "30 days left" right away.
  int? get daysLeft {
    final end = _account?.expiresAt;
    if (end == null) return null;
    final left = end.difference(clock().toUtc());
    if (left <= Duration.zero) return 0;
    return (left.inMilliseconds + Duration.millisecondsPerDay - 1) ~/
        Duration.millisecondsPerDay;
  }

  /// The next reset in the player's local time.
  DateTime? get resetsAt {
    final next = _account?.nextResetAt;
    return next == null ? null : toLocal(next);
  }

  /// Loads the summary. [silent] keeps what is on screen while the answer
  /// comes and keeps it when the call fails (a refresh in the background).
  Future<void> load({bool silent = false}) async {
    final serial = ++_loadSerial;
    if (!silent || _account == null) {
      _summaryState = SummaryState.loading;
      _summaryProblem = null;
      _notify();
    }
    try {
      final fresh = await api.getAccount();
      if (serial != _loadSerial) return;
      _account = fresh;
      _todayStale = false;
      _summaryState = SummaryState.ready;
      _summaryProblem = null;
    } on ApiException catch (error) {
      if (serial != _loadSerial) return;
      if (_account == null) {
        _summaryState = SummaryState.failed;
        _summaryProblem = problemOf(error);
      }
    } on SignInAgainException catch (error) {
      if (serial != _loadSerial) return;
      if (_endedSession(error)) return;
      if (_account == null) {
        _summaryState = SummaryState.failed;
        _summaryProblem = AccountProblem.unreachable;
      }
    }
    _notify();
  }

  /// Sends [code] (trimmed). Needs a loaded summary.
  Future<RedeemResult> redeem(String code) async {
    if (_redeeming) return RedeemResult.failed;
    _pendingCode = code.trim();
    return _redeem(confirmSwitch: false);
  }

  /// The player confirmed the switch: sends the same code again with the
  /// confirmation.
  Future<RedeemResult> confirmSwitch() async {
    if (_redeeming || _confirmation == null) return RedeemResult.failed;
    return _redeem(confirmSwitch: true);
  }

  /// The player cancelled the switch dialog; the code is forgotten.
  void cancelSwitch() {
    _confirmation = null;
    _pendingCode = null;
    _voucherProblem = null;
    _notify();
  }

  /// Forgets the error shown under the voucher field.
  void clearVoucherProblem() {
    if (_voucherProblem == null) return;
    _voucherProblem = null;
    _notify();
  }

  Future<RedeemResult> _redeem({required bool confirmSwitch}) async {
    final code = _pendingCode;
    if (code == null || code.isEmpty) return RedeemResult.failed;
    _redeeming = true;
    _voucherProblem = null;
    _notify();
    try {
      final done = await api.redeemVoucher(
        code: code,
        confirmSwitch: confirmSwitch,
      );
      await _showRedeemed(done);
      _confirmation = null;
      _pendingCode = null;
      return RedeemResult.redeemed;
    } on ApiException catch (error) {
      final needed = error.confirmation;
      if (error.code == ApiErrorCode.voucherConfirmationRequired &&
          needed != null &&
          !confirmSwitch) {
        _confirmation = needed;
        return RedeemResult.needsConfirmation;
      }
      if (!confirmSwitch) _pendingCode = null;
      _voucherProblem = problemOf(error);
      if (error.code == ApiErrorCode.unreachable) await _refreshAfterTimeout();
      return RedeemResult.failed;
    } on SignInAgainException catch (error) {
      if (!confirmSwitch) _pendingCode = null;
      if (!_endedSession(error)) {
        _voucherProblem = AccountProblem.unreachable;
        await _refreshAfterTimeout();
      }
      return RedeemResult.failed;
    } finally {
      _redeeming = false;
      _notify();
    }
  }

  /// A redemption without an answer may still have been committed by the
  /// server: look at the summary again so a changed plan shows (a second try
  /// with the same code would count as a wrong code).
  Future<void> _refreshAfterTimeout() async {
    final before = _account;
    await load(silent: true);
    final now = _account;
    if (before != null &&
        now != null &&
        (now.plan != before.plan || now.expiresAt != before.expiresAt)) {
      _voucherProblem = null;
    }
  }

  /// Shows the new plan at once, then fetches today's counters (the allowance
  /// changes with the plan), once more if the first try fails. When both fail
  /// the plan shows but the counters are hidden, not left from the old plan.
  Future<void> _showRedeemed(VoucherRedeemed done) async {
    _lastRedeemed = done;
    final before = _account;
    if (before != null) {
      _account = Account(
        plan: done.plan,
        expiresAt: done.expiresAt,
        plays: before.plays,
        resolutions: before.resolutions,
        nextResetAt: before.nextResetAt,
      );
    }
    _todayStale = true;
    for (var attempt = 0; attempt < 2 && _todayStale; attempt++) {
      try {
        _account = await api.getAccount();
        _todayStale = false;
      } on ApiException {
        // Tried once more; the plan and its end date are already shown.
      } on SignInAgainException {
        break;
      }
    }
    _summaryState = SummaryState.ready;
  }

  /// Deletes the account. True when the server deleted it; the caller then ends
  /// the session with [AppSession.accountDeleted]. On false, [deleteFailed]
  /// tells the dialog to offer "Try again" (the server finishes what is left),
  /// except when the session ended, which goes back to Sign in.
  Future<bool> deleteAccount() async {
    if (_deleting) return false;
    _deleting = true;
    _deleteFailed = false;
    _deleteProblem = null;
    _notify();
    try {
      await api.deleteAccount();
      return true;
    } on ApiException catch (error) {
      _deleteFailed = true;
      // The gateway's rate limit answers before the delete function runs.
      if (error.code != ApiErrorCode.rateLimited) {
        _deletionMayHaveStarted = true;
      }
      _deleteProblem = switch (problemOf(error)) {
        AccountProblem.unreachable => AccountProblem.unreachable,
        AccountProblem.rateLimited => AccountProblem.rateLimited,
        _ => AccountProblem.deletionIncomplete,
      };
      return false;
    } on SignInAgainException catch (error) {
      if (error.unanswered) _deletionMayHaveStarted = true;
      _deleteFailed = !_endedSession(error);
      if (_deleteFailed) {
        _deleteProblem = AccountProblem.unreachable;
      }
      return false;
    } finally {
      _deleting = false;
      _notify();
    }
  }

  /// Signs out (2.6): forgets the tokens, revokes the refresh token and shows
  /// Sign in with "You signed out."
  Future<void> signOut() async {
    if (_signingOut) return;
    _signingOut = true;
    _notify();
    try {
      await session.signOut();
    } finally {
      _signingOut = false;
      _notify();
    }
  }

  /// Handles a session that cannot continue. True when it ended for good and
  /// the app goes back to Sign in.
  bool _endedSession(SignInAgainException error) {
    if (error.sessionKept) return false;
    // Once a deletion may have started the server refuses the account for a
    // while, so the refusal is not a plain expiry.
    session.expire(accountBeingDeleted: _deletionMayHaveStarted);
    return true;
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
