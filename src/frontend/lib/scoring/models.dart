/// Data shapes of the scoring rules and their strict parsing of decoded JSON.
///
/// Mirror of `typeoke_core/models.py`; shapes are those of sections 14 to 16 of
/// `docs/scoring.md`. A malformed event log or play settings value is a rejection
/// returned as a value ([Rejected]), never thrown; a timeline, a result or a
/// rejection that does not have the documented shape is a caller error and throws
/// [FormatException] (the counterpart of Python's `ValueError`). Nothing here reads
/// a file or decodes JSON text: the input is an already decoded value.
///
/// Integers are Dart `int` below 2^53 (see `maxJsonInt`); no `double` is used.
library;

import 'dart:convert';

import 'config.dart';
import 'text.dart';

/// The four reasons a play is rejected (section 15.5).
enum RejectionReason implements _Wire {
  malformedPlaySettings('MALFORMED_PLAY_SETTINGS'),
  malformedEventLog('MALFORMED_EVENT_LOG'),
  nonMonotonicTime('NON_MONOTONIC_TIME'),
  inconsistentWordIndex('INCONSISTENT_WORD_INDEX');

  const RejectionReason(this.wire);

  @override
  final String wire;
}

/// Timing tier of a word result (section 7).
enum Tier implements _Wire {
  perfect('PERFECT'),
  great('GREAT'),
  good('GOOD'),
  ok('OK'),
  early('EARLY'),
  miss('MISS');

  const Tier(this.wire);

  @override
  final String wire;
}

/// Rank letter of a play (section 14.4).
enum Rank implements _Wire {
  s('S'),
  a('A'),
  b('B'),
  c('C'),
  d('D');

  const Rank(this.wire);

  @override
  final String wire;
}

abstract interface class _Wire {
  String get wire;
}

T? _byWire<T extends _Wire>(List<T> values, Object? raw) {
  for (final value in values) {
    if (value.wire == raw) {
      return value;
    }
  }
  return null;
}

