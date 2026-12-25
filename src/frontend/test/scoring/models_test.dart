import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/config.dart';
import 'package:typeoke_frontend/scoring/models.dart';

const int lines = 8;
const Rejection malformed = Rejection(RejectionReason.malformedEventLog, 1);
const Rejection badSettings = Rejection(
  RejectionReason.malformedPlaySettings,
  null,
);

/// In the browser a JavaScript number has no integer/double distinction: the decoded
/// `1.0` is the integer 1. A whole-number double therefore cannot be told apart from an
/// integer there, unlike on the VM and in Python; the events and results this client
/// parses are written by itself as integers.
const String _webWholeDouble =
    'a whole-number double is an integer in JavaScript numbers';

const String specLog =
    '[{"type":"line","t":11300,"line":0,"text":"Hello"},'
    '{"type":"pause","t":14000},{"type":"resume","t":14000},'
    '{"type":"seek","t":26000,"from":26500}]';

ParseOutcome<List<Event>> log(Object? value, [ScoringConfig? config]) =>
    parseEventLog(value, lines, config ?? defaultConfig);

Map<String, Object?> commit([Map<String, Object?> changes = const {}]) => {
  'type': 'line',
  't': 100,
  'line': 0,
  'text': 'a',
  ...changes,
};

Object? clone(Object? value) => jsonDecode(jsonEncode(value));

ParseOutcome<List<Event>> rejectedAt(int? index) =>
    Rejected(Rejection(RejectionReason.malformedEventLog, index));

