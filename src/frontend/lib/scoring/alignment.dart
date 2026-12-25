/// State of each letter of the expected line for the marks of the game screen.
///
/// Display only: the score never reads it (accuracy is section 4 of
/// `docs/scoring.md`). The typed text is aligned with the start of the expected line,
/// both normalized with the play settings, so the part of the line not reached yet
/// stays [LetterState.notTyped]. A run of skipped letters costs less than the same
/// number of wrong ones, so a forgotten letter or word marks only itself.
library;

import 'dart:typed_data';

import 'models.dart';
import 'text.dart';

/// What the player did with one letter or digit of the expected line.
enum LetterState {
  /// The typed text has not reached it.
  notTyped,

  /// Typed as expected under the play settings.
  matches,

  /// Typed wrongly, or left out.
  wrong,
}

const int _matchScore = 2;
const int _mismatchScore = -1;
const int _extraScore = -1;
const int _skipOpenScore = -3;
const int _skipExtendScore = -1;

/// One entry for each code point of [line]: null for a code point that never counts
/// (space, punctuation, symbol), else its state given [typed] under [settings].
List<LetterState?> markLetters(
  String line,
  String typed,
  PlaySettings settings,
) {
  final source = line.runes.toList();
  final expected = <int>[];
  final owner = <int>[];
  for (var i = 0; i < source.length; i++) {
    for (final unit in normalize(
      String.fromCharCode(source[i]),
      settings,
    ).runes) {
      expected.add(unit);
      owner.add(i);
    }
  }
  final units = _alignUnits(
    expected,
    normalize(typed, settings).runes.toList(),
  );
  final marks = List<LetterState?>.filled(source.length, null);
  for (var u = 0; u < units.length; u++) {
    final i = owner[u];
    final previous = marks[i];
    // A letter of several units (accent option off) matches only as a whole.
    marks[i] = previous == null || previous == units[u]
        ? units[u]
        : LetterState.wrong;
  }
  // A combining mark written apart shares the mark of its letter.
  for (var i = 1; i < source.length; i++) {
    if (marks[i] == null && isCombiningMark(source[i])) marks[i] = marks[i - 1];
  }
  return marks;
}

/// Best alignment of all of [typed] with a prefix of [expected] (affine cost for
/// skipped letters); among equal prefixes the longest one wins.
List<LetterState> _alignUnits(List<int> expected, List<int> typed) {
  final width = expected.length + 1;
  final size = (typed.length + 1) * width;
  // best: any last step; skip: the last step left an expected letter out.
  final best = Int32List(size);
  final skip = Int32List(size);
  const none = -0x40000000;
  int pairScore(int i, int j) =>
      typed[i - 1] == expected[j - 1] ? _matchScore : _mismatchScore;
  for (var i = 0; i <= typed.length; i++) {
    for (var j = 0; j < width; j++) {
      final at = i * width + j;
      var skipped = none;
      if (j > 0) {
        final open = best[at - 1] + _skipOpenScore;
        final extend = skip[at - 1] + _skipExtendScore;
        skipped = open > extend ? open : extend;
      }
      skip[at] = skipped;
      var score = skipped;
      if (i > 0) {
        final extra = best[at - width] + _extraScore;
        if (extra > score) score = extra;
        if (j > 0) {
          final pair = best[at - width - 1] + pairScore(i, j);
          if (pair > score) score = pair;
        }
      }
      best[at] = i == 0 && j == 0 ? 0 : score;
    }
  }
  var i = typed.length;
  var j = 0;
  for (var end = 1; end < width; end++) {
    if (best[i * width + end] >= best[i * width + j]) j = end;
  }
  final states = List.filled(expected.length, LetterState.notTyped);
  while (j > 0) {
    final at = i * width + j;
    if (i > 0 && best[at] == best[at - width - 1] + pairScore(i, j)) {
      states[j - 1] = typed[i - 1] == expected[j - 1]
          ? LetterState.matches
          : LetterState.wrong;
      i--;
      j--;
    } else if (best[at] == skip[at]) {
      var extending = true;
      while (extending) {
        final here = i * width + j;
        extending = skip[here] != best[here - 1] + _skipOpenScore;
        states[j - 1] = LetterState.wrong;
        j--;
      }
    } else {
      i--;
    }
  }
  return states;
}
