/// Rounding, tiers, points, combo, line bonus, rank and average accuracy of
/// `docs/scoring.md` (sections 7 to 10 and 14).
///
/// Mirror of the rule functions of `typeoke_core/scoring.py`. Pure functions on
/// integers.
///
/// Integer bound (section 1.2, item 6): with a valid configuration and expected words
/// of at most 10000 code points, the largest product, in [wordPoints], is
/// `100 * 10000 * 10000 * 100 * 1000 = 10^15`, and twice it is below 2^53
/// (about 9.0 * 10^15), so `int` is exact on the VM and in the browser. The only sum
/// that can exceed that range is the average accuracy, which uses [BigInt] (D8). The
/// score and the `score * 100` of [rankFor] stay below 1.1 * 10^15 because
/// `line_bonus <= maxLineBonus` and a timeline has at most 10^6 scorable words
/// (section 1.6).
library;

import 'config.dart';
import 'models.dart';

/// `floor((2n + d) / (2d))` for `n >= 0` and `d > 0` (section 1.2).
int roundHalfUp(int numerator, int denominator) =>
    (2 * numerator + denominator) ~/ (2 * denominator);

/// Tier of a commit by its delta, `playhead - expected_ms` (section 7).
///
/// Every limit belongs to the better tier. Beyond the OK limit the sign decides: early
/// is [Tier.early], late is [Tier.miss].
Tier timingTier(int deltaMs, ScoringConfig config) {
  final magnitude = deltaMs.abs();
  if (magnitude <= config.tierPerfectLimitMs) {
    return Tier.perfect;
  }
  if (magnitude <= config.tierGreatLimitMs) {
    return Tier.great;
  }
  if (magnitude <= config.tierGoodLimitMs) {
    return Tier.good;
  }
  if (magnitude <= config.tierOkLimitMs) {
    return Tier.ok;
  }
  return deltaMs < 0 ? Tier.early : Tier.miss;
}

/// Timing multiplier of a tier as an integer percentage (a miss gives 0).
int tierPct(Tier tier, ScoringConfig config) => switch (tier) {
  Tier.perfect => config.tierPerfectPct,
  Tier.great => config.tierGreatPct,
  Tier.good => config.tierGoodPct,
  Tier.ok => config.tierOkPct,
  Tier.early => config.tierEarlyPct,
  Tier.miss => 0,
};

/// Exact test `num x 100 >= pct x den` on the selected pair (section 4).
bool meetsAccuracyPct(Accuracy accuracy, int pct) =>
    accuracy.num * 100 >= pct * accuracy.den;

/// Tier of a commit (section 8, steps 2 and 3).
///
/// An accuracy below `min_accuracy_pct` is a miss whatever the timing is; otherwise the
/// tier comes from the delta (and may still be a miss when the commit is too late).
Tier commitTier(int deltaMs, Accuracy accuracy, ScoringConfig config) {
  if (!meetsAccuracyPct(accuracy, config.minAccuracyPct)) {
    return Tier.miss;
  }
  return timingTier(deltaMs, config);
}

/// Combo multiplier for the combo count before the word (section 9, A7).
int comboMultiplierPct(int combo, ScoringConfig config) {
  final steps = combo ~/ config.comboStepWords;
  final pct = config.comboBasePct + steps * config.comboStepPct;
  return pct < config.comboCapPct ? pct : config.comboCapPct;
}

/// Combo after a commit (section 9): a miss resets, a clean fast word adds one, else
/// unchanged.
int nextCombo(int combo, Tier tier, Accuracy accuracy, ScoringConfig config) {
  if (tier == Tier.miss) {
    return 0;
  }
  final fast = tier == Tier.perfect || tier == Tier.great || tier == Tier.good;
  if (fast && meetsAccuracyPct(accuracy, config.comboAccuracyPct)) {
    return combo + 1;
  }
  return combo;
}

/// Points of a scored word, one rounding half up (section 8).
///
/// [expectedLength] is `Lexp`, the length of the expected word under the song
/// normalization; [accuracy] is the selected pair `(L - d, L)`; [combo] is the combo
/// before the word. A miss gives 0.
int wordPoints(
  int expectedLength,
  Accuracy accuracy,
  Tier tier,
  int combo,
  ScoringConfig config,
) {
  final numerator =
      config.basePointsPerChar *
      expectedLength *
      accuracy.num *
      tierPct(tier, config) *
      comboMultiplierPct(combo, config);
  return roundHalfUp(numerator, accuracy.den * 100 * 100);
}

/// Bonus of a line whose scorable words all have a result (section 10).
///
/// Given when there is at least one word and every one is not a miss and meets
/// `combo_accuracy_pct`; the bonus is never multiplied. Tier does not matter otherwise.
int lineBonus(List<WordResult> results, ScoringConfig config) {
  if (results.isEmpty) {
    return 0;
  }
  final clean = results.every(
    (result) =>
        result.tier != Tier.miss &&
        meetsAccuracyPct(result.accuracy, config.comboAccuracyPct),
  );
  return clean ? config.lineBonus : 0;
}

/// Rank by integer comparison with the maximum base score (section 14.4, D20).
Rank rankFor(
  int score,
  int maxBaseScore,
  int scorableWords,
  ScoringConfig config,
) {
  if (scorableWords == 0) {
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

/// Exact running sum of word accuracies, as a reduced [BigInt] fraction (section 14.3).
///
/// The fractions have different denominators, so the sum needs arbitrary precision
/// (D8). The fraction is reduced after every word, which keeps the denominator small.
class AccuracySum {
  BigInt _numerator = BigInt.zero;
  BigInt _denominator = BigInt.one;

  /// Adds the accuracy of one resolved word.
  void add(Accuracy accuracy) {
    final den = BigInt.from(accuracy.den);
    _numerator = _numerator * den + BigInt.from(accuracy.num) * _denominator;
    _denominator *= den;
    final divisor = _numerator.gcd(_denominator);
    _numerator ~/= divisor;
    _denominator ~/= divisor;
  }

  /// Average over [count] words in basis points, one rounding half up; 0 for no word.
  int averageBp(int count) {
    if (count == 0) {
      return 0;
    }
    final scaled = BigInt.from(10000) * _numerator;
    final bottom = _denominator * BigInt.from(count);
    return ((BigInt.two * scaled + bottom) ~/ (BigInt.two * bottom)).toInt();
  }
}
