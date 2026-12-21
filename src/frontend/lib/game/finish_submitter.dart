/// Sends the event log of a finished play to the server until it gets a
/// definitive answer (requirements 14.6, 16.3, 16.4, 16.5).
///
/// The log and the live result are kept in memory only, until the server
/// answers or the session deadline passes. Nothing here is logged or stored.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/api_errors.dart';
import '../auth/auth_controller.dart' show Clock;
import '../auth/auth_errors.dart';
import '../scoring/models.dart';

/// The waits before the automatic retries after a network or server error.
const List<Duration> finishRetryDelays = [
  Duration(seconds: 2),
  Duration(seconds: 4),
  Duration(seconds: 8),
];

/// How long after the end of the song a session still takes its result (A12).
const Duration sessionGrace = Duration(minutes: 15);

/// Where the result of a finished play stands.
enum FinishStatus {
  /// The first attempt is running.
  saving,

  /// An attempt failed and another one is waiting or running.
  retrying,

  /// The sign-in expired: the log waits for the player to sign in again.
  signInNeeded,

  /// The server scored and stored the play.
  saved,

  /// The server did not count the play.
  rejected,

  /// The server already had a result for the session.
  alreadySaved,

  /// The session ended before the result could be saved.
  sessionEnded,

  /// Every attempt failed; the player can try again until the deadline.
  notSaved,
}

/// The result of the play of one session on its way to the server.
class FinishSubmitter extends ChangeNotifier {
  FinishSubmitter({
    required this.api,
    required this.clock,
    required this.sessionId,
    required this.deadline,
    required List<Event> events,
    required PlayResult clientResult,
  }) : _payload = (events: List.of(events), result: clientResult);

  final ApiClient api;

  /// The current time (injected so tests control it).
  final Clock clock;
  final String sessionId;

  /// When the session expires and the log is dropped.
  final DateTime deadline;

  ({List<Event> events, PlayResult result})? _payload;
  FinishStatus _status = FinishStatus.saving;
  PlayResult? _result;
  PlayRejectedReason? _reason;
  Timer? _retryTimer;
  Timer? _deadlineTimer;
  int _retries = 0;
  bool _sending = false;
  bool _deadlinePassed = false;
  bool _disposed = false;

  FinishStatus get status => _status;

  /// The number of the automatic retry in course (1 to 3), 0 before any.
  int get retryNumber => _retries;

  /// The server result, once [FinishStatus.saved].
  PlayResult? get result => _result;

  /// Why the play was not scored; null when the server named no known reason.
  PlayRejectedReason? get rejectionReason => _reason;

  /// True while the log is still kept to be sent.
  bool get holdsResult => _payload != null;

  bool get _expired => _deadlinePassed || !clock().isBefore(deadline);

  /// Makes the first attempt and arms the deadline.
  void start() {
    final left = deadline.difference(clock());
    if (!left.isNegative) _deadlineTimer = Timer(left, _onDeadline);
    unawaited(_send());
  }

  /// "Try saving again" after every retry failed.
  void tryAgain() {
    if (_status == FinishStatus.notSaved) _restart();
  }

  /// The player signed in again: the waiting log is sent.
  void signedIn() {
    if (_status == FinishStatus.signInNeeded) _restart();
  }

  /// The player closed "Sign in again" without signing in.
  void signInDismissed() {
    if (_status != FinishStatus.signInNeeded) return;
    if (_payload == null) {
      _settle(FinishStatus.sessionEnded);
    } else {
      _show(FinishStatus.notSaved);
    }
  }

  void _restart() {
    _retries = 0;
    unawaited(_send());
  }

  Future<void> _send() async {
    final payload = _payload;
    if (_sending || _disposed) return;
    if (payload == null || _expired) {
      _settle(FinishStatus.sessionEnded);
      return;
    }
    _sending = true;
    _show(_retries == 0 ? FinishStatus.saving : FinishStatus.retrying);
    try {
      // Not through `AppSession.apiCall`: an expired sign-in must keep the
      // player on the game, where the log still is.
      final result = await api.finishSession(
        sessionId: sessionId,
        events: payload.events,
        clientResult: payload.result,
      );
      if (_disposed) return;
      _result = result;
      _settle(FinishStatus.saved);
    } on SignInAgainException catch (error) {
      if (_disposed) return;
      if (error.sessionKept) {
        _failed(retry: true);
      } else {
        _show(FinishStatus.signInNeeded);
      }
    } on ApiException catch (error) {
      if (!_disposed) _answered(error);
    } finally {
      _sending = false;
    }
  }

  void _answered(ApiException error) {
    switch (error.code) {
      case ApiErrorCode.sessionNotFound || ApiErrorCode.sessionExpired:
        _settle(FinishStatus.sessionEnded);
      case ApiErrorCode.sessionFinished:
        _settle(FinishStatus.alreadySaved);
      case ApiErrorCode.playRejected:
        _reason = error.reason;
        _settle(FinishStatus.rejected);
      default:
        _failed(retry: _isPassing(error));
    }
  }

  /// A network error, a 5xx, a rate limit or an unreadable answer: asking
  /// again can work.
  bool _isPassing(ApiException error) {
    final status = error.status;
    return status == null ||
        status == 200 ||
        status == 429 ||
        status >= 500 ||
        error.code == ApiErrorCode.rateLimited;
  }

  void _failed({required bool retry}) {
    if (_expired) {
      _settle(FinishStatus.sessionEnded);
    } else if (retry && _retries < finishRetryDelays.length) {
      _retryTimer = Timer(finishRetryDelays[_retries], () {
        unawaited(_send());
      });
      _retries++;
      _show(FinishStatus.retrying);
    } else {
      _show(FinishStatus.notSaved);
    }
  }

  void _onDeadline() {
    _deadlinePassed = true;
    // A running attempt is left to its answer.
    if (_sending) return;
    if (_status == FinishStatus.signInNeeded) {
      // The dialog stays: the player still has to sign in.
      _payload = null;
    } else {
      _settle(FinishStatus.sessionEnded);
    }
  }

  /// A definitive answer: the log is dropped.
  void _settle(FinishStatus status) {
    _payload = null;
    _retryTimer?.cancel();
    _deadlineTimer?.cancel();
    _show(status);
  }

  void _show(FinishStatus status) {
    _status = status;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _payload = null;
    _retryTimer?.cancel();
    _deadlineTimer?.cancel();
    super.dispose();
  }
}
