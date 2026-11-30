// Tests of the scoring engine, the replay and the rejections (sections 11 to 15 of
// docs/scoring.md). Mirror of the Python tests of task 3.6; the timelines carry the
// expected times the Python word-time rule gives (there is no such rule in Dart, 9.10).
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/config.dart';
import 'package:typeoke_frontend/scoring/engine.dart';
import 'package:typeoke_frontend/scoring/models.dart';

const Map<String, Object?> bothOn = {
  'accent_insensitive': true,
  'case_insensitive': true,
};
const PlaySettings bothOnSettings = PlaySettings(
  accentInsensitive: true,
  caseInsensitive: true,
);

Line line(int start, int end, List<(String, int?)> words) => Line(
  start,
  end,
  words.map((w) => w.$1).join(' '),
  [for (final (text, ms) in words) Word(text, ms)],
);

/// Section 6.3: words 0-2 on line 0, 3-4 on line 1, 5-7 on line 2.
Timeline running() => Timeline([
  line(10000, 16000, [('Hello,', 11800), ('bright', 13960), ('moon', 15400)]),
  line(20000, 24025, [('Sky', 22174), ('up', 23623)]),
  line(24025, 29025, [('La', 25525), ('la', 27025), ('la', 28525)]),
]);

Timeline single(String text, int expectedMs) => Timeline([
  line(10000, 15000, [(text, expectedMs)]),
]);

Map<String, Object?> commit(int t, int word, String text) => {
  'type': 'commit',
  't': t,
  'word': word,
  'text': text,
};
Map<String, Object?> pause(int t) => {'type': 'pause', 't': t};
Map<String, Object?> resume(int t) => {'type': 'resume', 't': t};
Map<String, Object?> seek(int t, int from) => {
  'type': 'seek',
  't': t,
  'from': from,
};

PlayResult play(
  List<Map<String, Object?>> events, {
  Timeline? timeline,
  Object? settings = bothOn,
}) {
  final outcome = replay(timeline ?? running(), settings, events);
  expect(outcome, isA<Accepted<PlayResult>>());
  return (outcome as Accepted<PlayResult>).value;
}

Rejection rejection(
  Object? events, {
  Timeline? timeline,
  Object? settings = bothOn,
}) {
  final outcome = replay(timeline ?? running(), settings, events);
  expect(outcome, isA<Rejected<PlayResult>>());
  return (outcome as Rejected<PlayResult>).rejection;
}

Rejection inconsistent(int index) =>
    Rejection(RejectionReason.inconsistentWordIndex, index);

(Tier, Accuracy, int) wordOf(PlayResult result, int index) {
  for (final line in result.lines) {
    for (final word in line.words) {
      if (word.word == index) {
        return (word.tier, word.accuracy, word.points);
      }
    }
  }
  throw StateError('word $index has no result');
}

WordResult wr(int word, Tier tier, int num, int den, int points) => WordResult(
  word: word,
  tier: tier,
  accuracy: Accuracy(num, den),
  points: points,
);

