/// Rounding, timing, points, combo, line bonus, rank and average accuracy of
/// `docs/scoring.md` (sections 7 to 10 and 14).
///
/// Pure functions on integers.
///
/// Integer bound (section 1.6): with a valid configuration and expected lines of at
/// most 10000 code points, the largest product, in [linePoints], is
/// `100 * 10000 * 10000 * 100 * 1000 = 10^15`, and twice it is below 2^53
/// (about 9.0 * 10^15), so `int` is exact on the VM and in the browser. The only sum
/// that can exceed that range is the average accuracy, which uses [BigInt] (D8). The
/// score and the `score * 100` of [rankFor] stay below 1.1 * 10^15 because
/// `line_bonus <= maxLineBonus` and a timeline has at most 10^6 playable lines.
library;

import 'config.dart';
import 'models.dart';

/// `floor((2n + d) / (2d))` for `n >= 0` and `d > 0` (section 1.2).
int roundHalfUp(int numerator, int denominator) =>
    (2 * numerator + denominator) ~/ (2 * denominator);

/// Exact test `num x 100 >= pct x den` on the selected pair (section 4).
bool meetsAccuracyPct(Accuracy accuracy, int pct) =>
    accuracy.num * 100 >= pct * accuracy.den;

/// Timing of a line sent at playhead [t] that has not expired (section 7).
Timing lineTiming(int t, int onTimeLimitMs) =>
    t <= onTimeLimitMs ? Timing.onTime : Timing.late;

/// Timing multiplier as an integer percentage (a miss gives 0).
int timingPct(Timing timing, ScoringConfig config) => switch (timing) {
  Timing.onTime => config.timingOnTimePct,
  Timing.late => config.timingLatePct,
  Timing.miss => 0,
};

/// Combo multiplier for the combo count before the line (section 9).
int comboMultiplierPct(int combo, ScoringConfig config) {
  final steps = combo ~/ config.comboStepLines;
  final pct = config.comboBasePct + steps * config.comboStepPct;
  return pct < config.comboCapPct ? pct : config.comboCapPct;
}

/// Combo after a line (section 9): a miss resets, an accurate line adds one, else
/// unchanged.
int nextCombo(
  int combo,
  Timing timing,
  Accuracy accuracy,
  ScoringConfig config,
) {
  if (timing == Timing.miss) {
    return 0;
  }
  return meetsAccuracyPct(accuracy, config.comboAccuracyPct)
      ? combo + 1
      : combo;
}

/// Points of a line, one rounding half up (section 8).
///
/// [expectedLength] is `Lexp`, the length of the expected line under the song
/// normalization; [accuracy] is the selected pair `(L - d, L)`; [combo] is the combo
/// before the line. A miss gives 0.
int linePoints(
  int expectedLength,
  Accuracy accuracy,
  Timing timing,
  int combo,
  ScoringConfig config,
) {
  final numerator =
      config.basePointsPerChar *
      expectedLength *
      accuracy.num *
      timingPct(timing, config) *
      comboMultiplierPct(combo, config);
  return roundHalfUp(numerator, accuracy.den * 100 * 100);
}

/// Bonus of a line: ON_TIME with accuracy 1, never multiplied (section 10).
int lineBonus(Timing timing, Accuracy accuracy, ScoringConfig config) =>
    timing == Timing.onTime && accuracy.num == accuracy.den
    ? config.lineBonus
    : 0;

/// Rank by integer comparison with the maximum base score (section 14.4, D20).
Rank rankFor(
  int score,
  int maxBaseScore,
  int scorableLines,
  ScoringConfig config,
) {
  if (scorableLines == 0) {
    return Rank.d;
  }
  final thresholds = [
    (Rank.s, config.rankSPct),
    (Rank.a, config.rankAPct),
    (Rank.b, config.rankBPct),
    (Rank.c, config.rankCPct),
  ];
  for (final (rank, pct) in thresholds) {
    if (score * 100 >= pct * maxBaseScore) {
      return rank;
    }
  }
  return Rank.d;
}

/// Exact running sum of line accuracies, as a reduced [BigInt] fraction (section 14.3).
///
/// The fractions have different denominators, so the sum needs arbitrary precision
/// (D8). The fraction is reduced after every line, which keeps the denominator small.
class AccuracySum {
  BigInt _numerator = BigInt.zero;
  BigInt _denominator = BigInt.one;

  /// Adds the accuracy of one resolved line.
  void add(Accuracy accuracy) {
    final den = BigInt.from(accuracy.den);
    _numerator = _numerator * den + BigInt.from(accuracy.num) * _denominator;
    _denominator *= den;
    final divisor = _numerator.gcd(_denominator);
    _numerator ~/= divisor;
    _denominator ~/= divisor;
  }

  /// Average over [count] lines in basis points, one rounding half up; 0 for no line.
  int averageBp(int count) {
    if (count == 0) {
      return 0;
    }
    final scaled = BigInt.from(10000) * _numerator;
    final bottom = _denominator * BigInt.from(count);
    return ((BigInt.two * scaled + bottom) ~/ (BigInt.two * bottom)).toInt();
  }
}
