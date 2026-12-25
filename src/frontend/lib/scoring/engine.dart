/// The scoring engine: incremental for the live game and `replay` for a recorded play.
///
/// The unit of play is the line (sections 5 to 14 of `docs/scoring.md`). The limits of
/// a line come only from the line starts; `end_ms` and the word times of the timeline
/// are ignored. The play settings are fixed for the whole play, and the speed changes
/// nothing here.
///
/// Integer bound: times are below 2^53 and every difference or sum of two of them stays
/// below 2^53; no `double` is used. See `rules.dart` for the bounds of the points.
library;

import 'dart:math' as math;

import 'config.dart';
import 'models.dart';
import 'rules.dart';
import 'text.dart';

/// A line with something to type, with the values the engine and the game need.
/// All times are song time and every limit is inclusive (sections 5.1 and 7).
class PlayableLine {
  const PlayableLine({
    required this.index,
    required this.text,
    required this.startMs,
    required this.length,
    required this.opensAtMs,
    required this.onTimeLimitMs,
    required this.closingMs,
  });

  /// Index of the line in the timeline.
  final int index;
  final String text;
  final int startMs;

  /// `Lexp`: length of the line in code points under the song normalization.
  final int length;

  /// Earliest playhead at which the line can be sent.
  final int opensAtMs;

  /// Latest playhead for ON_TIME.
  final int onTimeLimitMs;

  /// Latest playhead for LATE; the line expires after it.
  final int closingMs;
}

/// Where a line of the timeline is in the play.
enum LinePhase {
  /// Nothing to type: it is never scored.
  notPlayable,

  /// Playable and not yet the current line.
  upcoming,

  /// The next playable line to be resolved.
  current,

  /// Sent or expired; its result is available.
  resolved,
}

/// Scoring of one play, event by event.
///
/// Playable lines are resolved strictly in order, so the current line is the first
/// playable line without a result. Every event method applies the event and, when it is
/// accepted, appends it to [log]; a rejected event is returned with the index it would
/// have had in the log and is not appended (the engine stays usable: the expiries and
/// the clock check already applied are those of a real playhead). The log of an
/// engine that never returned a rejection replays to the same result as [finish].
class ScoringEngine {
  /// Builds an engine for [timeline] with the [settings] of the whole play.
  ///
  /// Throws [ArgumentError] when a line has more than [maxExpectedLineChars] code
  /// points (a caller error).
  ScoringEngine(Timeline timeline, this.settings, [this.config = defaultConfig])
    : _lineCount = timeline.lines.length {
    final playable = <(int, Line, int)>[];
    for (final (index, line) in timeline.lines.indexed) {
      if (longestFormLength(line.text) > maxExpectedLineChars) {
        throw ArgumentError(
          'line $index has more than $maxExpectedLineChars code points',
        );
      }
      final length = songLength(line.text);
      if (length > 0) playable.add((index, line, length));
    }
    for (final (position, (index, line, length)) in playable.indexed) {
      final onTime = position + 1 < playable.length
          ? playable[position + 1].$2.startMs
          : line.startMs + config.lastLineWindowMs;
      _positions[index] = position;
      _plan.add(
        PlayableLine(
          index: index,
          text: line.text,
          startMs: line.startMs,
          length: length,
          opensAtMs: line.startMs - config.leadInMs,
          onTimeLimitMs: onTime,
          closingMs: onTime + config.lateMarginMs,
        ),
      );
    }
  }

  /// The options of the play.
  final PlaySettings settings;

  /// The scoring constants of the play.
  final ScoringConfig config;

  final int _lineCount;
  final List<PlayableLine> _plan = [];
  final Map<int, int> _positions = {};
  final List<LineResult> _results = [];
  final AccuracySum _accuracySum = AccuracySum();
  final List<Event> _log = [];
  int _score = 0;
  int _combo = 0;
  int _maxCombo = 0;
  bool _seeked = false;
  int? _previousTime;

  // ------------------------------------------------------------------- reads

  /// The accepted events so far, in order.
  List<Event> get log => List.unmodifiable(_log);

  /// The playable lines of the song, in order.
  List<PlayableLine> get playableLines => List.unmodifiable(_plan);

  /// The next playable line to resolve, or null when every one has a result.
  PlayableLine? get currentLine =>
      _results.length < _plan.length ? _plan[_results.length] : null;

  /// True when a line event at [playheadMs] would be refused because the current line
  /// is still locked (before its start less the lead-in), or when there is no current
  /// line at all.
  bool isLocked(int playheadMs) {
    final line = currentLine;
    return line == null || playheadMs < line.opensAtMs;
  }

  /// Phase of the line with timeline index [lineIndex]; throws [RangeError] outside the
  /// timeline.
  LinePhase phaseOf(int lineIndex) {
    RangeError.checkValueInInterval(lineIndex, 0, _lineCount - 1, 'lineIndex');
    final position = _positions[lineIndex];
    if (position == null) {
      return LinePhase.notPlayable;
    }
    if (position < _results.length) {
      return LinePhase.resolved;
    }
    return position == _results.length ? LinePhase.current : LinePhase.upcoming;
  }

  /// Result of the resolved line with timeline index [lineIndex], or null otherwise.
  LineResult? resultOf(int lineIndex) {
    final position = _positions[lineIndex];
    return position != null && position < _results.length
        ? _results[position]
        : null;
  }

  /// Results of the resolved lines, in line order.
  List<LineResult> get results => List.unmodifiable(_results);

  /// Score so far: points and bonuses of the resolved lines.
  int get score => _score;

  /// Current combo count.
  int get combo => _combo;

