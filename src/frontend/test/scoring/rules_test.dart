// Tests of tiers, points, combo, line bonus, rank and average accuracy (sections 7 to
// 10 and 14 of docs/scoring.md). Mirror of the Python tests of task 3.5.
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/config.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/scoring/rules.dart';
import 'package:typeoke_frontend/scoring/text.dart';

const ScoringConfig config = ScoringConfig();
const PlaySettings bothOn = PlaySettings(
  accentInsensitive: true,
  caseInsensitive: true,
);

WordResult result(Tier tier, int num, int den) =>
    WordResult(word: 0, tier: tier, accuracy: Accuracy(num, den), points: 0);

int pointsOf(String expected, String typed, PlaySettings settings) {
  final accuracy = wordAccuracy(expected, typed, settings);
  return wordPoints(
    songLength(expected),
    accuracy,
    commitTier(0, accuracy, config),
    0,
    config,
  );
}

void main() {
  group('timingTier', () {
    const cases = <(int, Tier)>[
      (0, Tier.perfect),
      (600, Tier.perfect),
      (-600, Tier.perfect),
      (601, Tier.great),
      (1200, Tier.great),
      (1201, Tier.good),
      (2200, Tier.good),
      (2201, Tier.ok),
      (3500, Tier.ok),
      (-3500, Tier.ok),
      (3501, Tier.miss),
      (-3501, Tier.early),
    ];
    for (final (delta, tier) in cases) {
      test('delta $delta is $tier (limits belong to the better tier)', () {
        expect(timingTier(delta, config), tier);
      });
    }
  });

  test('tier percentages', () {
    expect(
      [for (final t in Tier.values) tierPct(t, config)],
      [100, 80, 55, 30, 10, 0],
    );
  });

  test('accuracy threshold is inclusive and exact', () {
    expect(meetsAccuracyPct(const Accuracy(3, 5), 60), isTrue);
    expect(meetsAccuracyPct(const Accuracy(2, 5), 60), isFalse);
    expect(meetsAccuracyPct(const Accuracy(4, 5), 80), isTrue);
    expect(meetsAccuracyPct(const Accuracy(4, 6), 80), isFalse);
    expect(meetsAccuracyPct(const Accuracy(79, 100), 80), isFalse);
  });

  test('commitTier: below the minimum accuracy is a miss', () {
    expect(commitTier(0, const Accuracy(3, 5), config), Tier.perfect);
    expect(commitTier(0, const Accuracy(2, 5), config), Tier.miss);
    expect(commitTier(0, const Accuracy(59, 100), config), Tier.miss);
    expect(commitTier(0, const Accuracy(60, 100), config), Tier.perfect);
  });

  test('commitTier: otherwise the delta decides', () {
    expect(commitTier(2000, const Accuracy(5, 5), config), Tier.good);
    expect(commitTier(3501, const Accuracy(5, 5), config), Tier.miss);
    expect(commitTier(-3501, const Accuracy(5, 5), config), Tier.early);
  });

  group('comboMultiplierPct', () {
    const cases = <(int, int)>[
      (0, 100),
      (9, 100),
      (10, 125),
      (19, 125),
      (20, 150),
      (30, 175),
      (39, 175),
      (40, 200),
      (41, 200),
      (50, 200),
      (1000, 200),
    ];
    for (final (combo, pct) in cases) {
      test('combo $combo gives $pct', () {
        expect(comboMultiplierPct(combo, config), pct);
      });
    }
  });

  test('the first ten words are at 100 and the eleventh at 125', () {
    var combo = 0;
    final pcts = <int>[];
    for (var i = 0; i < 11; i++) {
      pcts.add(comboMultiplierPct(combo, config));
      combo = nextCombo(combo, Tier.perfect, const Accuracy(5, 5), config);
    }
    expect(pcts, [...List.filled(10, 100), 125]);
    expect(combo, 11);
  });

  group('nextCombo', () {
    const cases = <(Tier, Accuracy, int)>[
      (Tier.perfect, Accuracy(5, 5), 8),
      (Tier.great, Accuracy(4, 5), 8),
      (Tier.good, Accuracy(4, 5), 8),
      (Tier.perfect, Accuracy(4, 6), 7),
      (Tier.perfect, Accuracy(3, 5), 7),
      (Tier.ok, Accuracy(5, 5), 7),
      (Tier.early, Accuracy(5, 5), 7),
      (Tier.miss, Accuracy(5, 5), 0),
      (Tier.miss, Accuracy(0, 1), 0),
    ];
    for (final (tier, accuracy, expected) in cases) {
      test('$tier ${accuracy.num}/${accuracy.den} from 7 gives $expected', () {
        expect(nextCombo(7, tier, accuracy, config), expected);
      });
    }
  });

  test('roundHalfUp examples', () {
    expect(roundHalfUp(125, 2), 63);
    expect(roundHalfUp(5, 2), 3);
    expect(roundHalfUp(4347, 2), 2174);
    expect(roundHalfUp(4200000, 80000), 53);
    expect(roundHalfUp(2500000, 60000), 42);
    expect(roundHalfUp(4900000, 80000), 61);
    expect(roundHalfUp(0, 7), 0);
  });

  group('wordPoints worked examples', () {
    const cases = <(int, Accuracy, Tier, int, int)>[
      (5, Accuracy(5, 5), Tier.perfect, 0, 50),
      (6, Accuracy(4, 6), Tier.great, 1, 32),
      (4, Accuracy(4, 4), Tier.ok, 1, 12),
      (5, Accuracy(5, 6), Tier.perfect, 0, 42),
      (5, Accuracy(5, 5), Tier.perfect, 10, 63),
      (5, Accuracy(3, 5), Tier.perfect, 0, 30),
      (7, Accuracy(7, 7), Tier.perfect, 0, 70),
      (7, Accuracy(7, 8), Tier.perfect, 0, 61),
      (5, Accuracy(4, 5), Tier.perfect, 0, 40),
      (7, Accuracy(6, 7), Tier.perfect, 0, 60),
      (7, Accuracy(6, 8), Tier.perfect, 0, 53),
      (4, Accuracy(3, 4), Tier.perfect, 0, 30),
      (3, Accuracy(3, 3), Tier.ok, 0, 9),
      (2, Accuracy(2, 2), Tier.ok, 0, 6),
      (6, Accuracy(6, 6), Tier.early, 1, 6),
      (5, Accuracy(5, 5), Tier.miss, 0, 0),
    ];
    for (final (length, accuracy, tier, combo, points) in cases) {
      test('$length ${accuracy.num}/${accuracy.den} $tier combo $combo', () {
        expect(wordPoints(length, accuracy, tier, combo, config), points);
      });
    }
  });

  test('word points use the combo before the word and the cap', () {
    const full = Accuracy(5, 5);
    expect(wordPoints(5, full, Tier.perfect, 9, config), 50);
    expect(wordPoints(5, full, Tier.perfect, 40, config), 100);
    expect(wordPoints(5, full, Tier.perfect, 500, config), 100);
  });

  test('the largest legal product stays below 2^53', () {
    const maxed = ScoringConfig(
      basePointsPerChar: 100,
      comboCapPct: 1000,
      comboBasePct: 1000,
    );
    final points = wordPoints(
      10000,
      const Accuracy(10000, 10000),
      Tier.perfect,
      0,
      maxed,
    );
    expect(points, 100 * 10000 * 10);
    expect(2 * 100 * 10000 * 10000 * 100 * 1000 < maxJsonInt, isTrue);
  });

  test('mixed marks score the same in both settings', () {
    const accentOff = PlaySettings(
      accentInsensitive: false,
      caseInsensitive: true,
    );
    expect(pointsOf('áéíb', 'áéíc', accentOff), 30);
    expect(pointsOf('áéíb', 'áéíc', bothOn), 30);
  });

  test('play settings worked examples through the accuracy', () {
    const accentOff = PlaySettings(
      accentInsensitive: false,
      caseInsensitive: true,
    );
    const caseOff = PlaySettings(
      accentInsensitive: true,
      caseInsensitive: false,
    );
    const bothOff = PlaySettings(
      accentInsensitive: false,
      caseInsensitive: false,
    );
    expect(pointsOf('canción', 'cancion', bothOn), 70);
    expect(pointsOf('canción', 'cancion', accentOff), 61);
    expect(pointsOf('Hello', 'hello', caseOff), 40);
    expect(pointsOf('Canción', 'cancion', caseOff), 60);
    expect(pointsOf('Canción', 'cancion', bothOff), 53);
  });

  group('lineBonus', () {
    test('is given for clean words whatever the tier', () {
      final results = [
        result(Tier.ok, 3, 3),
        result(Tier.early, 2, 2),
        result(Tier.perfect, 4, 5),
      ];
      expect(lineBonus(results, config), 50);
    });

    test('is denied by a word under 80 percent', () {
      final results = [result(Tier.perfect, 5, 5), result(Tier.perfect, 4, 6)];
      expect(lineBonus(results, config), 0);
    });

    test('is denied by a miss even with kept accuracy', () {
      expect(
        lineBonus([
          result(Tier.perfect, 5, 5),
          result(Tier.miss, 5, 5),
        ], config),
        0,
      );
      expect(lineBonus([result(Tier.miss, 0, 1)], config), 0);
    });

    test('of a line without words is zero', () {
      expect(lineBonus([], config), 0);
    });
  });

  group('rankFor', () {
    const cases = <(int, Rank)>[
      (234, Rank.s),
      (233, Rank.a),
      (195, Rank.a),
      (194, Rank.b),
      (143, Rank.b),
      (142, Rank.c),
      (91, Rank.c),
      (90, Rank.d),
      (0, Rank.d),
    ];
    for (final (score, rank) in cases) {
      test('score $score of 260 is $rank (equality included)', () {
        expect(rankFor(score, 260, 8, config), rank);
      });
    }

    test('is D without scorable words', () {
      expect(rankFor(0, 0, 0, config), Rank.d);
    });
  });

  group('AccuracySum', () {
    test('no word gives 0', () {
      expect(AccuracySum().averageBp(0), 0);
    });

    test('exact average of the worked play (section 14.6)', () {
      final sum = AccuracySum();
      for (final accuracy in const [
        Accuracy(5, 5),
        Accuracy(4, 6),
        Accuracy(4, 4),
        Accuracy(3, 3),
        Accuracy(2, 2),
        Accuracy(2, 2),
        Accuracy(0, 1),
        Accuracy(0, 1),
      ]) {
        sum.add(accuracy);
      }
      expect(sum.averageBp(8), 7083);
    });

    test('many different denominators stay exact beyond 2^53', () {
      final sum = AccuracySum();
      var count = 0;
      for (var den = 2; den <= 64; den++) {
        sum.add(Accuracy(den - 1, den));
        count++;
      }
      // The exact mean of (d - 1) / d over d = 2..64 is 1 - H / 63 where
      // H = sum 1/d for d = 2..64; 1/2 + 1/3 + ... + 1/64 = 3.7439...
      expect(sum.averageBp(count), 9406);
    });
  });
}
