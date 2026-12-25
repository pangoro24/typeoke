// Tests of timing, points, combo, line bonus, rank and average accuracy (sections 7 to
// 10 and 14 of docs/scoring.md).
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/config.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/scoring/rules.dart';

const ScoringConfig config = ScoringConfig();

void main() {
  test('the ON_TIME limit is inclusive and timing sets the percentage', () {
    expect(lineTiming(20000, 20000), Timing.onTime);
    expect(lineTiming(20001, 20000), Timing.late);
    expect([for (final t in Timing.values) timingPct(t, config)], [100, 80, 0]);
  });

  test('accuracy threshold is inclusive and exact', () {
    expect(meetsAccuracyPct(const Accuracy(3, 5), 60), isTrue);
    expect(meetsAccuracyPct(const Accuracy(2, 5), 60), isFalse);
    expect(meetsAccuracyPct(const Accuracy(4, 5), 80), isTrue);
    expect(meetsAccuracyPct(const Accuracy(79, 100), 80), isFalse);
  });

  test('the multiplier steps every four lines up to the cap', () {
    expect(
      [
        for (final c in [0, 3, 4, 7, 8, 12, 15, 16, 19, 20, 1000])
          comboMultiplierPct(c, config),
      ],
      [100, 100, 125, 125, 150, 175, 175, 200, 200, 200, 200],
    );
  });

  test('combo grows from 80 %, holds from 60 % and resets on a miss', () {
    const full = Accuracy(5, 5);
    expect(nextCombo(7, Timing.late, const Accuracy(4, 5), config), 8);
    expect(nextCombo(7, Timing.onTime, const Accuracy(3, 5), config), 7);
    expect(nextCombo(7, Timing.miss, full, config), 0);
  });

  test('points round once, half up, and the bonus needs ON_TIME and 1', () {
    const full = Accuracy(5, 5);
    expect(linePoints(5, full, Timing.onTime, 4, config), 63);
    expect(linePoints(5, const Accuracy(4, 5), Timing.late, 4, config), 40);
    expect(linePoints(5, full, Timing.miss, 0, config), 0);
    expect(lineBonus(Timing.onTime, full, config), 50);
    expect(lineBonus(Timing.late, full, config), 0);
    expect(lineBonus(Timing.onTime, const Accuracy(4, 5), config), 0);
  });

  test('the largest legal product stays below 2^53', () {
    const maxed = ScoringConfig(
      basePointsPerChar: 100,
      comboCapPct: 1000,
      comboBasePct: 1000,
    );
    final points = linePoints(
      10000,
      const Accuracy(10000, 10000),
      Timing.onTime,
      0,
      maxed,
    );
    expect(points, 100 * 10000 * 10);
    expect(2 * 100 * 10000 * 10000 * 100 * 1000 < maxJsonInt, isTrue);
  });

  test('rank limits include equality and no playable line is D', () {
    expect(
      [
        for (final s in [234, 233, 195, 194, 143, 142, 91, 90])
          rankFor(s, 260, 3, config),
      ],
      [Rank.s, Rank.a, Rank.a, Rank.b, Rank.b, Rank.c, Rank.c, Rank.d],
    );
    expect(rankFor(0, 0, 0, config), Rank.d);
  });

  test('the average stays exact beyond 2^53', () {
    final sum = AccuracySum();
    expect(sum.averageBp(0), 0);
    for (var den = 2; den <= 64; den++) {
      sum.add(Accuracy(den - 1, den));
    }
    // 1 - (1/2 + 1/3 + ... + 1/64) / 63.
    expect(sum.averageBp(63), 9406);
  });
}
