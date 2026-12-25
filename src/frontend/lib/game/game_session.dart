/// One play of one song: the scoring engine, the sync clock and the typing buffer.
///
/// The session is the game logic behind the game screen (line typing and
/// playback speed, and section 5 of `docs/scoring.md`). It has no widgets and no
/// timers: the screen calls [GameSession.tick] on every frame, and the player
/// and the injected wall clock drive everything else, so a test plays a whole
/// song deterministically.
///
/// Life of a play: the player options (accents, letter case, speed) can change
/// while the play has not started; when playback starts they are fixed as the
/// play settings, the engine is created with them, and they cannot change until
/// the play ends or is discarded. The unsent text is sent by itself when it is
/// correct, with Enter, at the closing time of its line or when the video ends,
/// and is discarded by a jump. The play ends when the video ends or the playhead
/// passes the closing time of the last line; the displayed result is then the
/// `replay` of the recorded play settings and event log from the start. Leaving
/// before the end, or a video that refuses the speed, discards the play with no
/// result. Nothing is stored or sent from here.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../app/build_flags.dart';
import '../scoring/config.dart';
import '../scoring/engine.dart';
import '../scoring/models.dart';
import '../scoring/text.dart';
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
  /// [options] are the initial values of the player options (the defaults of the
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
  LineResult? _lastLineResult;
  PlayableLine? _watchedLine;
  int? _endMs;
  bool _speedRefused = false;

  /// Phase of the play.
  SessionPhase get phase => _phase;

  /// True while the game is paused or buffering (requirement 14.2).
  bool get paused => _paused;

  /// The game playhead in milliseconds.
  int get positionMs => _clock?.positionMs ?? 0;

  /// The unsent text of the current line.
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

  /// The result of the last line that was sent, null before the first. Lines
  /// that expire without a send are only in `engine.results`.
  LineResult? get lastLineResult => _lastLineResult;

  /// True once the video did not take the chosen speed: the play is then
  /// discarded, and the screen stops the video and offers to play at 1x.
  bool get speedRefused => _speedRefused;

  /// The displayed result: the replay of the recorded play; null until the
  /// play ends and after a discard.
  PlayResult? get result => _result;

  /// True when the play can be exported as a golden vector: [exportEnabled]
  /// (false in a release build) and the play has ended with a result.
  bool get canExport =>
      exportEnabled && _phase == SessionPhase.ended && _result != null;

  // ---------------------------------------------------------------- options

  /// Sets the accent option; returns false when the play is running.
  bool setAccentInsensitive(bool value) =>
      _setOptions(_options.copyWith(accentInsensitive: value));

  /// Sets the letter case option; returns false when the play is running.
  bool setCaseInsensitive(bool value) =>
      _setOptions(_options.copyWith(caseInsensitive: value));

  /// Sets the playback speed; returns false when the play is running or [pct]
  /// is not one of [speedPcts].
  bool setSpeed(int pct) =>
      speedPcts.contains(pct) && _setOptions(_options.copyWith(speedPct: pct));

  bool _setOptions(PlaySettings next) {
    if (!optionsEditable) return false;
    _options = next;
    _clock?.targetSpeedPct = next.speedPct;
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

  /// Types one character of the current line, open or still locked. Pasted text,
  /// characters beyond the limit and leading spaces or punctuation are ignored,
  /// and nothing is taken before the play starts or after it ends. Returns
  /// whether the character was taken; a text that becomes correct is sent.
  ///
  /// [offset] is the cursor, in UTF-16 units of [typedText] (the end when
  /// null). A text that is already right waits for its line to open: what is
  /// typed on top of it is ignored.
  bool type(String input, [int? offset]) =>
      _edit(() => !_waitsToBeSent() && _buffer.insert(input, offset));

  /// Deletes the unsent characters from [start] to [end] (UTF-16 units of
  /// [typedText]), or the last one when they are null; never touches a line
  /// already sent.
  bool backspace([int? start, int? end]) =>
      _edit(() => _buffer.delete(start, end));

  bool _edit(bool Function() change) {
    if (_phase != SessionPhase.playing) return false;
    final at = positionMs;
    _advance(at);
    final changed = change();
    if (changed) {
      _sendIfCorrect(at);
      notifyListeners();
    }
    _noteLineChange();
    return changed;
  }

  /// Enter: sends the unsent text as it is.
  ///
  /// Nothing happens, and the text stays, with nothing typed, before the play
  /// starts, while paused or while the current line is locked. Returns the result
  /// of the line sent by this call, or null when nothing was sent.
  LineResult? enter() {
    final engine = _engine;
    if (_phase != SessionPhase.playing ||
        engine == null ||
        _buffer.isEmpty ||
        _paused) {
      return null;
    }
    final previous = _lastLineResult;
    final at = positionMs;
    // The catch-up may already send the text.
    _advance(at);
    final line = engine.currentLine;
    if (line != null && !_buffer.isEmpty && !engine.isLocked(at)) {
      _send(line, at);
    }
    _noteLineChange();
    return identical(previous, _lastLineResult) ? null : _lastLineResult;
  }

  // ------------------------------------------------------------------- time

  /// Advances the game to the current playhead; call it on every frame. Sends
  /// what is due, expires closed lines and ends the play when it is over.
  ///
  /// Throws [StateError] if the engine refuses an event of the game or the
  /// replay rejects the recorded play: an invariant break that should not
  /// happen. The game screen must catch it (here and in the player event
  /// handlers that reach `_onSync`) and show an error state instead of crashing.
  void tick() {
    final clock = _clock;
    if (!_isOpen || clock == null) return;
    final at = clock.update();
    if (_speedRefused) {
      discard();
      return;
    }
    if (_phase != SessionPhase.playing) return;
    _advance(at);
    final end = _endMs;
    if (end != null && at > end) {
      _finish();
      return;
    }
    _noteLineChange();
  }

  /// Leaves the play before its end: no result, nothing kept (15.5).
  void discard() {
    if (!_isOpen) return;
    _phase = SessionPhase.discarded;
    _engine = null;
    _result = null;
    _paused = false;
    _buffer.clear();
    _clock?.targetSpeedPct = null;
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
    clock.targetSpeedPct = _options.speedPct;
    _syncSubscription = clock.events.listen(_onSync);
    _stateSubscription = _player.states.listen(_onPlayerState);
  }

  bool get _isOpen =>
      _phase == SessionPhase.ready || _phase == SessionPhase.playing;

  void _onSync(SyncEvent event) {
    if (!_isOpen) return;
    switch (event) {
      case SyncResumed(:final positionMs):
        _paused = false;
        if (_phase == SessionPhase.ready) {
          _start(positionMs);
        } else {
          _sendAtClosing(positionMs);
          _require(_engine?.resume(positionMs));
        }
      case SyncPaused(:final positionMs):
        if (_phase != SessionPhase.playing) return;
        _sendAtClosing(positionMs);
        _require(_engine?.pause(positionMs));
        _paused = true;
      case SyncSeek(:final fromMs, :final toMs):
        if (_phase != SessionPhase.playing) return;
        _sendAtClosing(fromMs);
        _buffer.clear();
        _require(_engine?.seek(toMs, fromMs));
      case SyncSpeedRefused():
        // Acted on by the next tick: the listeners must not reach the player
        // while the clock is still reporting.
        _speedRefused = true;
        return;
    }
    _sendIfCorrect(positionMs);
    _noteLineChange();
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
    final engine = _engine = ScoringEngine(timeline, settings, config)
      ..advanceTo(positionMs);
    _endMs = engine.playableLines.lastOrNull?.closingMs;
    _phase = SessionPhase.playing;
    _watchedLine = engine.currentLine;
  }

  /// Brings the game to the playhead [at]: first the text of a line that closed
  /// on the way is sent, then the engine advances, then a correct text of a line
  /// that opened is sent.
  void _advance(int at) {
    _sendAtClosing(at);
    _engine?.advanceTo(at);
    _sendIfCorrect(at);
  }

  /// Unsent text of a line whose closing time the playhead reached is sent with
  /// that time, before the engine sees a later one (section 5.2, rule 4).
  void _sendAtClosing(int at) {
    final line = _engine?.currentLine;
    if (!_paused && line != null && !_buffer.isEmpty && at >= line.closingMs) {
      _send(line, line.closingMs);
    }
  }

  bool _isRight(PlayableLine line, PlaySettings settings) =>
      normalize(_buffer.text, settings) == normalize(line.text, settings);

  /// True while the unsent text is right and its line is still locked.
  bool _waitsToBeSent() {
    final engine = _engine;
    final line = engine?.currentLine;
    final settings = _playSettings;
    return line != null &&
        settings != null &&
        engine!.isLocked(positionMs) &&
        _isRight(line, settings);
  }

  /// Automatic send of a correct text while its line is open.
  void _sendIfCorrect(int at) {
    final engine = _engine;
    final line = engine?.currentLine;
    final settings = _playSettings;
    if (_paused ||
        _buffer.isEmpty ||
        line == null ||
        settings == null ||
        engine!.isLocked(at) ||
        !_isRight(line, settings)) {
      return;
    }
    _send(line, at);
  }

  void _send(PlayableLine line, int t) {
    final engine = _engine!;
    _require(engine.sendLine(t, line.index, _buffer.text));
    _buffer.clear();
    _lastLineResult = engine.resultOf(line.index);
    notifyListeners();
  }

  void _finish() {
    final engine = _engine;
    final settings = _playSettings;
    if (engine == null || settings == null) return;
    if (_speedRefused) {
      discard();
      return;
    }
    // The video ended: what is still unsent counts, if its line is open.
    final at = positionMs;
    _paused = false;
    _advance(at);
    final line = engine.currentLine;
    if (line != null && !_buffer.isEmpty && !engine.isLocked(at)) {
      _send(line, at);
    }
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
    _buffer.clear();
    _clock?.targetSpeedPct = null;
    notifyListeners();
  }

  /// Notifies the listeners when the current line moved without an event of the
  /// player (a line expired).
  void _noteLineChange() {
    final line = _engine?.currentLine;
    if (!identical(line, _watchedLine)) {
      _watchedLine = line;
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
