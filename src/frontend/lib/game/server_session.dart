/// The server side of one game of a resolved song: the song, today's counters
/// and the session that counts a play (requirements 16.1, 16.2, 16.8).
///
/// A session is started only when [ServerSession.start] is called; opening the
/// song counts nothing. No widget code lives here, and nothing is logged or
/// stored.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/api_errors.dart';
import '../api/api_models.dart';
import '../app/app_session.dart';
import '../auth/auth_controller.dart';
import '../scoring/models.dart';
import 'finish_submitter.dart';

/// Waited after the reset time before the counters are read again.
const Duration _resetMargin = Duration(seconds: 1);

DateTime _systemLocal(DateTime utc) => utc.toLocal();

/// The server session of the game of the song [videoId].
class ServerSession extends ChangeNotifier {
  ServerSession({
    required this.api,
    required this.session,
    required this.clock,
    required this.videoId,
    this.toLocal = _systemLocal,
  });

  final ApiClient api;
  final AppSession session;

  /// The current time (injected so tests control it).
  final Clock clock;
  final String videoId;

  /// Turns a UTC time into the player's local time.
  final DateTime Function(DateTime utc) toLocal;

  SongSummary? _song;
  ApiErrorCode? _songProblem;
  Account? _account;
  int _accountSerial = 0;
  bool _starting = false;
  ApiErrorCode? _refusal;
  String? _sessionId;
  DateTime? _deadline;
  FinishSubmitter? _finish;
  Timer? _resetTimer;
  bool _disposed = false;

  /// The song, once the check answered.
  SongSummary? get song => _song;

  /// Why the song cannot be opened.
  ApiErrorCode? get songProblem => _songProblem;

  /// The last account summary received.
  Account? get account => _account;

  /// The summary while its counters are current (before its reset time).
  Account? get today {
    final account = _account;
    if (account == null) return null;
    return clock().toUtc().isBefore(account.nextResetAt) ? account : null;
  }

  /// The next reset in the player's local time.
  DateTime? get resetsAt {
    final next = _account?.nextResetAt;
    return next == null ? null : toLocal(next);
  }

  /// True while the session start is being asked.
  bool get starting => _starting;

  /// Why the last start was refused.
  ApiErrorCode? get refusal => _refusal;

  /// The id of the started session, which counted one play; the finish of the
  /// play is sent with it.
  String? get sessionId => _sessionId;

  /// True once a session was started.
  bool get started => _sessionId != null;

  /// The result of the finished play on its way to the server; null before
  /// [submitFinish].
  FinishSubmitter? get finish => _finish;

  /// True when the current counters have no play left, so another one cannot
  /// be started after this one.
  bool get noMorePlays => today?.plays.left == 0;

  /// True when today's plays are used up, the reset time is known and no
  /// session is running. A daily limit refusal without current counters allows
  /// asking again, since nothing could enable Start later.
  bool get noPlaysLeft {
    final current = today;
    if (current == null || started) return false;
    return _refusal == ApiErrorCode.dailyLimit || current.plays.left == 0;
  }

  /// True when asking again cannot work: no plays left, or the song has to be
  /// checked again from Play.
  bool get blocked => noPlaysLeft || _refusal == ApiErrorCode.songNotResolved;

  /// Checks the song (a cached song costs and counts nothing) and reads
  /// today's counters.
  Future<void> open() => Future.wait([_loadSong(), _loadAccount()]);

  /// Starts the session, which counts one play. Null when it was refused (see
  /// [refusal]), or when nothing was asked because a start is already running,
  /// a session exists or [blocked] is true.
  Future<SessionStarted?> start(PlaySettings settings) async {
    final song = _song;
    if (song == null || _starting || started || blocked) return null;
    _starting = true;
    _refusal = null;
    _notify();
    try {
      final result = await session.apiCall(
        () => api.startSession(videoId: song.videoId, settings: settings),
      );
      _sessionId = result.sessionId;
      _deadline = clock().add(
        Duration(seconds: song.durationSeconds) + sessionGrace,
      );
      _countPlay();
      return result;
    } on ApiException catch (error) {
      if (error.code == ApiErrorCode.unauthenticated) return null;
      // The daily limit message names the plan, its allowance and the reset.
      if (error.code == ApiErrorCode.dailyLimit) await _loadAccount();
      _refusal = error.code;
      _scheduleReset();
      return null;
    } finally {
      _starting = false;
      _notify();
    }
  }

  /// Sends the event log of the finished play of the started session (see
  /// [finish]); this object notifies the changes of its state.
  void submitFinish({
    required List<Event> events,
    required PlayResult clientResult,
  }) {
    final sessionId = _sessionId;
    final deadline = _deadline;
    if (sessionId == null || deadline == null || _finish != null) return;
    _finish =
        FinishSubmitter(
            api: api,
            clock: clock,
            sessionId: sessionId,
            deadline: deadline,
            events: events,
            clientResult: clientResult,
          )
          ..addListener(_notify)
          ..start();
    _notify();
  }

  /// Forgets the session of the finished play, so the next start counts a new
  /// one, and reads the counters again.
  void reset() {
    _finish?.dispose();
    _finish = null;
    _sessionId = null;
    _refusal = null;
    _notify();
    unawaited(_loadAccount());
  }

  Future<void> _loadSong() async {
    try {
      _song = await session.apiCall(
        () => api.resolveSong('https://youtu.be/$videoId'),
      );
    } on ApiException catch (error) {
      if (error.code == ApiErrorCode.unauthenticated) return;
      _songProblem = error.code;
    }
    _notify();
  }

  /// Counts the started play in the summary held, so the results can say what
  /// is left without asking.
  void _countPlay() {
    final account = _account;
    if (account == null) return;
    final plays = account.plays;
    _account = Account(
      plan: account.plan,
      expiresAt: account.expiresAt,
      plays: PlaysToday(
        used: plays.used + 1,
        allowance: plays.allowance,
        left: plays.left > 0 ? plays.left - 1 : 0,
      ),
      resolutions: account.resolutions,
      nextResetAt: account.nextResetAt,
    );
    _accountSerial++;
    _scheduleReset();
  }

  /// Without a summary the screen shows no counter and the server decides.
  Future<void> _loadAccount() async {
    // A read that found the sign-in expired would leave the game, and with it
    // the result that is still to be sent.
    if (_finish?.holdsResult ?? false) return;
    final serial = ++_accountSerial;
    try {
      final fresh = await session.apiCall(api.getAccount);
      if (serial != _accountSerial) return;
      _account = fresh;
      _scheduleReset();
      _notify();
    } on ApiException {
      return;
    }
  }

  /// With no plays left, Start is enabled again after the reset time.
  void _scheduleReset() {
    _resetTimer?.cancel();
    final next = _account?.nextResetAt;
    if (_disposed || next == null || !(noPlaysLeft || noMorePlays)) return;
    final wait = next.difference(clock().toUtc());
    if (wait.isNegative) return;
    _resetTimer = Timer(wait + _resetMargin, _onReset);
  }

  void _onReset() {
    if (_refusal == ApiErrorCode.dailyLimit) _refusal = null;
    _notify();
    unawaited(_loadAccount());
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _finish?.dispose();
    _resetTimer?.cancel();
    super.dispose();
  }
}
