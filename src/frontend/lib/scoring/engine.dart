/// The scoring engine: incremental for the live game and `replay` for a recorded play.
///
/// Mirror of the step API of `typeoke_core/scoring.py` (`start_replay`, `advance_to`,
/// `step`, `finish`, `score_play`; sections 11 to 14 of `docs/scoring.md`). The timeline
/// arrives with its expected times already present: there is no word-time rule here
/// (9.10). The play settings are fixed for the whole play (Amendment 1, 18.3).
///
/// Integer bound: times are below 2^53 and every difference or sum of two of them stays
/// below 2^53; no `double` is used. See `rules.dart` for the bounds of the points.
library;

import 'dart:math' as math;

import 'config.dart';
import 'models.dart';
import 'rules.dart';
import 'text.dart';

/// A scorable word of the timeline with the values the engine needs.
class ExpectedWord {
  const ExpectedWord({
    required this.index,
    required this.line,
    required this.text,
    required this.expectedMs,
    required this.lineStartMs,
    required this.length,
  });

  /// Global word index in the timeline (scorable or not).
  final int index;

  /// Index of the line of the word.
  final int line;
  final String text;
  final int expectedMs;
  final int lineStartMs;

  /// `Lexp`: length of the word in code points under the song normalization.
  final int length;
}

/// Where a word of the timeline is in the play.
enum WordPhase {
  /// The word normalizes to empty: it is never scored.
  notScorable,

  /// Scorable and not yet the current word.
  upcoming,

  /// The next scorable word to be resolved.
  current,

  /// Resolved by a commit or an expiry; its result is available.
  resolved,
}

/// Scoring of one play, event by event.
///
/// Scorable words are resolved strictly in order, so the current word is the first
/// scorable word without a result. Every event method applies the event and, when it is
/// accepted, appends it to [log]; a rejected event is returned with the index it would
/// have had in the log and is not appended (the engine stays usable: the expiries and
/// the clock check already applied are those of a real playhead). The log of an
/// engine that never returned a rejection replays to the same result as [finish].
class ScoringEngine {
  /// Builds an engine for [timeline] with the [settings] of the whole play.
  ///
  /// Throws [ArgumentError] when a scorable word has no expected time or a word has more
  /// than [maxExpectedWordChars] code points (caller errors).
  ScoringEngine(
    Timeline timeline,
    this.settings, [
    this.config = defaultConfig,
  ]) {
    var index = 0;
    for (final (lineIndex, line) in timeline.lines.indexed) {
      final first = _plan.length;
      for (final word in line.words) {
        if (longestFormLength(word.text) > maxExpectedWordChars) {
          throw ArgumentError(
            'word $index has more than $maxExpectedWordChars code points',
          );
        }
        final length = songLength(word.text);
        if (length > 0) {
          final expected = word.expectedMs;
          if (expected == null) {
            throw ArgumentError('scorable word $index has no expected time');
          }
          _positions[index] = _plan.length;
          _plan.add(
            ExpectedWord(
              index: index,
              line: lineIndex,
              text: word.text,
              expectedMs: expected,
              lineStartMs: line.startMs,
              length: length,
            ),
          );
        }
        index++;
      }
      _lineEnds.add(_plan.length);
      _lineStarts.add(first);
    }
    _wordCount = index;
  }

  /// The comparison options of the play.
  final PlaySettings settings;

  /// The scoring constants of the play.
  final ScoringConfig config;

  final List<ExpectedWord> _plan = [];
  final Map<int, int> _positions = {};
  final List<int> _lineStarts = [];
  final List<int> _lineEnds = [];
  late final int _wordCount;

  final List<WordResult> _results = [];
  final Map<int, int> _bonuses = {};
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

  /// The next scorable word to resolve, or null when every scorable word has a result.
  ExpectedWord? get currentWord =>
      _results.length < _plan.length ? _plan[_results.length] : null;

  /// True when a commit at [playheadMs] would be refused because the current word is
  /// still locked (before its line starts, less the lead-in), or when there is no
  /// current word at all.
  bool isLocked(int playheadMs) {
    final word = currentWord;
    return word == null || _isBeforeLeadIn(word, playheadMs);
  }

  /// Phase of the word with global index [wordIndex]; throws [RangeError] outside the
  /// timeline.
  WordPhase phaseOf(int wordIndex) {
    RangeError.checkValueInInterval(wordIndex, 0, _wordCount - 1, 'wordIndex');
    final position = _positions[wordIndex];
    if (position == null) {
      return WordPhase.notScorable;
    }
    if (position < _results.length) {
      return WordPhase.resolved;
    }
    return position == _results.length ? WordPhase.current : WordPhase.upcoming;
  }

