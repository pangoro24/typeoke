/// Text handling and line accuracy of sections 3 and 4 of `docs/scoring.md`.
///
/// Mirror of the text part of `typeoke_core/scoring.py`. Pure functions on strings and
/// integers: no clock, no locale, no I/O. Unicode properties come from the generated
/// `unicode_tables.dart` (Unicode 16.0.0); no package is used. Lengths are counted in
/// code points (runes), never in UTF-16 units.
///
/// Integer bound: the lengths are at most the length of a line of the timeline or of a
/// typed text (at most 1000 code points), so every value here is far below 2^53.
library;

import 'models.dart';
import 'unicode_tables.dart';

// Section 3.1: not the whitespace of the standard library.
const List<int> _whitespaceRanges = [
  0x09, 0x0D, //
  0x20, 0x20,
  0x85, 0x85,
  0xA0, 0xA0,
  0x1680, 0x1680,
  0x2000, 0x200A,
  0x2028, 0x2029,
  0x202F, 0x202F,
  0x205F, 0x205F,
  0x3000, 0x3000,
];

bool _isWhitespace(int code) {
  for (var i = 0; i < _whitespaceRanges.length; i += 2) {
    if (code >= _whitespaceRanges[i] && code <= _whitespaceRanges[i + 1]) {
      return true;
    }
  }
  return false;
}

/// True when [code] is a combining mark (the accents that the accent option removes).
bool isCombiningMark(int code) => _marks.lookup(code) != null;

/// Cuts a line text at every run of whitespace (section 3.1); no empty word is produced.
List<String> splitWords(String text) {
  final words = <String>[];
  final current = <int>[];
  for (final code in text.runes) {
    if (_isWhitespace(code)) {
      if (current.isNotEmpty) {
        words.add(String.fromCharCodes(current));
        current.clear();
      }
    } else {
      current.add(code);
    }
  }
  if (current.isNotEmpty) {
    words.add(String.fromCharCodes(current));
  }
  return words;
}

// ------------------------------------------------------------ table decoding

/// Sorted, disjoint inclusive ranges with an integer value each.
class _RangeIndex {
  _RangeIndex(this._starts, this._ends, this._values);

  /// Parses `start[-end][:value]` tokens separated by spaces.
  factory _RangeIndex.parse(String table) {
    final starts = <int>[];
    final ends = <int>[];
    final values = <int>[];
    for (final token in table.split(' ')) {
      if (token.isEmpty) {
        continue;
      }
      final parts = token.split(':');
      final bounds = parts[0].split('-');
      starts.add(int.parse(bounds[0], radix: 16));
      ends.add(int.parse(bounds.last, radix: 16));
      values.add(parts.length == 2 ? int.parse(parts[1]) : 0);
    }
    return _RangeIndex(starts, ends, values);
  }

  final List<int> _starts;
  final List<int> _ends;
  final List<int> _values;

  /// Value of the range holding [code], or null when no range holds it.
  int? lookup(int code) {
    var low = 0;
    var high = _starts.length - 1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      if (code < _starts[middle]) {
        high = middle - 1;
      } else if (code > _ends[middle]) {
        low = middle + 1;
      } else {
        return _values[middle];
      }
    }
    return null;
  }
}

final _RangeIndex _ignorable = _RangeIndex.parse(ignorableRanges);
final _RangeIndex _marks = _RangeIndex.parse(markRanges);
final _RangeIndex _classes = _RangeIndex.parse(combiningClassRanges);

final Map<int, List<int>> _decomposition = {
  for (final token in decompositions.split(' ').where((t) => t.isNotEmpty))
    int.parse(token.split('=')[0], radix: 16): [
      for (final part in token.split('=')[1].split(','))
        int.parse(part, radix: 16),
    ],
};

final Map<int, int> _lowercase = {
  for (final token in lowercase.split(' ').where((t) => t.isNotEmpty))
    int.parse(token.split('=')[0], radix: 16): int.parse(
      token.split('=')[1],
      radix: 16,
    ),
};

// -------------------------------------------------------------------- NFD

// Hangul syllables decompose by arithmetic (Unicode section 3.12).
const int _hangulFirst = 0xAC00;
const int _leadBase = 0x1100;
const int _vowelBase = 0x1161;
const int _trailBase = 0x11A7;
const int _vowelCount = 21;
const int _trailCount = 28;
const int _syllableCount = 19 * _vowelCount * _trailCount;

int _combiningClass(int code) => _classes.lookup(code) ?? 0;

void _decomposeInto(int code, List<int> out) {
  final syllable = code - _hangulFirst;
  if (syllable >= 0 && syllable < _syllableCount) {
    out.add(_leadBase + syllable ~/ (_vowelCount * _trailCount));
    out.add(
      _vowelBase + (syllable % (_vowelCount * _trailCount)) ~/ _trailCount,
    );
    final trail = syllable % _trailCount;
    if (trail != 0) {
      out.add(_trailBase + trail);
    }
    return;
  }
  out.addAll(_decomposition[code] ?? [code]);
}