void main() {
  group('event log', () {
    test('every event type round trips', () {
      const events = <Event>[
        LineEvent(11300, 0, 'Hello'),
        Pause(14000),
        Resume(14000),
        Seek(26000, 26500),
      ];
      final asJson = eventLogToJson(events);
      expect(asJson, jsonDecode(specLog));
      expect(log(clone(asJson)), Accepted<List<Event>>(events));
    });

    test('spec example log parses', () {
      expect(
        log(decodeJson(specLog)),
        const Accepted<List<Event>>([
          LineEvent(11300, 0, 'Hello'),
          Pause(14000),
          Resume(14000),
          Seek(26000, 26500),
        ]),
      );
    });

    test('empty log is valid', () {
      expect(log(<Object?>[]), const Accepted<List<Event>>([]));
    });

    test('accepted log is unmodifiable', () {
      final outcome = log([commit()]) as Accepted<List<Event>>;
      expect(() => outcome.value.add(const Pause(1)), throwsUnsupportedError);
    });

    for (final value in <Object?>[
      null,
      <String, Object?>{},
      '[]',
      5,
      true,
      {'type': 'pause', 't': 1},
    ]) {
      test('log that is not an array has no index: $value', () {
        expect(log(value), rejectedAt(null));
      });
    }

    final badEvents = <String, Object?>{
      'string': 'pause',
      'null': null,
      'list': <Object?>[],
      'empty object': <String, Object?>{},
      'no type': {'t': 1},
      'unknown type': {'type': 'jump', 't': 1},
      'type number': {'type': 5, 't': 1},
      'type list': {
        'type': ['pause'],
        't': 1,
      },
      'pause without t': {'type': 'pause'},
      'pause extra key': {'type': 'pause', 't': 1, 'extra': 0},
      'resume with from': {'type': 'resume', 't': 1, 'from': 0},
      'seek without from': {'type': 'seek', 't': 1},
      'seek without t': {'type': 'seek', 'from': 1},
      'line without text': {'type': 'line', 't': 1, 'line': 0},
      'line without line': {'type': 'line', 't': 1, 'text': 'a'},
      'line without t': {'type': 'line', 'line': 0, 'text': 'a'},
      'old word commit': {'type': 'commit', 't': 1, 'word': 0, 'text': 'a'},
      't string': {'type': 'pause', 't': '1'},
      't fraction': {'type': 'pause', 't': 1.5},
      't whole double': {'type': 'pause', 't': 1.0},
      't bool': {'type': 'pause', 't': true},
      't null': {'type': 'pause', 't': null},
      't negative': {'type': 'pause', 't': -1},
      't above 2^53 - 1': {'type': 'pause', 't': maxJsonInt + 1},
      'from negative': {'type': 'seek', 't': 1, 'from': -5},
      'from bool': {'type': 'seek', 't': 1, 'from': false},
      'from fraction': {'type': 'seek', 't': 1, 'from': 2.5},
      'line bool': commit({'line': true}),
      'line negative': commit({'line': -1}),
      'line whole double': commit({'line': 1.0}),
      'line at line count': commit({'line': lines}),
      'text empty': commit({'text': ''}),
      'text number': commit({'text': 5}),
      'text null': commit({'text': null}),
      'text 301 chars': commit({'text': 'x' * 301}),
      'text high surrogate': commit({'text': 'a\u{D800}b'}),
      'text low surrogate': commit({'text': '\u{DFFF}'}),
      'line t negative': commit({'t': -1}),
    };
    badEvents.forEach((name, event) {
      test(
        'malformed event reports its index: $name',
        () {
          expect(
            log([
              {'type': 'pause', 't': 0},
              event,
            ]),
            rejectedAt(1),
          );
        },
        skip: kIsWeb && name.contains('whole double') ? _webWholeDouble : null,
      );
    });

    test('first malformed event wins over later ones', () {
      expect(
        log([
          commit(),
          'x',
          {'type': 'bad'},
        ]),
        rejectedAt(1),
      );
    });

    test('text limits are in code points', () {
      final longest = 'x' * 300;
      final emojis = '\u{1F600}' * 300;
      expect(
        log([
          commit({'text': longest}),
        ]),
        Accepted<List<Event>>([LineEvent(100, 0, longest)]),
      );
      expect(
        log([
          commit({'text': emojis}),
        ]),
        Accepted<List<Event>>([LineEvent(100, 0, emojis)]),
      );
      expect(
        log([
          commit({'text': '\u{1F600}' * 301}),
        ]),
        rejectedAt(0),
      );
    });

    test('text limit follows the configuration', () {
      const config = ScoringConfig(maxTypedChars: 3);
      expect(
        log([
          commit({'text': 'abc'}),
        ], config),
        const Accepted<List<Event>>([LineEvent(100, 0, 'abc')]),
      );
      expect(
        log([
          commit({'text': 'abcd'}),
        ], config),
        rejectedAt(0),
      );
    });

    test('largest integer is accepted and minus zero is zero', () {
      final decoded = decodeJson(
        '[{"type":"pause","t":9007199254740991},{"type":"pause","t":-0}]',
      );
      expect(
        log(decoded),
        const Accepted<List<Event>>([Pause(maxJsonInt), Pause(0)]),
      );
    });

    test('paired surrogates decode to a valid character', () {
      final paired = decodeJson(
        '[{"type":"line","t":1,"line":0,"text":"\\ud83d\\ude00"}]',
      );
      expect(
        log(paired),
        const Accepted<List<Event>>([LineEvent(1, 0, '\u{1F600}')]),
      );
      final lone = decodeJson(
        '[{"type":"line","t":1,"line":0,"text":"\\ud83d"}]',
      );
      expect(log(lone), rejectedAt(0));
    });

    test('the line index is checked against the timeline size', () {
      ParseOutcome<List<Event>> parse(int line, int count) => parseEventLog(
        [
          commit({'line': line}),
        ],
        count,
        defaultConfig,
      );
      expect(
        parse(0, 1),
        const Accepted<List<Event>>([LineEvent(100, 0, 'a')]),
      );
      expect(parse(1, 1), rejectedAt(0));
      expect(parse(0, 0), rejectedAt(0));
    });
  });

  group('outcome and event equality', () {
    test('outcomes of different kinds are never equal', () {
      expect(const Accepted<int>(1), isNot(const Rejected<int>(badSettings)));
      expect(const Rejected<int>(badSettings), isNot(const Accepted<int>(1)));
      expect(const Accepted<int>(1), const Accepted<int>(1));
      expect(const Accepted<int>(1).hashCode, const Accepted<int>(1).hashCode);
      expect(const Accepted<int>(1) == const Accepted<int>(2), isFalse);
      expect(
        const Accepted<List<Event>>([Pause(1)]).hashCode,
        const Accepted<List<Event>>([Pause(1)]).hashCode,
      );
      expect(
        const Accepted<List<Event>>([Pause(1)]) ==
            const Accepted<List<Event>>([Pause(2)]),
        isFalse,
      );
      expect(
        const Accepted<List<Event>>([Pause(1)]) ==
            const Accepted<List<Event>>([Pause(1), Pause(1)]),
        isFalse,
      );
      expect(
        const Rejected<int>(badSettings).hashCode,
        const Rejected<int>(badSettings).hashCode,
      );
    });

    test('events differ by type and fields', () {
      const all = <Event>[
        LineEvent(1, 0, 'a'),
        LineEvent(1, 1, 'a'),
        Pause(1),
        Resume(1),
        Seek(1, 2),
        Seek(1, 3),
      ];
      for (var i = 0; i < all.length; i++) {
        for (var j = 0; j < all.length; j++) {
          expect(all[i] == all[j], i == j);
        }
      }
      expect(
        const LineEvent(1, 0, 'a').hashCode,
        const LineEvent(1, 0, 'a').hashCode,
      );
      expect(const Pause(1).hashCode, const Pause(1).hashCode);
      expect(const Resume(1).hashCode, const Resume(1).hashCode);
      expect(const Seek(1, 2).hashCode, const Seek(1, 2).hashCode);
    });
  });

  group('play settings', () {
    for (final accent in [true, false]) {
      for (final caseFlag in [true, false]) {
        test('round trip accent=$accent case=$caseFlag', () {
          final settings = PlaySettings(
            accentInsensitive: accent,
            caseInsensitive: caseFlag,
          );
          final asJson = playSettingsToJson(settings);
          expect(asJson, {
            'accent_insensitive': accent,
            'case_insensitive': caseFlag,
            'speed_pct': 100,
          });
          expect(parsePlaySettings(clone(asJson)), Accepted(settings));
        });
      }
    }

    test('equality and hash', () {
      const a = PlaySettings(accentInsensitive: true, caseInsensitive: true);
      const b = PlaySettings(accentInsensitive: true, caseInsensitive: false);
      const c = PlaySettings(accentInsensitive: false, caseInsensitive: true);
      expect(a == b, isFalse);
      expect(a == c, isFalse);
      expect(a.hashCode, a.hashCode);
      expect(
        a,
        const PlaySettings(accentInsensitive: true, caseInsensitive: true),
      );
    });

    test('every offered speed round trips and distinguishes plays', () {
      const base = PlaySettings(accentInsensitive: true, caseInsensitive: true);
      for (final speed in speedPcts) {
        final settings = base.copyWith(speedPct: speed);
        expect(
          parsePlaySettings(clone(playSettingsToJson(settings))),
          Accepted(settings),
        );
        expect(settings == base, speed == 100);
      }
    });

    final malformedSettings = <String, Object?>{
      'null': null,
      'list': <Object?>[],
      'string': 'true',
      'empty': <String, Object?>{},
      'only flags': {'accent_insensitive': true, 'case_insensitive': true},
      'case int': {
        'accent_insensitive': true,
        'case_insensitive': 1,
        'speed_pct': 100,
      },
      'speed not offered': {
        'accent_insensitive': true,
        'case_insensitive': true,
        'speed_pct': 50,
      },
      'speed string': {
        'accent_insensitive': true,
        'case_insensitive': true,
        'speed_pct': '100',
      },
      'speed bool': {
        'accent_insensitive': true,
        'case_insensitive': true,
        'speed_pct': true,
      },
      'speed double': {
        'accent_insensitive': true,
        'case_insensitive': true,
        'speed_pct': 75.5,
      },
      'extra key': {
        'accent_insensitive': true,
        'case_insensitive': true,
        'speed_pct': 100,
        'locale': 'es',
      },
    };
    malformedSettings.forEach((name, value) {
      test('malformed play settings have no index: $name', () {
        expect(
          parsePlaySettings(value),
          const Rejected<PlaySettings>(badSettings),
        );
      });
    });
  });

  group('rejection', () {
    for (final reason in RejectionReason.values) {
      for (final index in <int?>[null, 0, 7]) {
        test('round trip ${reason.wire} $index', () {
          final rejection = Rejection(reason, index);
          final asJson = rejectionToJson(rejection);
          expect(asJson, {'reason': reason.wire, 'event_index': index});
          expect(rejectionFromJson(clone(asJson)), rejection);
          expect(rejection.hashCode, Rejection(reason, index).hashCode);
        });
      }
    }

    test('rejections differ by reason and index', () {
      const base = Rejection(RejectionReason.nonMonotonicTime, 1);
      expect(
        base == const Rejection(RejectionReason.nonMonotonicTime, 2),
        isFalse,
      );
      expect(
        base == const Rejection(RejectionReason.malformedEventLog, 1),
        isFalse,
      );
      expect(base == Object(), isFalse);
    });

    final bad = <String, Object?>{
      'null': null,
      'no index': {'reason': 'NON_MONOTONIC_TIME'},
      'unknown reason': {'reason': 'OTHER', 'event_index': 1},
      'reason number': {'reason': 5, 'event_index': 1},
      'index negative': {'reason': 'NON_MONOTONIC_TIME', 'event_index': -1},
      'index string': {'reason': 'NON_MONOTONIC_TIME', 'event_index': '1'},
      'extra key': {
        'reason': 'NON_MONOTONIC_TIME',
        'event_index': 1,
        'extra': 0,
      },
    };
    bad.forEach((name, value) {
      test('another shape throws: $name', () {
        expect(() => rejectionFromJson(value), throwsFormatException);
      });
    });
  });

  group('timeline', () {
    Map<String, Object?> timelineJson() => {
      'lines': [
        {
          'start_ms': 10000,
          'end_ms': 16000,
          'text': 'Hello, bright moon',
          'words': [
            {'text': 'Hello,', 'expected_ms': 11800},
            {'text': 'bright', 'expected_ms': 13960},
            {'text': 'moon', 'expected_ms': 15400},
          ],
        },
        {'start_ms': 20000, 'end_ms': 24000, 'text': '', 'words': <Object?>[]},
        {
          'start_ms': 40000,
          'end_ms': 44000,
          'text': 'Oh — yes',
          'words': [
            {'text': 'Oh', 'expected_ms': 41440},
            {'text': '—', 'expected_ms': null},
            {'text': 'yes', 'expected_ms': 43600},
          ],
        },
      ],
    };

    test('round trips', () {
      final timeline = timelineFromJson(timelineJson());
      expect(timeline.wordCount, 6);
      expect(timeline.lines[2].words[1], const Word('—', null));
      expect(timelineToJson(timeline), timelineJson());
      expect(timelineFromJson(clone(timelineToJson(timeline))), timeline);
      expect(timeline.hashCode, timelineFromJson(timelineJson()).hashCode);
      expect(
        timeline.lines[0].hashCode,
        timelineFromJson(timelineJson()).lines[0].hashCode,
      );
    });

    test('a line over 10000 code points is invalid', () {
      Map<String, Object?> oneWord(String text) => {
        'lines': [
          {
            'start_ms': 0,
            'end_ms': 1000,
            'text': text,
            'words': [
              {'text': text, 'expected_ms': 0},
            ],
          },
        ],
      };
      expect(timelineFromJson(oneWord('a' * 10000)).wordCount, 1);
      expect(
        () => timelineFromJson(oneWord('a' * 10001)),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('10000'),
          ),
        ),
      );
      // 5001 letters with one mark each: 5001 under the song form, 10002 with
      // accents kept (the longest form, section 1.6).
      expect(
        () => timelineFromJson(oneWord('a\u0301' * 5001)),
        throwsFormatException,
      );
    });

    test('empty timeline is valid', () {
      expect(timelineFromJson({'lines': <Object?>[]}), const Timeline([]));
      expect(const Timeline([]).wordCount, 0);
    });

    test('parsed lists are unmodifiable', () {
      final timeline = timelineFromJson(timelineJson());
      expect(() => timeline.lines.removeLast(), throwsUnsupportedError);
      expect(() => timeline.lines[0].words.clear(), throwsUnsupportedError);
    });

    test('equality distinguishes fields', () {
      const line = Line(1, 2, 'a', [Word('a', 1)]);
      expect(line == const Line(1, 2, 'a', [Word('a', 1)]), isTrue);
      expect(line == const Line(0, 2, 'a', [Word('a', 1)]), isFalse);
      expect(line == const Line(1, 3, 'a', [Word('a', 1)]), isFalse);
      expect(line == const Line(1, 2, 'b', [Word('a', 1)]), isFalse);
      expect(line == const Line(1, 2, 'a', [Word('a', 2)]), isFalse);
      expect(line == const Line(1, 2, 'a', []), isFalse);
      expect(line == Object(), isFalse);
      expect(const Word('a', 1) == const Word('b', 1), isFalse);
      expect(const Word('a', 1) == const Word('a', null), isFalse);
      expect(const Word('a', 1).hashCode, const Word('a', 1).hashCode);
      expect(const Timeline([line]) == const Timeline([]), isFalse);
      expect(const Timeline([line]) == Object(), isFalse);
    });

    Map<String, Object?> changed(List<Object> path, Object? value) {
      final copy = clone(timelineJson());
      Object? target = copy;
      for (final step in path.take(path.length - 1)) {
        target = step is int
            ? (target! as List<Object?>)[step]
            : (target! as Map<String, Object?>)[step];
      }
      final last = path.last;
      if (last is int) {
        (target! as List<Object?>)[last] = value;
      } else {
        (target! as Map<String, Object?>)[last as String] = value;
      }
      return copy! as Map<String, Object?>;
    }

    final invalid = <String, Object?>{
      'null': null,
      'empty object': <String, Object?>{},
      'lines object': {'lines': <String, Object?>{}},
      'extra key': {'lines': <Object?>[], 'extra': 1},
      'start fraction': changed(['lines', 0, 'start_ms'], 1.5),
      'start negative': changed(['lines', 0, 'start_ms'], -1),
      'end before start': changed(['lines', 0, 'end_ms'], 9999),
      'text number': changed(['lines', 0, 'text'], 5),
      'words string': changed(['lines', 0, 'words'], 'x'),
      'line extra key': changed(['lines', 0, 'extra'], 1),
      'line starts decrease': changed(['lines', 1, 'start_ms'], 5000),
      'word text empty': changed(['lines', 0, 'words', 0, 'text'], ''),
      'word text number': changed(['lines', 0, 'words', 0, 'text'], 1),
      'expected string': changed(['lines', 0, 'words', 0, 'expected_ms'], '1'),
      'expected decrease': changed([
        'lines',
        0,
        'words',
        1,
        'expected_ms',
      ], 100),
      'word string': changed(['lines', 0, 'words', 0], 'word'),
    };
    invalid.forEach((name, value) {
      test('invalid timeline throws: $name', () {
        expect(() => timelineFromJson(value), throwsFormatException);
      });
    });
  });

  group('play result', () {
    const result = PlayResult(
      settings: PlaySettings(accentInsensitive: true, caseInsensitive: true),
      score: 170,
      accuracyBp: 6222,
      hitRateBp: 6667,
      maxCombo: 2,
      rank: Rank.b,
      seeked: false,
      scorableLines: 3,
      hitLines: 2,
      maxBaseScore: 260,
      lines: [
        LineResult(
          line: 0,
          timing: Timing.onTime,
          accuracy: Accuracy(13, 15),
          points: 130,
          bonus: 0,
        ),
        LineResult(
          line: 2,
          timing: Timing.miss,
          accuracy: Accuracy(0, 1),
          points: 0,
          bonus: 0,
        ),
      ],
    );

    test('round trips with every field', () {
      final asJson = resultToJson(result);
      expect(asJson.keys.toList(), [
        'settings',
        'score',
        'accuracy_bp',
        'hit_rate_bp',
        'max_combo',
        'rank',
        'seeked',
        'scorable_lines',
        'hit_lines',
        'max_base_score',
        'lines',
      ]);
      expect(asJson['settings'], {
        'accent_insensitive': true,
        'case_insensitive': true,
        'speed_pct': 100,
      });
      final again = resultFromJson(clone(asJson));
      expect(again, result);
      expect(again.hashCode, result.hashCode);
      expect(again.lines.first.hashCode, result.lines.first.hashCode);
      expect(const Accuracy(1, 2).hashCode, const Accuracy(1, 2).hashCode);
    });

    test('equality distinguishes every field', () {
      final base = resultToJson(result);
      for (final change in <String, Object?>{
        'score': 171,
        'accuracy_bp': 1,
        'hit_rate_bp': 1,
        'max_combo': 3,
        'rank': 'A',
        'seeked': true,
        'scorable_lines': 9,
        'hit_lines': 1,
        'max_base_score': 1,
        'settings': {
          'accent_insensitive': false,
          'case_insensitive': true,
          'speed_pct': 100,
        },
        'lines': <Object?>[],
      }.entries) {
        final other = resultFromJson(
          clone({...base, change.key: change.value}),
        );
        expect(other == result, isFalse, reason: change.key);
      }
      expect(result == Object(), isFalse);
    });

    test('line results differ by field', () {
      const line = LineResult(
        line: 1,
        timing: Timing.late,
        accuracy: Accuracy(1, 2),
        points: 3,
        bonus: 0,
      );
      final base = resultToJson(result);
      final json = (base['lines']! as List<Object?>)[0]! as Map;
      for (final change in <String, Object?>{
        'line': 1,
        'timing': 'LATE',
        'accuracy': {'num': 1, 'den': 2},
        'points': 1,
        'bonus': 50,
      }.entries) {
        final other = resultFromJson(
          clone({
            ...base,
            'lines': [
              {...json, change.key: change.value},
            ],
          }),
        );
        expect(other.lines.single == result.lines.first, isFalse);
      }
      expect(line == Object(), isFalse);
    });

    Object? changed(List<Object> path, Object? value) {
      final copy = clone(resultToJson(result));
      Object? target = copy;
      for (final step in path.take(path.length - 1)) {
        target = step is int
            ? (target! as List<Object?>)[step]
            : (target! as Map<String, Object?>)[step];
      }
      (target! as Map<String, Object?>)[path.last as String] = value;
      return copy;
    }

    final invalid = <String, Object?>{
      'null': null,
      'empty object': <String, Object?>{},
      'extra key': changed(['extra'], 1),
      'settings missing key': changed(
        ['settings'],
        {'accent_insensitive': true},
      ),
      'score fraction': changed(['score'], 1.5),
      'score bool': changed(['score'], true),
      'score negative': changed(['score'], -1),
      'rank unknown': changed(['rank'], 'E'),
      'rank number': changed(['rank'], 1),
      'seeked number': changed(['seeked'], 0),
      'lines object': changed(['lines'], <String, Object?>{}),
      'line extra key': changed(['lines', 0, 'extra'], 1),
      'timing unknown': changed(['lines', 0, 'timing'], 'PERFECT'),
      'timing null': changed(['lines', 0, 'timing'], null),
      'accuracy missing den': changed(['lines', 0, 'accuracy'], {'num': 1}),
      'accuracy den fraction': changed(['lines', 0, 'accuracy', 'den'], 1.0),
    };
    invalid.forEach((name, value) {
      test(
        'invalid play result throws: $name',
        () {
          expect(() => resultFromJson(value), throwsFormatException);
        },
        skip: kIsWeb && name == 'accuracy den fraction'
            ? _webWholeDouble
            : null,
      );
    });
  });

  group('decoder', () {
    for (final text in [
      '{"a": NaN}',
      '[Infinity]',
      '[-Infinity]',
      '{"a": 1, "a": 2}',
      '[{"b": 1, "b": 1}]',
      '{"a": {"x": 1}, "b": [{"y": 1, "y": 2}]}',
      '{"a": 1, "\\u0061": 2}',
      '{"a\\"": 1, "a\\"": 2}',
      '[1,',
    ]) {
      test('rejects invalid input: $text', () {
        expect(() => decodeJson(text), throwsFormatException);
      });
    }

    test('accepts the same key in different objects and as a value', () {
      expect(
        decodeJson(
          '{"a": {"a": 1}, "b": [{"a": "a"}, {"a": "a,{"}], "c": "a"}',
        ),
        {
          'a': {'a': 1},
          'b': [
            {'a': 'a'},
            {'a': 'a,{'},
          ],
          'c': 'a',
        },
      );
      expect(decodeJson('{}'), <String, Object?>{});
      expect(decodeJson('[[], {}]'), [<Object?>[], <String, Object?>{}]);
    });

    test('keeps numbers as written', skip: kIsWeb ? _webWholeDouble : null, () {
      final decoded = decodeJson('[1, 1.0, 1e2, true]')! as List<Object?>;
      expect(decoded.map((e) => e.runtimeType.toString()).toList(), [
        'int',
        'double',
        'double',
        'bool',
      ]);
    });

    test('isValidInt excludes a whole-number double on the VM', () {
      expect(isValidInt(1.0), isFalse);
    }, skip: kIsWeb ? _webWholeDouble : null);

    test('isValidInt excludes bool, double and range', () {
      expect(isValidInt(0), isTrue);
      expect(isValidInt(maxJsonInt), isTrue);
      expect(isValidInt(true), isFalse);
      expect(isValidInt(1.5), isFalse);
      expect(isValidInt(-1), isFalse);
      expect(isValidInt(maxJsonInt + 1), isFalse);
      expect(isValidInt('1'), isFalse);
    });
  });
}
