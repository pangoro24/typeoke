/// One play of one song: the scoring engine, the sync clock and the typing buffer.
///
/// The session is the game logic behind the game screen (requirements 13, 14,
/// 15 and 18). It has no widgets and no timers: the screen calls [tick] on
/// every frame, and the player and the injected wall clock drive everything
/// else, so a test plays a whole song deterministically.
///
/// Life of a play (Amendment 1): the two player options can change while the
/// play has not started; when playback starts they are fixed as the play
/// settings, the engine is created with them, and they cannot change until the
/// play ends or is discarded (18.2, 18.3). The play ends when the video ends or
/// the playhead passes the end of the last line by more than the miss window;
/// the displayed result is then the `replay` of the recorded play settings and
/// event log from the start (15.3, 18.4). Leaving before the end discards the
/// play with no result. Nothing is stored or sent (15.6, 18.6).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app/build_flags.dart';
import '../scoring/config.dart';
import '../scoring/engine.dart';
import '../scoring/models.dart';
import 'player_clock.dart';
import 'sync_clock.dart';
import 'typing_buffer.dart';

/// Where a session is in the life of one play.
enum SessionPhase {
  /// The play has not started: no event recorded, options can change.
  ready,

  /// Playback started and the play is running (or paused).
  playing,

  /// The play ended and [GameSession.result] is available.
  ended,

  /// The player left before the end: no result.
  discarded,
}

/// A play of [timeline] followed through [player].
class GameSession extends ChangeNotifier {
  /// Creates a session in the [SessionPhase.ready] phase.
  ///
  /// [options] are the initial values of the two options (the defaults of the
  /// configuration when null, A33). [exportEnabled] defaults to the
  /// development flag, so it is false in a release build.
  GameSession({
    required Timeline this._timeline,
    required this._player,
    required this._nowMs,
    PlaySettings? options,
    this.config = defaultConfig,
    this.exportEnabled = developmentBuild,
  }) : _options = options ?? _defaultOptions(config),
       _buffer = TypingBuffer(maxChars: config.maxTypedChars) {
    _follow();
  }

  /// Creates a session without a song timeline yet: the player is not followed
  /// and nothing can start until [begin] (a game with a server session).
  GameSession.awaiting({
    required this._player,
    required this._nowMs,
    PlaySettings? options,
    this.config = defaultConfig,
    this.exportEnabled = developmentBuild,
  }) : _options = options ?? _defaultOptions(config),
       _buffer = TypingBuffer(maxChars: config.maxTypedChars);

  static PlaySettings _defaultOptions(ScoringConfig config) => PlaySettings(
    accentInsensitive: config.defaultAccentInsensitive,
    caseInsensitive: config.defaultCaseInsensitive,
  );

  final PlayerClock _player;
  final int Function() _nowMs;
  Timeline? _timeline;

  /// The song being played; empty while [awaitingTimeline].
  Timeline get timeline => _timeline ?? const Timeline([]);

  /// True until a session made with [GameSession.awaiting] receives its song.
  bool get awaitingTimeline => _timeline == null;

  /// The scoring constants of the play.
  final ScoringConfig config;

  /// Whether [exportJson] works; false in a release build.
  final bool exportEnabled;

  final TypingBuffer _buffer;
  SyncClock? _clock;
  StreamSubscription<SyncEvent>? _syncSubscription;
  StreamSubscription<PlayerState>? _stateSubscription;

  PlaySettings _options;
  bool _optionsFixed = false;
  PlaySettings? _playSettings;
  ScoringEngine? _engine;
  SessionPhase _phase = SessionPhase.ready;
  bool _paused = false;
  PlayResult? _result;
  WordResult? _lastWordResult;
  ExpectedWord? _watchedWord;

  /// Phase of the play.
  SessionPhase get phase => _phase;

  /// True while the game is paused or buffering (requirement 14.2).
  bool get paused => _paused;

  /// The game playhead in milliseconds.
  int get positionMs => _clock?.positionMs ?? 0;

  /// The text typed for the current word.
  String get typedText => _buffer.text;

  /// The scoring engine of the running or finished play; null before the
  /// start and after a discard. Read-only use: the session feeds it.
  ScoringEngine? get engine => _engine;

