// Tests of fixture loading and validation (requirements 11.5, 11.6, A25).
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';

Map<String, Object?> validSong() =>
    jsonDecode(jsonEncode(_validSong)) as Map<String, Object?>;

const Map<String, Object?> _validSong = {
  'title': 'Walk',
  'language': 'en',
  'duration_s': 60,
  'video_id': 'aqz-KE-bpKQ',
  'lines': [
    {
      'start_ms': 1000,
      'end_ms': 5000,
      'text': 'Oh - yes',
      'words': [
        {'text': 'Oh', 'expected_ms': 2000},
        {'text': '-', 'expected_ms': null},
        {'text': 'yes', 'expected_ms': 4000},
      ],
    },
    {
      'start_ms': 6000,
      'end_ms': 9000,
      'text': 'Again',
      'words': [
        {'text': 'Again', 'expected_ms': 8000},
      ],
    },
  ],
};

FixtureOutcome parse(Map<String, Object?> song) =>
    parseFixture('assets/fixtures/x.json', jsonEncode(song));

FixtureProblem problemOf(FixtureOutcome outcome) =>
    (outcome as FixtureFailure).problem;

/// An asset bundle that serves a manifest and the given text files.
class _Bundle extends CachingAssetBundle {
  _Bundle(this.files);

  final Map<String, String> files;
  final Set<String> unreadable = {};

  @override
  Future<ByteData> load(String key) async {
    if (key == 'AssetManifest.bin') {
      final manifest = {
        for (final path in files.keys)
          path: [
            {'asset': path},
          ],
        'assets/other/readme.txt': [
          {'asset': 'assets/other/readme.txt'},
        ],
      };
      return const StandardMessageCodec().encodeMessage(manifest)!;
    }
    if (unreadable.contains(key)) throw StateError('unreadable $key');
    final text = files[key];
    if (text == null) throw StateError('missing $key');
    final bytes = Uint8List.fromList(utf8.encode(text));
    return ByteData.sublistView(bytes);
  }
}