void main() {
  group('worked examples', () {
    test('whole play of section 14.6', () {
      final result = play([
        commit(11300, 0, 'Hello'),
        commit(14660, 1, 'brigth'),
        commit(18900, 2, 'moon'),
        commit(19000, 3, 'SKY!'),
        commit(20122, 4, 'up'),
        commit(25525, 5, 'la'),
      ]);
      expect(
        result,
        PlayResult(
          settings: bothOnSettings,
          score: 175,
          accuracyBp: 7083,
          hitRateBp: 7500,
          maxCombo: 2,
          rank: Rank.b,
          seeked: false,
          scorableWords: 8,
          hitWords: 6,
          maxBaseScore: 260,
          lines: [
            LineResult(
              line: 0,
              points: 94,
              bonus: 0,
              words: [
                wr(0, Tier.perfect, 5, 5, 50),
                wr(1, Tier.great, 4, 6, 32),
                wr(2, Tier.ok, 4, 4, 12),
              ],
            ),
            LineResult(
              line: 1,
              points: 11,
              bonus: 50,
              words: [wr(3, Tier.ok, 3, 3, 9), wr(4, Tier.early, 2, 2, 2)],
            ),
            LineResult(
              line: 2,
              points: 20,
              bonus: 0,
              words: [
                wr(5, Tier.perfect, 2, 2, 20),
                wr(6, Tier.miss, 0, 1, 0),
                wr(7, Tier.miss, 0, 1, 0),
              ],
            ),
          ],
        ),
      );
    });

    test('pause, resume and expiry example scores 59', () {
      final result = play([
        commit(11800, 0, 'hello'),
        pause(14000),
        resume(14000),
        commit(19000, 3, 'sky'),
      ]);
      expect(result.score, 59);
      expect(result.maxCombo, 1);
      expect(wordOf(result, 1).$1, Tier.miss);
      expect(wordOf(result, 2).$1, Tier.miss);
      expect(wordOf(result, 3), (Tier.ok, const Accuracy(3, 3), 9));
      expect(
        [
          for (final i in [4, 5, 6, 7]) wordOf(result, i).$1,
        ],
        [Tier.miss, Tier.miss, Tier.miss, Tier.miss],
      );
    });

    test('pause and resume have no effect', () {
      final plain = play([commit(11800, 0, 'hello'), commit(19000, 3, 'sky')]);
      final paused = play([
        commit(11800, 0, 'hello'),
        pause(12000),
        pause(12000),
        resume(18000),
        commit(19000, 3, 'sky'),
      ]);
      expect(paused, plain);
    });

    test('expiries across a line boundary deny the bonus', () {
      final result = play([commit(22174, 3, 'sky'), commit(28000, 5, 'la')]);
      expect(wordOf(result, 3), (Tier.perfect, const Accuracy(3, 3), 30));
      expect(wordOf(result, 4).$1, Tier.miss);
      expect(wordOf(result, 5), (Tier.ok, const Accuracy(2, 2), 6));
      expect([for (final l in result.lines) l.bonus], [0, 0, 0]);
      expect(result.score, 36);
      expect(result.maxCombo, 1);
    });

    test('forward seek skips words as miss', () {
      final result = play([
        commit(11800, 0, 'Hello'),
        seek(26000, 12000),
        commit(26100, 4, 'up'),
      ]);
      expect(
        [
          for (final i in [1, 2, 3]) wordOf(result, i).$1,
        ],
        [Tier.miss, Tier.miss, Tier.miss],
      );
      expect(wordOf(result, 4), (Tier.ok, const Accuracy(2, 2), 6));
      expect(result.lines[1].bonus, 0);
      expect(result.seeked, isTrue);
      expect(result.score, 56);
      expect(result.maxCombo, 1);
    });

    test('backward seek keeps results and the word stays locked', () {
      for (final t in [5000, 8499]) {
        expect(
          rejection([
            commit(11300, 0, 'Hello'),
            seek(5000, 12000),
            commit(t, 1, 'bright'),
          ]),
          inconsistent(2),
        );
      }
    });

    test('backward seek commit at the lead-in is accepted as early', () {
      final result = play([
        commit(11300, 0, 'Hello'),
        seek(5000, 12000),
        commit(8500, 1, 'bright'),
      ]);
      expect(wordOf(result, 0), (Tier.perfect, const Accuracy(5, 5), 50));
      expect(wordOf(result, 1), (Tier.early, const Accuracy(6, 6), 6));
      expect(result.maxCombo, 1);
      expect(result.seeked, isTrue);
    });

    test('combo multiplier reaches the next step on the eleventh word', () {
      final times = [
        10409, 10818, 11227, 11636, 12045, 12455, 12864, 13273, 13682, //
        14091, 14500,
      ];
      final timeline = Timeline([
        line(10000, 15000, [for (final t in times) ('hello', t)]),
      ]);
      final result = play([
        for (final (i, t) in times.indexed) commit(t, i, 'hello'),
      ], timeline: timeline);
      expect(
        [for (final w in result.lines[0].words) w.points],
        [...List.filled(10, 50), 63],
      );
      expect(result.maxCombo, 11);
      expect(result.lines[0].bonus, 50);
    });
  });

  group('malformed input', () {
    test('the first malformed index wins', () {
      const bad = {'type': 'pause', 't': 14000.5};
      const expected = Rejection(RejectionReason.malformedEventLog, 1);
      expect(rejection([commit(11300, 0, 'Hello'), bad]), expected);
      expect(rejection([commit(11300, 7, 'x'), bad]), expected);
    });

    test('a word outside the song is malformed, not inconsistent', () {
      expect(
        rejection([commit(11300, 8, 'x')]),
        const Rejection(RejectionReason.malformedEventLog, 0),
      );
    });

    final badSettings = <Object?>[
      null,
      <Object?>[],
      'x',
      1,
      true,
      <String, Object?>{},
      {'accent_insensitive': true},
      {'accent_insensitive': true, 'case_insensitive': 1},
      {'accent_insensitive': true, 'case_insensitive': true, 'locale': 'es'},
    ];
    for (final (i, settings) in badSettings.indexed) {
      test('malformed settings $i win over everything and have no index', () {
        expect(
          rejection([
            {'type': 'nope'},
          ], settings: settings),
          const Rejection(RejectionReason.malformedPlaySettings, null),
        );
      });
    }

    for (final (i, events) in <Object?>[
      null,
      <String, Object?>{},
      'x',
      3,
    ].indexed) {
      test('a log that is not an array has no index ($i)', () {
        expect(
          rejection(events),
          const Rejection(RejectionReason.malformedEventLog, null),
        );
      });
    }
  });

  group('order of checks', () {
    test('non-monotonic commit, pause, resume and seek', () {
      final first = commit(12000, 0, 'hello');
      const expected = Rejection(RejectionReason.nonMonotonicTime, 1);
      expect(rejection([first, pause(11999)]), expected);
      expect(rejection([first, resume(11999)]), expected);
      expect(rejection([first, commit(11999, 1, 'bright')]), expected);
      expect(rejection([first, seek(5000, 11999)]), expected);
    });

    test('the time check comes before the consistency check', () {
      expect(
        rejection([commit(12000, 0, 'hello'), commit(11000, 7, 'x')]),
        const Rejection(RejectionReason.nonMonotonicTime, 1),
      );
    });

    test('equal times and a seek destination below are accepted', () {
      final result = play([
        commit(12000, 0, 'hello'),
        pause(12000),
        seek(5000, 12000),
        seek(5000, 5000),
        resume(5000),
      ]);
      expect(result.seeked, isTrue);
    });

    test('a seek is followed by the time check on its destination', () {
      expect(
        rejection([
          commit(12000, 0, 'hello'),
          seek(5000, 12000),
          commit(5000, 1, 'x'),
        ]),
        inconsistent(2),
      );
    });
  });

  group('commits and expiries', () {
    test('a commit applies to the current word only', () {
      expect(rejection([commit(11800, 1, 'bright')]), inconsistent(0));
      expect(
        rejection([commit(11800, 0, 'hello'), commit(12000, 0, 'hello')]),
        inconsistent(1),
      );
    });

    test('the lead-in limit is inclusive', () {
      expect(rejection([commit(8499, 0, 'hello')]), inconsistent(0));
      expect(wordOf(play([commit(8500, 0, 'hello')]), 0).$1, Tier.ok);
    });

    test('a word is open at 3500 late and expired at 3501', () {
      final prefix = commit(11800, 0, 'hello');
      final result = play([prefix, commit(17460, 1, 'bright')]);
      expect(wordOf(result, 1), (Tier.ok, const Accuracy(6, 6), 18));
      expect(rejection([prefix, commit(17461, 1, 'bright')]), inconsistent(1));
    });

    test('a commit after a catch-up must name the new current word', () {
      expect(
        rejection([commit(11800, 0, 'hello'), commit(19000, 2, 'moon')]),
        inconsistent(1),
      );
    });

    test('a commit after the last word is inconsistent', () {
      expect(
        rejection([
          commit(14500, 0, 'hello'),
          commit(14500, 0, 'hello'),
        ], timeline: single('Hello', 14500)),
        inconsistent(1),
      );
    });

    test('a commit to a word that is not scorable is inconsistent', () {
      final timeline = Timeline([
        line(40000, 44000, [('Oh', 41440), ('—', null), ('yes', 43600)]),
        line(44000, 49000, [('Next', 48500)]),
      ]);
      expect(
        rejection([
          commit(41440, 0, 'oh'),
          commit(42000, 1, 'x'),
        ], timeline: timeline),
        inconsistent(1),
      );
      final ok = play([
        commit(41440, 0, 'oh'),
        commit(43600, 2, 'yes'),
      ], timeline: timeline);
      expect(ok.lines[0].bonus, 50);
      expect([for (final w in ok.lines[0].words) w.word], [0, 2]);
    });

    test('a low-accuracy commit is a miss that keeps its accuracy', () {
      final result = play([
        commit(11800, 0, 'hello'),
        commit(13960, 1, 'zzzzzz'),
        commit(15400, 2, '!!'),
      ]);
      expect(wordOf(result, 1), (Tier.miss, const Accuracy(0, 6), 0));
      expect(wordOf(result, 2), (Tier.miss, const Accuracy(0, 4), 0));
      expect(result.maxCombo, 1);
      expect(wordOf(play([commit(11800, 0, 'hexxx')]), 0), (
        Tier.miss,
        const Accuracy(2, 5),
        0,
      ));
      expect(wordOf(play([commit(11800, 0, 'helxx')]), 0), (
        Tier.perfect,
        const Accuracy(3, 5),
        30,
      ));
    });

    test('a too-late commit is a miss with its accuracy', () {
      const config = ScoringConfig(missWindowMs: 5000);
      final outcome = replay(running(), bothOn, [
        commit(15301, 0, 'hello'),
      ], config);
      final result = (outcome as Accepted<PlayResult>).value;
      expect(wordOf(result, 0), (Tier.miss, const Accuracy(5, 5), 0));
      expect(result.maxCombo, 0);
    });
  });

  group('empty and degenerate plays', () {
    test('an empty log scores zero with rank D', () {
      final result = play([]);
      expect(
        (result.score, result.maxCombo, result.hitWords, result.scorableWords),
        (0, 0, 0, 8),
      );
      expect(
        (result.accuracyBp, result.hitRateBp, result.maxBaseScore),
        (0, 0, 260),
      );
      expect(result.rank, Rank.d);
      expect(result.seeked, isFalse);
      for (final l in result.lines) {
        expect((l.points, l.bonus), (0, 0));
        for (final w in l.words) {
          expect(w.tier, Tier.miss);
          expect(w.accuracy, const Accuracy(0, 1));
        }
      }
    });

    test('a song without a scorable word scores zero with rank D', () {
      final timeline = Timeline([
        line(1000, 2000, [('—', null)]),
        const Line(2000, 7000, '', []),
      ]);
      final result = play([seek(500, 100)], timeline: timeline);
      expect(result.scorableWords, 0);
      expect(
        (
          result.score,
          result.accuracyBp,
          result.hitRateBp,
          result.maxBaseScore,
        ),
        (0, 0, 0, 0),
      );
      expect(result.rank, Rank.d);
      expect(result.seeked, isTrue);
      expect(result.lines.length, 2);
      for (final l in result.lines) {
        expect((l.points, l.bonus), (0, 0));
        expect(l.words, isEmpty);
      }
      expect(
        rejection([commit(1000, 0, 'x')], timeline: timeline),
        inconsistent(0),
      );
      final empty = play([], timeline: const Timeline([]));
      expect(empty.lines, isEmpty);
      expect((empty.seeked, empty.rank), (false, Rank.d));
    });

    test('an expected word over 10000 code points is a caller error', () {
      Timeline one(String text) => Timeline([
        Line(0, 1000, text, [Word(text, 0)]),
      ]);
      expect(
        () => ScoringEngine(one('a' * 10000), bothOnSettings),
        returnsNormally,
      );
      expect(
        () => ScoringEngine(one('a' * 10001), bothOnSettings),
        throwsArgumentError,
      );
      expect(
        () => ScoringEngine(one('a\u0301' * 5001), bothOnSettings),
        throwsArgumentError,
      );
    });

    test('a scorable word without an expected time is a caller error', () {
      final timeline = Timeline([
        const Line(0, 1000, 'abc', [Word('abc', null)]),
      ]);
      expect(
        () => ScoringEngine(timeline, bothOnSettings),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('play settings', () {
    final cases = <(String, String, bool, bool, Accuracy, int)>[
      ('canción', 'cancion', true, true, const Accuracy(7, 7), 70),
      ('canción', 'cancion', false, true, const Accuracy(7, 8), 61),
      ('Hello', 'hello', true, false, const Accuracy(4, 5), 40),
      ('Hello', 'hello', true, true, const Accuracy(5, 5), 50),
      ('Canción', 'cancion', true, false, const Accuracy(6, 7), 60),
      ('Canción', 'cancion', false, false, const Accuracy(6, 8), 53),
      ('áéíb', 'áéíc', false, true, const Accuracy(3, 4), 30),
      ('áéíb', 'áéíc', true, true, const Accuracy(3, 4), 30),
    ];
    for (final (text, typed, accent, caseOn, accuracy, points) in cases) {
      test('$text / $typed accent=$accent case=$caseOn', () {
        final length = text == 'canción' || text == 'Canción' ? 7 : text.length;
        final result = play(
          [commit(13500, 0, typed)],
          timeline: single(text, 13500),
          settings: {'accent_insensitive': accent, 'case_insensitive': caseOn},
        );
        expect(wordOf(result, 0), (Tier.perfect, accuracy, points));
        expect(
          result.settings,
          PlaySettings(accentInsensitive: accent, caseInsensitive: caseOn),
        );
        expect(result.maxBaseScore, 10 * length);
      });
    }

    test('the maximum base score and word count ignore the settings', () {
      final timeline = Timeline([
        line(10000, 14000, [('Canción', 12000), ('sí', 13500)]),
        line(14000, 19000, [('Ñandú', 18500)]),
      ]);
      final seen = {
        for (final a in [true, false])
          for (final c in [true, false])
            () {
              final r = play(
                [],
                timeline: timeline,
                settings: {'accent_insensitive': a, 'case_insensitive': c},
              );
              return (r.maxBaseScore, r.scorableWords);
            }(),
      };
      expect(seen, {(10 * (7 + 2 + 5), 3)});
    });

    test('an option off never raises a result above both on', () {
      final events = [
        commit(11800, 0, 'hello'),
        commit(13960, 1, 'bríght'),
        commit(15000, 2, 'MOON'),
        commit(22174, 3, 'sky'),
        commit(23623, 4, 'UP'),
        commit(25525, 5, 'la'),
      ];
      final base = play(events);
      for (final (a, c) in [(false, true), (true, false), (false, false)]) {
        final other = play(
          events,
          settings: {'accent_insensitive': a, 'case_insensitive': c},
        );
        expect(other.score <= base.score, isTrue);
        expect(other.maxCombo <= base.maxCombo, isTrue);
        expect(other.hitWords <= base.hitWords, isTrue);
        expect(other.accuracyBp <= base.accuracyBp, isTrue);
        expect(other.rank.index >= base.rank.index, isTrue);
      }
    });
  });

  group('incremental engine', () {
    test('event by event matches replay', () {
      final events = <Event>[
        const Commit(11300, 0, 'Hello'),
        const Pause(12000),
        const Seek(26000, 12000),
        const Commit(26100, 4, 'up'),
        const Resume(26100),
      ];
      final engine = ScoringEngine(running(), bothOnSettings);
      expect(engine.commit(11300, 0, 'Hello'), isNull);
      expect(engine.pause(12000), isNull);
      expect(engine.seek(26000, 12000), isNull);
      expect(engine.commit(26100, 4, 'up'), isNull);
      expect(engine.resume(26100), isNull);
      expect(engine.log, events);
      final outcome = replay(running(), bothOn, [
        commit(11300, 0, 'Hello'),
        pause(12000),
        seek(26000, 12000),
        commit(26100, 4, 'up'),
        resume(26100),
      ]);
      expect(outcome, Accepted<PlayResult>(engine.finish()));
      expect(engine.finish(), engine.finish());
    });

    test('apply gives the same result as the method of the kind', () {
      final engine = ScoringEngine(running(), bothOnSettings);
      expect(engine.apply(const Commit(11300, 0, 'Hello')), isNull);
      expect(engine.score, 50);
    });

    test('reads follow the play', () {
      final engine = ScoringEngine(running(), bothOnSettings);
      expect(engine.currentWord?.index, 0);
      expect(engine.currentWord?.expectedMs, 11800);
      expect(engine.isLocked(8499), isTrue);
      expect(engine.isLocked(8500), isFalse);
      expect(engine.phaseOf(0), WordPhase.current);
      expect(engine.phaseOf(1), WordPhase.upcoming);
      expect(engine.resultOf(0), isNull);
      expect(engine.accuracyBp, 0);

      expect(engine.commit(11800, 0, 'hello'), isNull);
      expect(engine.phaseOf(0), WordPhase.resolved);
      expect(engine.phaseOf(1), WordPhase.current);
      expect(engine.resultOf(0), wr(0, Tier.perfect, 5, 5, 50));
      expect(engine.results, [wr(0, Tier.perfect, 5, 5, 50)]);
      expect((engine.score, engine.combo, engine.maxCombo), (50, 1, 1));
      expect(engine.accuracyBp, 10000);
      expect(engine.seeked, isFalse);

      engine.advanceTo(19000);
      expect(engine.phaseOf(1), WordPhase.resolved);
      expect(engine.resultOf(1)?.tier, Tier.miss);
      expect(engine.combo, 0);
      expect(engine.maxCombo, 1);
      expect(engine.accuracyBp, 3333);
      expect(engine.currentWord?.index, 3);

      expect(engine.seek(5000, 19000), isNull);
      expect(engine.seeked, isTrue);
    });

    test(
      'a non-scorable word has its own phase and an unknown word throws',
      () {
        final timeline = Timeline([
          line(40000, 44000, [('Oh', 41440), ('—', null), ('yes', 43600)]),
        ]);
        final engine = ScoringEngine(timeline, bothOnSettings);
        expect(engine.phaseOf(1), WordPhase.notScorable);
        expect(engine.resultOf(1), isNull);
        expect(() => engine.phaseOf(3), throwsRangeError);
        expect(() => engine.phaseOf(-1), throwsRangeError);
      },
    );

    test(
      'a locked or wrong commit returns the log index and is not logged',
      () {
        final engine = ScoringEngine(running(), bothOnSettings);
        expect(engine.commit(8499, 0, 'hello'), inconsistent(0));
        expect(engine.commit(11800, 1, 'bright'), inconsistent(0));
        expect(engine.log, isEmpty);
        expect(engine.currentWord?.index, 0);
        expect(engine.commit(11800, 0, 'hello'), isNull);
        expect(engine.commit(11800, 0, 'hello'), inconsistent(1));
        expect(engine.log.length, 1);
      },
    );

    test('a non-monotonic event returns the index and changes nothing', () {
      final engine = ScoringEngine(running(), bothOnSettings);
      expect(engine.commit(12000, 0, 'hello'), isNull);
      expect(
        engine.pause(11999),
        const Rejection(RejectionReason.nonMonotonicTime, 1),
      );
      expect(engine.log.length, 1);
      expect(engine.pause(12000), isNull);
    });

    test(
      'with no current word every commit is refused and the word is locked',
      () {
        final engine = ScoringEngine(single('Hello', 14500), bothOnSettings);
        expect(engine.commit(14500, 0, 'hello'), isNull);
        expect(engine.currentWord, isNull);
        expect(engine.isLocked(14500), isTrue);
        expect(engine.commit(14500, 0, 'hello'), inconsistent(1));
      },
    );
  });
}