  /// The options as chosen so far (before the start) or as used by the play.
  PlaySettings get options => _options;

  /// The play settings fixed when playback started; null before that.
  PlaySettings? get playSettings => _playSettings;

  /// True while the options can be changed (18.2, 18.3): before the start and,
  /// as 18.3 is written, again after the play ends or is discarded. After the
  /// end [options] can differ from what the play used, so the results view
  /// must read [playSettings] (or `result.settings`), never [options] (18.5).
  bool get optionsEditable => !_optionsFixed && _phase != SessionPhase.playing;

  /// The result of the last word the player committed, null before the first.
  WordResult? get lastWordResult => _lastWordResult;

  /// The displayed result: the replay of the recorded play; null until the
  /// play ends and after a discard.
  PlayResult? get result => _result;

  /// True when the play can be exported as a golden vector: [exportEnabled]
  /// (false in a release build) and the play has ended with a result.
  bool get canExport =>
      exportEnabled && _phase == SessionPhase.ended && _result != null;

  // ---------------------------------------------------------------- options

  /// Sets the accent option; returns false when the play is running.
  bool setAccentInsensitive(bool value) => _setOptions(
    PlaySettings(
      accentInsensitive: value,
      caseInsensitive: _options.caseInsensitive,
    ),
  );

  /// Sets the letter case option; returns false when the play is running.
  bool setCaseInsensitive(bool value) => _setOptions(
    PlaySettings(
      accentInsensitive: _options.accentInsensitive,
      caseInsensitive: value,
    ),
  );

  bool _setOptions(PlaySettings next) {
    if (!optionsEditable) return false;
    _options = next;
    notifyListeners();
    return true;
  }

  // ------------------------------------------------------------------ begin

  /// Gives a session made with [GameSession.awaiting] the [timeline] and the
  /// [settings] its server session fixed; from now on the player is followed
  /// and the options cannot change.
  void begin(Timeline timeline, PlaySettings settings) {
    if (!awaitingTimeline || _phase != SessionPhase.ready) return;
    _timeline = timeline;
    _options = settings;
    _optionsFixed = true;
    _follow();
    notifyListeners();
  }

  // ----------------------------------------------------------------- typing

  /// Types one character; pasted text and characters beyond the limit are
  /// ignored, and nothing is taken before the play starts or after it ends.
  /// Returns whether the character was taken.
  bool type(String input) {
    if (_phase != SessionPhase.playing) return false;
    final taken = _buffer.append(input);
    if (taken) notifyListeners();
    return taken;
  }

  /// Deletes the last typed character; never touches a committed word.
  bool backspace() {
    if (_phase != SessionPhase.playing) return false;
    final deleted = _buffer.backspace();
    if (deleted) notifyListeners();
    return deleted;
  }

  /// Space or Enter: commits the typed text to the current word.
  ///
  /// Nothing happens, and the typed text stays, with an empty buffer (6.9),
  /// before the play starts, while paused or while the current word is locked
  /// before the lead-in of its line (A30). Returns the result of the word, or
  /// null when nothing was committed.
  WordResult? commit() {
    final engine = _engine;
    if (_phase != SessionPhase.playing ||
        engine == null ||
        _buffer.isEmpty ||
        _paused) {
      return null;
    }
    final at = positionMs;
    engine.advanceTo(at);
    final word = engine.currentWord;
    if (word == null || engine.isLocked(at)) {
      _noteWordChange();
      return null;
    }
    _require(engine.commit(at, word.index, _buffer.text));
    _buffer.clear();
    _lastWordResult = engine.resultOf(word.index);
    _noteWordChange();
    notifyListeners();
    return _lastWordResult;
  }

  // ------------------------------------------------------------------- time

  /// Advances the game to the current playhead; call it on every frame.
  /// Expires late words (catch-up) and ends the play when it is over.
  ///
  /// Throws [StateError] if the engine refuses an event of the game or the
  /// replay rejects the recorded play: an invariant break that should not
  /// happen. The game screen must catch it (here and in the player event
  /// handlers that reach `_onSync`) and show an error state instead of crashing.
  void tick() {
    final clock = _clock;
    if (!_isOpen || clock == null) return;
    final at = clock.update();
    final engine = _engine;
    if (_phase != SessionPhase.playing || engine == null) return;
    engine.advanceTo(at);
    final lines = timeline.lines;
    if (lines.isNotEmpty && at > lines.last.endMs + config.missWindowMs) {
      _finish();
      return;
    }
    _noteWordChange();
  }

