/// The state and actions of the History screen: the lifetime total and the
/// plays, newest first, one page at a time (requirements 17.1 to 17.4, 9.2).
///
/// No widget code lives here.
library;

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/api_errors.dart';
import '../api/api_models.dart';
import '../app/app_session.dart';

/// Where the first page stands.
enum HistoryState { loading, ready, failed }

/// The state of the History screen.
///
/// A page may hold fewer than 20 plays, even none, and still be followed by
/// another one: the server hides the plays that are still in progress. Only
/// [hasMore] says whether there is more.
class HistoryController extends ChangeNotifier {
  HistoryController({required this.api, required this.session});

  final ApiClient api;
  final AppSession session;

  HistoryState _state = HistoryState.loading;
  List<PlayHistoryEntry> _entries = const [];
  int _lifetimeTotal = 0;
  String? _next;
  bool _loadingMore = false;
  bool _moreFailed = false;
  bool _refreshing = false;
  bool _refreshFailed = false;

  /// Counts the requests for the first page; only the latest one is used.
  int _loadSerial = 0;

  /// Counts the lists shown; a next page belongs to the list that asked for it.
  int _list = 0;

  bool _disposed = false;

  HistoryState get state => _state;

  /// The plays loaded so far, newest first.
  List<PlayHistoryEntry> get entries => _entries;

  /// The sum of the scores of the accepted plays, as the latest page said.
  int get lifetimeTotal => _lifetimeTotal;

  /// True while there is a next page.
  bool get hasMore => _next != null;

  /// True when the player has no plays at all.
  bool get isEmpty =>
      _state == HistoryState.ready && _entries.isEmpty && !hasMore;

  /// True while the next page is being loaded.
  bool get loadingMore => _loadingMore;

  /// True when the last try to load the next page failed.
  bool get moreFailed => _moreFailed;

  /// True while the list on screen is being refreshed.
  bool get refreshing => _refreshing;

  /// True when the last refresh of the list on screen failed: what is shown may
  /// be out of date.
  bool get refreshFailed => _refreshFailed;

  /// Loads the first page; called each time History opens (also the Retry of
  /// the error state and of a failed refresh). A list already on screen stays
  /// while the answer comes, and stays when there is none.
  Future<void> load() async {
    final serial = ++_loadSerial;
    if (_state == HistoryState.failed) {
      _state = HistoryState.loading;
      _notify();
    } else if (_state == HistoryState.ready) {
      _refreshing = true;
      _notify();
    }
    try {
      final page = await session.apiCall(api.listPlays);
      if (serial != _loadSerial) return;
      _show(page);
      _refreshFailed = false;
      _state = HistoryState.ready;
    } on ApiException catch (error) {
      if (serial != _loadSerial) return;
      if (error.code == ApiErrorCode.unauthenticated) return;
      if (_state == HistoryState.ready) {
        _refreshFailed = true;
      } else {
        _state = HistoryState.failed;
      }
    }
    _refreshing = false;
    _notify();
  }

  /// Puts the first page on top of the list. When the page ends inside the list,
  /// the plays loaded after it and their next page stay; otherwise the page
  /// replaces the list.
  void _show(PlayHistoryPage page) {
    _lifetimeTotal = page.lifetimeTotal;
    final overlap = page.next == null || page.entries.isEmpty
        ? -1
        : _entries.indexWhere((entry) => _samePlay(entry, page.entries.last));
    if (overlap >= 0) {
      _entries = List.unmodifiable([
        ...page.entries,
        ..._entries.skip(overlap + 1),
      ]);
      // Without a tail the page's own token is the one that follows it.
      if (_entries.length == page.entries.length) _next = page.next;
      return;
    }
    _list++;
    _entries = page.entries;
    _next = page.next;
    _loadingMore = false;
    _moreFailed = false;
  }

  /// One play has one start time.
  static bool _samePlay(PlayHistoryEntry a, PlayHistoryEntry b) =>
      a.startedAt == b.startedAt && a.videoId == b.videoId;

  /// Loads the next page and adds it to the list (also the Retry of a next page
  /// that failed). Ignored while one is being loaded.
  Future<void> loadMore() async {
    final next = _next;
    if (next == null || _loadingMore) return;
    final list = _list;
    _loadingMore = true;
    _moreFailed = false;
    _notify();
    try {
      final page = await session.apiCall(() => api.listPlays(next: next));
      if (list != _list) return;
      _entries = List.unmodifiable([..._entries, ...page.entries]);
      _lifetimeTotal = page.lifetimeTotal;
      _next = page.next;
    } on ApiException catch (error) {
      if (list != _list) return;
      if (error.code == ApiErrorCode.unauthenticated) return;
      _moreFailed = true;
    }
    _loadingMore = false;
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