bool _sameList(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

/// Outcome of a strict parse: the parsed value or the rejection of the play.
sealed class ParseOutcome<T> {
  const ParseOutcome();
}

/// The input was well formed.
final class Accepted<T> extends ParseOutcome<T> {
  const Accepted(this.value);

  final T value;

  @override
  bool operator ==(Object other) =>
      other is Accepted<T> &&
      (value is List<Object?> && other.value is List<Object?>
          ? _sameList(value as List<Object?>, other.value as List<Object?>)
          : value == other.value);

  @override
  int get hashCode => value is List<Object?>
      ? Object.hashAll(value as List<Object?>)
      : value.hashCode;
}

/// The input was malformed; the play is rejected.
final class Rejected<T> extends ParseOutcome<T> {
  const Rejected(this.rejection);

  final Rejection rejection;

  @override
  bool operator ==(Object other) =>
      other is Rejected<T> && other.rejection == rejection;

  @override
  int get hashCode => rejection.hashCode;
}

/// A rejected play: no score, the reason and the 0-based index of the offending event.
class Rejection {
  const Rejection(this.reason, this.eventIndex);

  final RejectionReason reason;
  final int? eventIndex;

  @override
  bool operator ==(Object other) =>
      other is Rejection &&
      other.reason == reason &&
      other.eventIndex == eventIndex;

  @override
  int get hashCode => Object.hash(reason, eventIndex);
}

/// Comparison options chosen by the player before a play (section 15.6).
class PlaySettings {
  const PlaySettings({
    required this.accentInsensitive,
    required this.caseInsensitive,
  });

  final bool accentInsensitive;
  final bool caseInsensitive;

  @override
  bool operator ==(Object other) =>
      other is PlaySettings &&
      other.accentInsensitive == accentInsensitive &&
      other.caseInsensitive == caseInsensitive;

  @override
  int get hashCode => Object.hash(accentInsensitive, caseInsensitive);
}

/// One event of an event log (section 15.1).
sealed class Event {
  const Event(this.t);

  /// Playhead in milliseconds when the event happened (after it for a seek).
  final int t;
}

/// A typed word committed at playhead [t] for the word with global index [word].
final class Commit extends Event {
  const Commit(super.t, this.word, this.text);

  final int word;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is Commit &&
      other.t == t &&
      other.word == word &&
      other.text == text;

  @override
  int get hashCode => Object.hash('commit', t, word, text);
}

/// The game paused at playhead [t].
final class Pause extends Event {
  const Pause(super.t);

  @override
  bool operator ==(Object other) => other is Pause && other.t == t;

  @override
  int get hashCode => Object.hash('pause', t);
}

/// The game resumed at playhead [t].
final class Resume extends Event {
  const Resume(super.t);

  @override
  bool operator ==(Object other) => other is Resume && other.t == t;

  @override
  int get hashCode => Object.hash('resume', t);
}

/// A jump: [t] is the playhead after it and [fromMs] the playhead before it.
final class Seek extends Event {
  const Seek(super.t, this.fromMs);

  final int fromMs;

  @override
  bool operator ==(Object other) =>
      other is Seek && other.t == t && other.fromMs == fromMs;

  @override
  int get hashCode => Object.hash('seek', t, fromMs);
}

/// A timeline word; [expectedMs] is null when it normalizes to empty.
class Word {
  const Word(this.text, this.expectedMs);

  final String text;
  final int? expectedMs;

  @override
  bool operator ==(Object other) =>
      other is Word && other.text == text && other.expectedMs == expectedMs;

  @override
  int get hashCode => Object.hash(text, expectedMs);
}

/// A timeline line with its window and words (empty for an empty line).
class Line {
  const Line(this.startMs, this.endMs, this.text, this.words);

  final int startMs;
  final int endMs;
  final String text;
  final List<Word> words;

  @override
  bool operator ==(Object other) =>
      other is Line &&
      other.startMs == startMs &&
      other.endMs == endMs &&
      other.text == text &&
      _sameList(other.words, words);

  @override
  int get hashCode => Object.hash(startMs, endMs, text, Object.hashAll(words));
}

/// The song timeline given to the scoring (section 16).
class Timeline {
  const Timeline(this.lines);

  final List<Line> lines;

  /// Number of words of the timeline, scorable or not.
  int get wordCount => lines.fold(0, (sum, line) => sum + line.words.length);

  @override
  bool operator ==(Object other) =>
      other is Timeline && _sameList(other.lines, lines);

  @override
  int get hashCode => Object.hashAll(lines);
}

/// Accuracy of a word as an unreduced fraction `num / den` (section 4).
class Accuracy {
  const Accuracy(this.num, this.den);

  final int num;
  final int den;

  @override
  bool operator ==(Object other) =>
      other is Accuracy && other.num == num && other.den == den;

  @override
  int get hashCode => Object.hash(num, den);
}

/// Result of one scorable word.
class WordResult {
  const WordResult({
    required this.word,
    required this.tier,
    required this.accuracy,
    required this.points,
  });

  final int word;
  final Tier tier;
  final Accuracy accuracy;
  final int points;

  @override
  bool operator ==(Object other) =>
      other is WordResult &&
      other.word == word &&
      other.tier == tier &&
      other.accuracy == accuracy &&
      other.points == points;

  @override
  int get hashCode => Object.hash(word, tier, accuracy, points);
}

/// Points and bonus of one line, with the results of its scorable words.
class LineResult {
  const LineResult({
    required this.line,
    required this.points,
    required this.bonus,
    required this.words,
  });

  final int line;
  final int points;
  final int bonus;
  final List<WordResult> words;

  @override
  bool operator ==(Object other) =>
      other is LineResult &&
      other.line == line &&
      other.points == points &&
      other.bonus == bonus &&
      _sameList(other.words, words);

  @override
  int get hashCode => Object.hash(line, points, bonus, Object.hashAll(words));
}

/// The result of a replayed play (section 14.5).
class PlayResult {
  const PlayResult({
    required this.settings,
    required this.score,
    required this.accuracyBp,
    required this.hitRateBp,
    required this.maxCombo,
    required this.rank,
    required this.seeked,
    required this.scorableWords,
    required this.hitWords,
    required this.maxBaseScore,
    required this.lines,
  });

  final PlaySettings settings;
  final int score;
  final int accuracyBp;
  final int hitRateBp;
  final int maxCombo;
  final Rank rank;
  final bool seeked;
  final int scorableWords;
  final int hitWords;
  final int maxBaseScore;
  final List<LineResult> lines;

  @override
  bool operator ==(Object other) =>
      other is PlayResult &&
      other.settings == settings &&
      other.score == score &&
      other.accuracyBp == accuracyBp &&
      other.hitRateBp == hitRateBp &&
      other.maxCombo == maxCombo &&
      other.rank == rank &&
      other.seeked == seeked &&
      other.scorableWords == scorableWords &&
      other.hitWords == hitWords &&
      other.maxBaseScore == maxBaseScore &&
      _sameList(other.lines, lines);

  @override
  int get hashCode => Object.hash(
    settings,
    score,
    accuracyBp,
    hitRateBp,
    maxCombo,
    rank,
    seeked,
    scorableWords,
    hitWords,
    maxBaseScore,
    Object.hashAll(lines),
  );
}

/// Canonical decoder of section 1.5: no NaN or Infinity, no duplicate keys.
///
/// `jsonDecode` rejects the non-finite constants and invalid syntax by itself but
/// silently keeps the last of two equal keys, so the text it accepted is scanned
/// once more for duplicates (keys compared after unescaping, per object).
/// Throws [FormatException] on invalid input.
Object? decodeJson(String text) {
  final decoded = jsonDecode(text);
  _rejectDuplicateKeys(text);
  return decoded;
}

/// Scans syntactically valid JSON text; a stack holds the key set of each open
/// object (null for an array).
void _rejectDuplicateKeys(String text) {
  final stack = <Set<String>?>[];
  var expectKey = false;
  var i = 0;
  while (i < text.length) {
    switch (text[i]) {
      case '{':
        stack.add(<String>{});
        expectKey = true;
      case '[':
        stack.add(null);
        expectKey = false;
      case '}' || ']':
        stack.removeLast();
        expectKey = false;
      case ',':
        expectKey = stack.last != null;
      case '"':
        final end = _stringEnd(text, i);
        if (expectKey) {
          final key = jsonDecode(text.substring(i, end + 1)) as String;
          if (!stack.last!.add(key)) {
            throw FormatException('duplicate JSON key "$key"');
          }
          expectKey = false;
        }
        i = end;
    }
    i++;
  }
}

/// Index of the closing quote of the string that opens at [start].
int _stringEnd(String text, int start) {
  var i = start + 1;
  while (text[i] != '"') {
    i += text[i] == r'\' ? 2 : 1;
  }
  return i;
}

/// Integer validity of section 1.5 on a decoded value: an `int` (never `bool`,
/// and a `double` is not an `int` on the Dart VM) from 0 to 2^53 - 1.
///
/// In a browser compiled to JavaScript `1.0 is int` is true, so this check is only
/// authoritative where the vectors run (the VM); the live engine never parses JSON.
bool isValidInt(Object? value) =>
    value is int && value >= 0 && value <= maxJsonInt;

// ------------------------------------------------------------- play settings

const Set<String> _settingsKeys = {'accent_insensitive', 'case_insensitive'};

bool _hasExactKeys(Map<String, Object?> map, Set<String> keys) =>
    map.length == keys.length && map.keys.every(keys.contains);

/// Strict parse of section 15.6; malformed gives `MALFORMED_PLAY_SETTINGS`, no index.
ParseOutcome<PlaySettings> parsePlaySettings(Object? value) {
  if (value is Map<String, Object?> && _hasExactKeys(value, _settingsKeys)) {
    final accent = value['accent_insensitive'];
    final caseFlag = value['case_insensitive'];
    if (accent is bool && caseFlag is bool) {
      return Accepted(
        PlaySettings(accentInsensitive: accent, caseInsensitive: caseFlag),
      );
    }
  }
  return const Rejected(Rejection(RejectionReason.malformedPlaySettings, null));
}

/// JSON object of the play settings.
Map<String, Object> playSettingsToJson(PlaySettings settings) => {
  'accent_insensitive': settings.accentInsensitive,
  'case_insensitive': settings.caseInsensitive,
};

// ----------------------------------------------------------------- event log

const Map<String, Set<String>> _eventKeys = {
  'commit': {'type', 't', 'word', 'text'},
  'pause': {'type', 't'},
  'resume': {'type', 't'},
  'seek': {'type', 't', 'from'},
};

/// Strict parse of an event log (sections 15.1 and 15.2).
///
/// Every event is checked before any replay; the first malformed one gives
/// `MALFORMED_EVENT_LOG` with its index, and a value that is not a list gives it
/// with no index. [wordCount] is the number of words of the timeline.
ParseOutcome<List<Event>> parseEventLog(
  Object? value,
  int wordCount,
  ScoringConfig config,
) {
  if (value is! List<Object?>) {
    return const Rejected(Rejection(RejectionReason.malformedEventLog, null));
  }
  final events = <Event>[];
  for (var index = 0; index < value.length; index++) {
    final event = _parseEvent(value[index], wordCount, config.maxTypedChars);
    if (event == null) {
      return Rejected(Rejection(RejectionReason.malformedEventLog, index));
    }
    events.add(event);
  }
  return Accepted(List.unmodifiable(events));
}

Event? _parseEvent(Object? raw, int wordCount, int maxTypedChars) {
  if (raw is! Map<String, Object?>) {
    return null;
  }
  final kind = raw['type'];
  final keys = kind is String ? _eventKeys[kind] : null;
  if (keys == null || !_hasExactKeys(raw, keys)) {
    return null;
  }
  final t = raw['t'];
  if (!isValidInt(t)) {
    return null;
  }
  final time = t! as int;
  switch (kind) {
    case 'pause':
      return Pause(time);
    case 'resume':
      return Resume(time);
    case 'seek':
      final origin = raw['from'];
      return isValidInt(origin) ? Seek(time, origin! as int) : null;
  }
  final word = raw['word'];
  final text = raw['text'];
  if (!isValidInt(word) || (word! as int) >= wordCount) {
    return null;
  }
  if (!_isValidTypedText(text, maxTypedChars)) {
    return null;
  }
  return Commit(time, word as int, text! as String);
}

/// Typed text of 1 to [maxTypedChars] code points (not UTF-16 units) without a
/// lone surrogate.
bool _isValidTypedText(Object? text, int maxTypedChars) {
  if (text is! String) {
    return false;
  }
  final length = text.runes.length;
  if (length < 1 || length > maxTypedChars) {
    return false;
  }
  return !text.runes.any((rune) => rune >= 0xD800 && rune < 0xE000);
}

/// JSON object of one event.
Map<String, Object> eventToJson(Event event) => switch (event) {
  Commit(:final t, :final word, :final text) => {
    'type': 'commit',
    't': t,
    'word': word,
    'text': text,
  },
  Pause(:final t) => {'type': 'pause', 't': t},
  Resume(:final t) => {'type': 'resume', 't': t},
  Seek(:final t, :final fromMs) => {'type': 'seek', 't': t, 'from': fromMs},
};

/// JSON array of an event log.
List<Map<String, Object>> eventLogToJson(List<Event> events) =>
    events.map(eventToJson).toList();

// ----------------------------------------------------------------- rejection

/// JSON object of a rejection (section 15.5).
Map<String, Object?> rejectionToJson(Rejection rejection) => {
  'reason': rejection.reason.wire,
  'event_index': rejection.eventIndex,
};

/// Parses the JSON object of a rejection; throws [FormatException] on any other shape.
Rejection rejectionFromJson(Object? value) {
  final data = _exactObject(value, {'reason', 'event_index'}, 'rejection');
  final reason = _byWire(RejectionReason.values, data['reason']);
  final index = data['event_index'];
  if (reason == null) {
    throw const FormatException(
      'rejection reason is not one of the four reasons',
    );
  }
  if (index != null && !isValidInt(index)) {
    throw const FormatException(
      'rejection event_index must be an integer or null',
    );
  }
  return Rejection(reason, index as int?);
}

// ------------------------------------------------------------------ timeline

/// Parses a timeline (section 16); throws [FormatException] when it breaks its
/// preconditions.
///
/// Checked here: the shape, integer times, `end_ms >= start_ms`, non-decreasing line
/// starts, non-decreasing expected times of the scorable words and at most
/// [maxExpectedWordChars] code points per word (longest form, as `build_timeline`).
Timeline timelineFromJson(Object? value) {
  final data = _exactObject(value, {'lines'}, 'timeline');
  final rawLines = data['lines'];
  if (rawLines is! List<Object?>) {
    throw const FormatException('timeline lines must be an array');
  }
  final lines = List<Line>.unmodifiable(rawLines.map(_lineFromJson));
  int? previousStart;
  for (final line in lines) {
    if (previousStart != null && line.startMs < previousStart) {
      throw const FormatException('line starts must not decrease');
    }
    previousStart = line.startMs;
  }
  int? previousTime;
  for (final line in lines) {
    for (final word in line.words) {
      final time = word.expectedMs;
      if (time == null) {
        continue;
      }
      if (previousTime != null && time < previousTime) {
        throw const FormatException(
          'expected times must not decrease in word order',
        );
      }
      previousTime = time;
    }
  }
  return Timeline(lines);
}

Line _lineFromJson(Object? value) {
  final data = _exactObject(value, {
    'start_ms',
    'end_ms',
    'text',
    'words',
  }, 'line');
  final start = _int(data['start_ms'], 'start_ms');
  final end = _int(data['end_ms'], 'end_ms');
  final text = data['text'];
  final rawWords = data['words'];
  if (end < start) {
    throw const FormatException('end_ms must not be below start_ms');
  }
  if (text is! String) {
    throw const FormatException('line text must be a string');
  }
  if (rawWords is! List<Object?>) {
    throw const FormatException('line words must be an array');
  }
  return Line(
    start,
    end,
    text,
    List<Word>.unmodifiable(rawWords.map(_wordFromJson)),
  );
}

Word _wordFromJson(Object? value) {
  final data = _exactObject(value, {'text', 'expected_ms'}, 'word');
  final text = data['text'];
  final expected = data['expected_ms'];
  if (text is! String || text.isEmpty) {
    throw const FormatException('word text must be a non-empty string');
  }
  if (longestFormLength(text) > maxExpectedWordChars) {
    throw const FormatException(
      'an expected word has more than $maxExpectedWordChars code points',
    );
  }
  return Word(text, expected == null ? null : _int(expected, 'expected_ms'));
}

/// JSON object of a timeline.
Map<String, Object> timelineToJson(Timeline timeline) => {
  'lines': [
    for (final line in timeline.lines)
      {
        'start_ms': line.startMs,
        'end_ms': line.endMs,
        'text': line.text,
        'words': [
          for (final w in line.words)
            {'text': w.text, 'expected_ms': w.expectedMs},
        ],
      },
  ],
};

// --------------------------------------------------------------- play result

const Set<String> _resultKeys = {
  'settings',
  'score',
  'accuracy_bp',
  'hit_rate_bp',
  'max_combo',
  'rank',
  'seeked',
  'scorable_words',
  'hit_words',
  'max_base_score',
  'lines',
};

/// JSON object of a play result (section 14.5).
Map<String, Object> resultToJson(PlayResult result) => {
  'settings': playSettingsToJson(result.settings),
  'score': result.score,
  'accuracy_bp': result.accuracyBp,
  'hit_rate_bp': result.hitRateBp,
  'max_combo': result.maxCombo,
  'rank': result.rank.wire,
  'seeked': result.seeked,
  'scorable_words': result.scorableWords,
  'hit_words': result.hitWords,
  'max_base_score': result.maxBaseScore,
  'lines': [for (final line in result.lines) _lineResultToJson(line)],
};

Map<String, Object> _lineResultToJson(LineResult line) => {
  'line': line.line,
  'points': line.points,
  'bonus': line.bonus,
  'words': [
    for (final w in line.words)
      {
        'word': w.word,
        'tier': w.tier.wire,
        'accuracy': {'num': w.accuracy.num, 'den': w.accuracy.den},
        'points': w.points,
      },
  ],
};

/// Parses a play result; throws [FormatException] on any other shape.
PlayResult resultFromJson(Object? value) {
  final data = _exactObject(value, _resultKeys, 'result');
  final settings = parsePlaySettings(data['settings']);
  if (settings is! Accepted<PlaySettings>) {
    throw const FormatException('result settings are malformed');
  }
  final rank = _byWire(Rank.values, data['rank']);
  final seeked = data['seeked'];
  final rawLines = data['lines'];
  if (rank == null) {
    throw const FormatException('result rank must be S, A, B, C or D');
  }
  if (seeked is! bool) {
    throw const FormatException('result seeked must be a boolean');
  }
  if (rawLines is! List<Object?>) {
    throw const FormatException('result lines must be an array');
  }
  return PlayResult(
    settings: settings.value,
    score: _int(data['score'], 'score'),
    accuracyBp: _int(data['accuracy_bp'], 'accuracy_bp'),
    hitRateBp: _int(data['hit_rate_bp'], 'hit_rate_bp'),
    maxCombo: _int(data['max_combo'], 'max_combo'),
    rank: rank,
    seeked: seeked,
    scorableWords: _int(data['scorable_words'], 'scorable_words'),
    hitWords: _int(data['hit_words'], 'hit_words'),
    maxBaseScore: _int(data['max_base_score'], 'max_base_score'),
    lines: List<LineResult>.unmodifiable(rawLines.map(_lineResultFromJson)),
  );
}

LineResult _lineResultFromJson(Object? value) {
  final data = _exactObject(value, {
    'line',
    'points',
    'bonus',
    'words',
  }, 'line result');
  final rawWords = data['words'];
  if (rawWords is! List<Object?>) {
    throw const FormatException('line result words must be an array');
  }
  return LineResult(
    line: _int(data['line'], 'line'),
    points: _int(data['points'], 'points'),
    bonus: _int(data['bonus'], 'bonus'),
    words: List<WordResult>.unmodifiable(rawWords.map(_wordResultFromJson)),
  );
}

WordResult _wordResultFromJson(Object? value) {
  final data = _exactObject(value, {
    'word',
    'tier',
    'accuracy',
    'points',
  }, 'word result');
  final tier = _byWire(Tier.values, data['tier']);
  if (tier == null) {
    throw const FormatException('word tier is not a known tier');
  }
  final accuracy = _exactObject(data['accuracy'], {'num', 'den'}, 'accuracy');
  return WordResult(
    word: _int(data['word'], 'word'),
    tier: tier,
    accuracy: Accuracy(
      _int(accuracy['num'], 'num'),
      _int(accuracy['den'], 'den'),
    ),
    points: _int(data['points'], 'points'),
  );
}

// ------------------------------------------------------------------- helpers

Map<String, Object?> _exactObject(
  Object? value,
  Set<String> keys,
  String what,
) {
  if (value is! Map<String, Object?> || !_hasExactKeys(value, keys)) {
    final sorted = keys.toList()..sort();
    throw FormatException(
      '$what must be an object with exactly the keys $sorted',
    );
  }
  return value;
}

int _int(Object? value, String what) {
  if (!isValidInt(value)) {
    throw FormatException('$what must be an integer from 0 to $maxJsonInt');
  }
  return value! as int;
}