  /// Leaves the play before its end: no result, nothing kept (15.5).
  void discard() {
    if (!_isOpen) return;
    _phase = SessionPhase.discarded;
    _engine = null;
    _result = null;
    _paused = false;
    _buffer.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    discard();
    unawaited(_syncSubscription?.cancel());
    unawaited(_stateSubscription?.cancel());
    _clock?.dispose();
    super.dispose();
  }

  // ----------------------------------------------------------------- export

  /// The finished play as a golden vector JSON text (section 17 of
  /// `docs/scoring.md`): timeline, play settings, event log and the displayed
  /// result as the expected result. Null in a release build or before the end.
  String? exportJson({
    String name = 'exported-play',
    String description = 'A play recorded by the game and exported for review.',
  }) {
    if (!exportEnabled) return null;
    final engine = _engine;
    final settings = _playSettings;
    final result = _result;
    if (!canExport || engine == null || settings == null || result == null) {
      return null;
    }
    final canonical = defaultConfig.toMap();
    final own = config.toMap();
    final vector = <String, Object?>{
      'name': name,
      'description': description,
      'config': own,
      'overrides': {
        for (final entry in own.entries)
          if (canonical[entry.key] != entry.value) entry.key: entry.value,
      },
      'timeline': timelineToJson(timeline),
      'settings': playSettingsToJson(settings),
      'events': eventLogToJson(engine.log),
      'expected': {'result': resultToJson(result)},
    };
    return '${const JsonEncoder.withIndent('  ').convert(vector)}\n';
  }

  // --------------------------------------------------------------- internal

  void _follow() {
    final clock = _clock = SyncClock(_player, _nowMs);
    _syncSubscription = clock.events.listen(_onSync);
    _stateSubscription = _player.states.listen(_onPlayerState);
  }

  bool get _isOpen =>
      _phase == SessionPhase.ready || _phase == SessionPhase.playing;

  void _onSync(SyncEvent event) {
    if (!_isOpen) return;
    switch (event) {
      case SyncResumed(:final positionMs):
        if (_phase == SessionPhase.ready) {
          _start(positionMs);
        } else {
          _require(_engine?.resume(positionMs));
        }
        _paused = false;
      case SyncPaused(:final positionMs):
        if (_phase != SessionPhase.playing) return;
        _require(_engine?.pause(positionMs));
        _paused = true;
      case SyncSeek(:final fromMs, :final toMs):
        if (_phase != SessionPhase.playing) return;
        _require(_engine?.seek(toMs, fromMs));
    }
    _noteWordChange();
    notifyListeners();
  }

  void _onPlayerState(PlayerState state) {
    if (state == PlayerState.ended && _phase == SessionPhase.playing) {
      _finish();
    }
  }

  void _start(int positionMs) {
    final settings = _options;
    _playSettings = settings;
    _engine = ScoringEngine(timeline, settings, config)..advanceTo(positionMs);
    _phase = SessionPhase.playing;
    _watchedWord = _engine?.currentWord;
  }

  void _finish() {
    final engine = _engine;
    final settings = _playSettings;
    if (engine == null || settings == null) return;
    final outcome = replay(
      timeline,
      playSettingsToJson(settings),
      eventLogToJson(engine.log),
      config,
    );
    if (outcome is! Accepted<PlayResult>) {
      throw StateError('the recorded play was rejected by the replay');
    }
    _result = outcome.value;
    _phase = SessionPhase.ended;
    _paused = false;
    _buffer.clear();
    notifyListeners();
  }

  /// Notifies the listeners when the current word moved without an event of
  /// the player (a word expired).
  void _noteWordChange() {
    final word = _engine?.currentWord;
    if (!identical(word, _watchedWord)) {
      _watchedWord = word;
      notifyListeners();
    }
  }

  void _require(Rejection? rejection) {
    if (rejection != null) {
      throw StateError(
        'the engine refused an event of the game: ${rejection.reason.wire}',
      );
    }
  }
}