/// Stable sort of every run of code points with a non-zero combining class.
void _reorder(List<int> codes) {
  for (var i = 1; i < codes.length; i++) {
    final moving = codes[i];
    final movingClass = _combiningClass(moving);
    if (movingClass == 0) {
      continue;
    }
    var j = i - 1;
    while (j >= 0 && _combiningClass(codes[j]) > movingClass) {
      codes[j + 1] = codes[j];
      j--;
    }
    codes[j + 1] = moving;
  }
}

List<int> _nfd(String text) {
  final out = <int>[];
  for (final code in text.runes) {
    _decomposeInto(code, out);
  }
  _reorder(out);
  return out;
}

// ----------------------------------------------------------- normalization

List<int> _normalizedRunes(String text, PlaySettings settings) {
  final kept = <int>[];
  for (var code in _nfd(text)) {
    if (settings.accentInsensitive && _marks.lookup(code) != null) {
      continue;
    }
    if (settings.caseInsensitive) {
      // A single code point never meets the final-sigma context rule, and after NFD the
      // only code point with a multi-code-point lowercase (U+0130) is no longer present.
      code = _lowercase[code] ?? code;
    }
    if (_ignorable.lookup(code) == null) {
      kept.add(code);
    }
  }
  return kept;
}

/// Comparison normalization of section 3.2, driven by the play settings.
///
/// Order: NFD (always), marks Mn removed (accent option), simple lowercase one code
/// point at a time (case option), then P*, S*, Z*, Cc and Cf removed (always).
String normalize(String text, PlaySettings settings) =>
    String.fromCharCodes(_normalizedRunes(text, settings));

const PlaySettings _songSettings = PlaySettings(
  accentInsensitive: true,
  caseInsensitive: true,
);

/// Song normalization: both options on, whatever the play settings are (section 3.2).
String songNormalize(String text) => normalize(text, _songSettings);

/// Longest expected line of a timeline, in code points of [longestFormLength]
/// (section 16).
const int maxExpectedLineChars = 10000;

const PlaySettings _longestSettings = PlaySettings(
  accentInsensitive: false,
  caseInsensitive: true,
);

/// Length in code points of the longest normalized form of a text (section 1.6):
/// accent option off, case option on.
int longestFormLength(String text) =>
    _normalizedRunes(text, _longestSettings).length;

/// Length in code points of the song normalization (`Lexp` of section 8).
int songLength(String text) => _normalizedRunes(text, _songSettings).length;

/// A line or word is scorable when its song-normalized text is not empty (1.9).
bool isScorable(String text) => songLength(text) > 0;

/// Edit distance over code points: insertion, deletion and substitution cost 1.
int levenshtein(String left, String right) =>
    _distance(left.runes.toList(), right.runes.toList());

int _distance(List<int> left, List<int> right) {
  final longer = left.length < right.length ? right : left;
  final shorter = identical(longer, left) ? right : left;
  var previous = List<int>.generate(shorter.length + 1, (j) => j);
  for (var i = 1; i <= longer.length; i++) {
    final current = <int>[i];
    for (var j = 1; j <= shorter.length; j++) {
      final substitution =
          previous[j - 1] + (longer[i - 1] == shorter[j - 1] ? 0 : 1);
      final insertion = previous[j] + 1;
      final deletion = current[j - 1] + 1;
      var best = substitution;
      if (insertion < best) {
        best = insertion;
      }
      if (deletion < best) {
        best = deletion;
      }
      current.add(best);
    }
    previous = current;
  }
  return previous.last;
}

/// Candidate pair `(L - d, L)` under one normalization, not reduced (section 4).
Accuracy _candidate(String expected, String typed, PlaySettings settings) {
  final e = _normalizedRunes(expected, settings);
  final t = _normalizedRunes(typed, settings);
  final length = e.length > t.length ? e.length : t.length;
  return Accuracy(length - _distance(e, t), length);
}

/// Accuracy of a typed text: the lower of the play pair and the song pair (section 4).
///
/// The ratios are compared by cross-multiplication (products of lengths, far below
/// 2^53). The play pair is selected only when it is strictly lower; in every other case
/// the song pair is returned, so equal ratios with different denominators report the
/// song pair. [expected] must be a playable line.
Accuracy lineAccuracy(String expected, String typed, PlaySettings settings) {
  final play = _candidate(expected, typed, settings);
  final song = _candidate(expected, typed, _songSettings);
  if (play.num * song.den < song.num * play.den) {
    return play;
  }
  return song;
}