void main() {
  group('parseFixture', () {
    test('accepts a valid song and builds the timeline', () {
      final outcome = parse(validSong());
      final song = (outcome as FixtureSong).song;
      expect(song.title, 'Walk');
      expect(song.language, 'en');
      expect(song.durationS, 60);
      expect(song.videoId, 'aqz-KE-bpKQ');
      expect(song.timeline.wordCount, 4);
      expect(song.timeline.lines[0].words[1].expectedMs, isNull);
      expect(song.timeline.lines[0].words[2].expectedMs, 4000);
      expect(outcome.assetPath, 'assets/fixtures/x.json');
    });

    test('rejects a missing field and keeps the title', () {
      final song = validSong()..remove('video_id');
      final outcome = parse(song);
      expect(problemOf(outcome), FixtureProblem.missingField);
      expect((outcome as FixtureFailure).title, 'Walk');
      expect(outcome.detail, 'video_id');
    });

    test('rejects text that is not a JSON object', () {
      expect(
        problemOf(parseFixture('a.json', '[1')),
        FixtureProblem.notJsonObject,
      );
      expect(
        problemOf(parseFixture('a.json', '[]')),
        FixtureProblem.notJsonObject,
      );
    });

    test('rejects a field of the wrong type or an unknown language', () {
      expect(
        problemOf(parse(validSong()..['duration_s'] = '60')),
        FixtureProblem.wrongType,
      );
      expect(
        problemOf(parse(validSong()..['language'] = 'fr')),
        FixtureProblem.unsupportedLanguage,
      );
      expect(
        problemOf(parse(validSong()..['title'] = '')),
        FixtureProblem.wrongType,
      );
    });

    test('rejects a negative time as out of range', () {
      final song = validSong();
      ((song['lines']! as List<Object?>)[0]!
              as Map<String, Object?>)['start_ms'] =
          -1;
      expect(problemOf(parse(song)), FixtureProblem.timeOutOfRange);
    });

    test('rejects decreasing line starts', () {
      final song = validSong();
      final lines = song['lines']! as List<Object?>;
      (lines[1]! as Map<String, Object?>)['start_ms'] = 1000;
      expect(problemOf(parse(song)), FixtureProblem.timesNotIncreasing);
    });

    test('rejects decreasing word times and an end before its start', () {
      final song = validSong();
      final line =
          (song['lines']! as List<Object?>)[0]! as Map<String, Object?>;
      ((line['words']! as List<Object?>)[2]!
              as Map<String, Object?>)['expected_ms'] =
          1500;
      expect(problemOf(parse(song)), FixtureProblem.timesNotIncreasing);
      final other = validSong();
      final first =
          (other['lines']! as List<Object?>)[0]! as Map<String, Object?>;
      first['end_ms'] = 500;
      expect(problemOf(parse(other)), FixtureProblem.timesNotIncreasing);
    });

    test('rejects a duration of 301 s and a time beyond the duration', () {
      expect(
        problemOf(parse(validSong()..['duration_s'] = 301)),
        FixtureProblem.durationOutOfRange,
      );
      expect(
        problemOf(parse(validSong()..['duration_s'] = 8)),
        FixtureProblem.timeBeyondDuration,
      );
    });

    test('rejects a video id that is not 11 characters', () {
      for (final id in ['short', 'typeoke-dev1', 'typeoke dev', '']) {
        expect(
          problemOf(parse(validSong()..['video_id'] = id)),
          FixtureProblem.invalidVideoId,
          reason: id,
        );
      }
    });

    test('requires a time for a scorable word and none for the others', () {
      final missing = validSong();
      var words =
          ((missing['lines']! as List<Object?>)[0]!
                  as Map<String, Object?>)['words']!
              as List<Object?>;
      (words[0]! as Map<String, Object?>)['expected_ms'] = null;
      expect(problemOf(parse(missing)), FixtureProblem.wordWithoutTime);
      final extra = validSong();
      words =
          ((extra['lines']! as List<Object?>)[0]!
                  as Map<String, Object?>)['words']!
              as List<Object?>;
      (words[1]! as Map<String, Object?>)['expected_ms'] = 3000;
      expect(problemOf(parse(extra)), FixtureProblem.timeOnUnscorableWord);
    });

    test('rejects an empty song or a line without words', () {
      expect(
        problemOf(parse(validSong()..['lines'] = <Object?>[])),
        FixtureProblem.wrongType,
      );
      final song = validSong();
      ((song['lines']! as List<Object?>)[0]! as Map<String, Object?>)['words'] =
          <Object?>[];
      expect(problemOf(parse(song)), FixtureProblem.wrongType);
    });
  });

  group('loadFixtures', () {
    test('returns the valid song next to the invalid file', () async {
      final bundle = _Bundle({
        'assets/fixtures/b-good.json': jsonEncode(validSong()),
        'assets/fixtures/a-bad.json': jsonEncode(
          validSong()..['duration_s'] = 301,
        ),
      });
      final outcomes = await loadFixtures(bundle);
      expect(outcomes.map((o) => o.assetPath), [
        'assets/fixtures/a-bad.json',
        'assets/fixtures/b-good.json',
      ]);
      expect(outcomes[0], isA<FixtureFailure>());
      expect(outcomes[1], isA<FixtureSong>());
    });

    test('names a file whose text cannot be read by its file name', () async {
      final bundle = _Bundle({'assets/fixtures/broken.json': '{'});
      final outcomes = await loadFixtures(bundle);
      final failure = outcomes.single as FixtureFailure;
      expect(failure.problem, FixtureProblem.notJsonObject);
      expect(failure.displayName, 'broken.json');
    });

    test('reports an asset that cannot be read as unreadable', () async {
      final bundle = _Bundle({'assets/fixtures/a.json': '{}'})
        ..unreadable.add('assets/fixtures/a.json');
      final failure = (await loadFixtures(bundle)).single as FixtureFailure;
      expect(failure.problem, FixtureProblem.unreadable);
    });

    test('ignores assets outside the fixtures folder', () async {
      final outcomes = await loadFixtures(_Bundle({}));
      expect(outcomes, isEmpty);
    });
  });

  group('packaged fixtures', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    test('both practice songs load and are valid', () async {
      final outcomes = await loadFixtures(rootBundle);
      expect(outcomes.whereType<FixtureSong>().map((o) => o.song.language), [
        'en',
        'es',
      ]);
      expect(outcomes.whereType<FixtureFailure>(), isEmpty);
    });
  });
}