  /// Result of the resolved word with global index [wordIndex], or null otherwise.
  WordResult? resultOf(int wordIndex) {
    final position = _positions[wordIndex];
    return position != null && position < _results.length
        ? _results[position]
        : null;
  }

  /// Results of the resolved words, in word order.
  List<WordResult> get results => List.unmodifiable(_results);

  /// Score so far: points of the resolved words plus the bonuses of the finished lines.
  int get score => _score;

  /// Current combo count.
  int get combo => _combo;

  /// Highest combo count reached so far.
  int get maxCombo => _maxCombo;

  /// Average accuracy of the resolved words in basis points (0 when none).
  int get accuracyBp => _accuracySum.averageBp(_results.length);

  /// True once a seek was applied.
  bool get seeked => _seeked;

  // ------------------------------------------------------------------ events

  /// Expires, in word order, every current word more than `miss_window_ms` late at
  /// [playheadMs] (section 11). It is not an event and is not logged. The playhead
  /// values given to the engine must not decrease, except through [seek].
  void advanceTo(int playheadMs) {
    while (_results.length < _plan.length &&
        playheadMs - _plan[_results.length].expectedMs > config.missWindowMs) {
      _resolveMiss();
    }
  }

  /// Applies a commit of [text] for the word [word] at playhead [t].
  Rejection? commit(int t, int word, String text) =>
      _apply(Commit(t, word, text));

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
    if (event is Commit && !_applyCommit(event)) {
      return Rejection(RejectionReason.inconsistentWordIndex, index);
    }
    if (event is Seek) {
      _seeked = true;
    }
    _log.add(event);
    return null;
  }

  bool _isBeforeLeadIn(ExpectedWord word, int playheadMs) =>
      playheadMs < word.lineStartMs - config.leadInMs;

  /// Returns false when the commit is not for the current, unlocked word.
  bool _applyCommit(Commit commit) {
    final word = currentWord;
    if (word == null ||
        commit.word != word.index ||
        _isBeforeLeadIn(word, commit.t)) {
      return false;
    }
    final accuracy = wordAccuracy(word.text, commit.text, settings);
    final tier = commitTier(commit.t - word.expectedMs, accuracy, config);
    final points = wordPoints(word.length, accuracy, tier, _combo, config);
    _resolve(
      WordResult(
        word: word.index,
        tier: tier,
        accuracy: accuracy,
        points: points,
      ),
      nextCombo(_combo, tier, accuracy, config),
    );
    return true;
  }

  /// The current word becomes a miss with accuracy (0, 1) and 0 points (sections 11, 14.1).
  void _resolveMiss() {
    final word = _plan[_results.length];
    _resolve(
      WordResult(
        word: word.index,
        tier: Tier.miss,
        accuracy: const Accuracy(0, 1),
        points: 0,
      ),
      0,
    );
  }

  /// Records the result of the current word, sets the combo and decides the line bonus
  /// when the word is the last scorable word of its line.
  void _resolve(WordResult result, int combo) {
    final position = _results.length;
    final line = _plan[position].line;
    _results.add(result);
    _accuracySum.add(result.accuracy);
    _score += result.points;
    _combo = combo;
    _maxCombo = math.max(_maxCombo, combo);
    if (position == _lineEnds[line] - 1) {
      final bonus = lineBonus(_results.sublist(_lineStarts[line]), config);
      _bonuses[line] = bonus;
      _score += bonus;
    }
  }

  // ------------------------------------------------------------------ result

  /// End of the play: every unresolved scorable word is a miss, then the result
  /// (section 14). Calling it again returns an equal result.
  PlayResult finish() {
    while (_results.length < _plan.length) {
      _resolveMiss();
    }
    final count = _results.length;
    final maxBaseScore =
        config.basePointsPerChar *
        _plan.fold<int>(0, (sum, w) => sum + w.length);
    final hitWords = _results.where((r) => r.tier != Tier.miss).length;
    return PlayResult(
      settings: settings,
      score: _score,
      accuracyBp: _accuracySum.averageBp(count),
      hitRateBp: count == 0 ? 0 : roundHalfUp(10000 * hitWords, count),
      maxCombo: _maxCombo,
      rank: rankFor(_score, maxBaseScore, count, config),
      seeked: _seeked,
      scorableWords: count,
      hitWords: hitWords,
      maxBaseScore: maxBaseScore,
      lines: List.unmodifiable([
        for (var line = 0; line < _lineStarts.length; line++) _lineResult(line),
      ]),
    );
  }

  LineResult _lineResult(int line) {
    final words = _results.sublist(_lineStarts[line], _lineEnds[line]);
    return LineResult(
      line: line,
      points: words.fold<int>(0, (sum, w) => sum + w.points),
      bonus: _bonuses[line] ?? 0,
      words: List.unmodifiable(words),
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
  final parsedEvents = parseEventLog(events, timeline.wordCount, config);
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