  /// Highest combo count reached so far.
  int get maxCombo => _maxCombo;

  /// Average accuracy of the resolved lines in basis points (0 when none).
  int get accuracyBp => _accuracySum.averageBp(_results.length);

  /// True once a seek was applied.
  bool get seeked => _seeked;

  // ------------------------------------------------------------------ events

  /// Expires, in line order, every current line whose closing time is before
  /// [playheadMs] (section 11). It is not an event and is not logged. The playhead
  /// values given to the engine must not decrease, except through [seek].
  void advanceTo(int playheadMs) {
    while (_results.length < _plan.length &&
        playheadMs > _plan[_results.length].closingMs) {
      _resolveMiss();
    }
  }

  /// Applies the send of [text] for the line [line] at playhead [t].
  Rejection? sendLine(int t, int line, String text) =>
      _apply(LineEvent(t, line, text));

  /// Applies a pause at playhead [t]; it has no effect on the scoring.
  Rejection? pause(int t) => _apply(Pause(t));

  /// Applies a resume at playhead [t]; it has no effect on the scoring.
  Rejection? resume(int t) => _apply(Resume(t));

  /// Applies a seek from [fromMs] to [t].
  Rejection? seek(int t, int fromMs) => _apply(Seek(t, fromMs));

  /// Applies one parsed [event]; same result as the method of its kind.
  Rejection? apply(Event event) => _apply(event);

  /// Section 13, step 3. Time check first, then the expiries at the time of the event
  /// (at `max(from, t)` for a seek), then the event itself.
  Rejection? _apply(Event event) {
    final index = _log.length;
    final origin = event is Seek ? event.fromMs : event.t;
    final previous = _previousTime;
    if (previous != null && origin < previous) {
      return Rejection(RejectionReason.nonMonotonicTime, index);
    }
    _previousTime = event.t;
    advanceTo(math.max(origin, event.t));
    if (event is LineEvent && !_applyLine(event)) {
      return Rejection(RejectionReason.inconsistentWordIndex, index);
    }
    if (event is Seek) {
      _seeked = true;
    }
    _log.add(event);
    return null;
  }

  /// Returns false when the event is not for the current, unlocked line.
  bool _applyLine(LineEvent event) {
    final line = currentLine;
    if (line == null || event.line != line.index || event.t < line.opensAtMs) {
      return false;
    }
    final accuracy = lineAccuracy(line.text, event.text, settings);
    final timing = meetsAccuracyPct(accuracy, config.minAccuracyPct)
        ? lineTiming(event.t, line.onTimeLimitMs)
        : Timing.miss;
    _resolve(
      LineResult(
        line: line.index,
        timing: timing,
        accuracy: accuracy,
        points: linePoints(line.length, accuracy, timing, _combo, config),
        bonus: lineBonus(timing, accuracy, config),
      ),
    );
    return true;
  }

  /// The current line becomes a miss with accuracy (0, 1) and 0 points (11, 14.1).
  void _resolveMiss() => _resolve(
    LineResult(
      line: _plan[_results.length].index,
      timing: Timing.miss,
      accuracy: const Accuracy(0, 1),
      points: 0,
      bonus: 0,
    ),
  );

  void _resolve(LineResult result) {
    _combo = nextCombo(_combo, result.timing, result.accuracy, config);
    _maxCombo = math.max(_maxCombo, _combo);
    _results.add(result);
    _accuracySum.add(result.accuracy);
    _score += result.points + result.bonus;
  }

  // ------------------------------------------------------------------ result

  /// End of the play: every unresolved playable line is a miss, then the result
  /// (section 14). Calling it again returns an equal result.
  PlayResult finish() {
    while (_results.length < _plan.length) {
      _resolveMiss();
    }
    final count = _results.length;
    final maxBaseScore =
        config.basePointsPerChar *
        _plan.fold<int>(0, (sum, line) => sum + line.length);
    final hitLines = _results.where((r) => r.timing != Timing.miss).length;
    return PlayResult(
      settings: settings,
      score: _score,
      accuracyBp: _accuracySum.averageBp(count),
      hitRateBp: count == 0 ? 0 : roundHalfUp(10000 * hitLines, count),
      maxCombo: _maxCombo,
      rank: rankFor(_score, maxBaseScore, count, config),
      seeked: _seeked,
      scorableLines: count,
      hitLines: hitLines,
      maxBaseScore: maxBaseScore,
      lines: List.unmodifiable(_results),
    );
  }
}

/// Judges a play from its timeline, raw play settings and raw event log (section 13).
///
/// [settings] and [events] are decoded JSON values; they are validated here: settings
/// first, then the whole log (the first malformed event wins), then the events are fed
/// event by event into a fresh [ScoringEngine]. Returns the result or the first
/// rejection with the same reason and event index as the Python implementation.
ParseOutcome<PlayResult> replay(
  Timeline timeline,
  Object? settings,
  Object? events, [
  ScoringConfig config = defaultConfig,
]) {
  final parsedSettings = parsePlaySettings(settings);
  if (parsedSettings is Rejected<PlaySettings>) {
    return Rejected(parsedSettings.rejection);
  }
  final parsedEvents = parseEventLog(events, timeline.lines.length, config);
  if (parsedEvents is Rejected<List<Event>>) {
    return Rejected(parsedEvents.rejection);
  }
  final engine = ScoringEngine(
    timeline,
    (parsedSettings as Accepted<PlaySettings>).value,
    config,
  );
  for (final event in (parsedEvents as Accepted<List<Event>>).value) {
    final rejection = engine.apply(event);
    if (rejection != null) {
      return Rejected(rejection);
    }
  }
  return Accepted(engine.finish());
}
