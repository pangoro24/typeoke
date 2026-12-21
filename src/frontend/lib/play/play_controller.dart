/// The state and actions of the Play screen: the link check, the answer for it,
/// today's counters and the recently played songs (requirements 15.1 to 15.5,
/// 4.1).
///
/// No widget code lives here.
library;

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/api_errors.dart';
import '../api/api_models.dart';
import '../app/app_session.dart';
import '../auth/auth_controller.dart';
import 'url_allow_list.dart';

const int _maxRecentSongs = 10;

DateTime _systemLocal(DateTime utc) => utc.toLocal();

/// What the check of a link said.
sealed class PlayAnswer {
  const PlayAnswer();
}

/// The song can be played.
final class SongReady extends PlayAnswer {
  const SongReady(this.song);

  final SongSummary song;
}

/// The link or the song was refused, or the check failed.
final class SongRefused extends PlayAnswer {
  const SongRefused(this.code);

  final ApiErrorCode code;
}

/// Where the recently played list stands.
enum RecentState { loading, ready, failed }

/// A song of the recently played list, with its last play.
class RecentSong {
  const RecentSong({
    required this.videoId,
    required this.title,
    required this.artist,
    required this.status,
    this.score,
  });

  final String videoId;
  final String title;
  final String artist;

  /// How the last play of the song ended.
  final PlayStatus status;

  /// The score of the last play; null when it did not count.
  final int? score;
}

/// The distinct songs of [entries] (newest first), each with its last play.
List<RecentSong> _recentSongs(List<PlayHistoryEntry> entries) {
  final songs = <String, RecentSong>{};
  for (final entry in entries) {
    if (songs.length == _maxRecentSongs) break;
    songs.putIfAbsent(
      entry.videoId,
      () => RecentSong(
        videoId: entry.videoId,
        title: entry.title,
        artist: entry.artist,
        status: entry.status,
        score: entry.status == PlayStatus.accepted ? entry.score : null,
      ),
    );
  }
  return List.unmodifiable(songs.values);
}

/// The state of the Play screen.
class PlayController extends ChangeNotifier {
  PlayController({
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

  String _link = '';
  int _linkEdits = 0;
  bool _checking = false;
  String? _checkingRecentId;
  PlayAnswer? _answer;

  Account? _account;
  ApiErrorCode? _accountProblem;
  int _accountSerial = 0;

  RecentState _recentState = RecentState.loading;
  List<RecentSong> _recent = const [];
  int _recentSerial = 0;

  bool _disposed = false;

  /// The text of the link field, kept whatever the answer is.
  String get link => _link;

  /// True while a song is being checked; other checks are ignored.
  bool get checking => _checking;

  /// The recent song being checked, when the check comes from its row.
  String? get checkingRecentId => _checkingRecentId;

  /// The answer to show, when there is one.
  PlayAnswer? get answer => _answer;

  /// The last account summary received.
  Account? get account => _account;

  /// Why the last account summary could not be loaded.
  ApiErrorCode? get accountProblem => _accountProblem;

  /// The next reset in the player's local time.
  DateTime? get resetsAt {
    final next = _account?.nextResetAt;
    return next == null ? null : toLocal(next);
  }

  /// True when today's plays are used up.
  bool get noPlaysLeft => today?.plays.left == 0;

  /// True when no new song can be checked today.
  bool get newSongLimitReached => today?.resolutions.left == 0;

  /// The summary while its counters are current: after its reset time they
  /// belong to the day before.
  Account? get today {
    final account = _account;
    if (account == null) return null;
    return clock().toUtc().isBefore(account.nextResetAt) ? account : null;
  }

  /// True when a song is ready and it can be played. Without a summary the
  /// server decides when the session starts.
  bool get canPlay => _answer is SongReady && !noPlaysLeft;

  /// Where the recently played list stands.
  RecentState get recentState => _recentState;

  /// Up to 10 distinct songs of the latest history page, newest first.
  List<RecentSong> get recent => _recent;

  /// Loads the summary and the recently played songs; called each time Play
  /// opens. What is already on screen stays until the new answer arrives.
  Future<void> load() => Future.wait([_loadAccount(), loadRecent()]);

  /// Loads the recently played songs (also the Retry of that section).
  Future<void> loadRecent() async {
    final serial = ++_recentSerial;
    if (_recentState == RecentState.failed) {
      _recentState = RecentState.loading;
      _notify();
    }
    try {
      final page = await session.apiCall(api.listPlays);
      if (serial != _recentSerial) return;
      _recent = _recentSongs(page.entries);
      _recentState = RecentState.ready;
    } on ApiException catch (error) {
      if (serial != _recentSerial) return;
      if (error.code == ApiErrorCode.unauthenticated) return;
      if (_recentState != RecentState.ready) _recentState = RecentState.failed;
    }
    _notify();
  }

  /// The player changed the link field: the old answer is hidden, and the
  /// answer of a check still running will not be shown.
  void editLink(String text) {
    if (text == _link) return;
    _link = text;
    _linkEdits++;
    _answer = null;
    _notify();
  }

  /// Shows the invalid link message, for an address that asks for a song with
  /// an invalid video id.
  void showInvalidLink() {
    _answer = const SongRefused(ApiErrorCode.invalidUrl);
    _notify();
  }

  /// Checks the link of the field, without the spaces around it that a paste
  /// often brings. A link outside the allow-list is refused without a request.
  Future<void> check() async {
    if (_checking) return;
    final url = _link.trim();
    if (parseVideoId(url) == null) return showInvalidLink();
    final edits = _linkEdits;
    final song = await _resolve(url);
    if (song != null && edits == _linkEdits) {
      _answer = SongReady(song);
      _notify();
    }
    await _reloadAfterCheck();
  }

  /// Checks the song of a recent row. The song to open in the game, or null
  /// when it was refused or another check is running.
  Future<SongSummary?> openRecent(String videoId) async {
    if (_checking) return null;
    final song = await _resolve('https://youtu.be/$videoId', recentId: videoId);
    // An opened song leaves Play, which loads again when it is back.
    if (song == null) await _reloadAfterCheck();
    return song;
  }

  /// Resolves [url]. A refusal becomes the answer, unless the link field
  /// changed meanwhile.
  Future<SongSummary?> _resolve(String url, {String? recentId}) async {
    final edits = _linkEdits;
    _checking = true;
    _checkingRecentId = recentId;
    _answer = null;
    _notify();
    try {
      return await session.apiCall(() => api.resolveSong(url));
    } on ApiException catch (error) {
      if (error.code != ApiErrorCode.unauthenticated && edits == _linkEdits) {
        _answer = SongRefused(error.code);
      }
      return null;
    } finally {
      _checking = false;
      _checkingRecentId = null;
      _notify();
    }
  }

  /// A check can use one of today's new songs.
  Future<void> _reloadAfterCheck() async {
    if (session.signedIn) await _loadAccount();
  }

  Future<void> _loadAccount() async {
    final serial = ++_accountSerial;
    try {
      final fresh = await session.apiCall(api.getAccount);
      if (serial != _accountSerial) return;
      _account = fresh;
      _accountProblem = null;
    } on ApiException catch (error) {
      if (serial != _accountSerial) return;
      if (error.code == ApiErrorCode.unauthenticated) return;
      _accountProblem = error.code;
    }
    _notify();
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
