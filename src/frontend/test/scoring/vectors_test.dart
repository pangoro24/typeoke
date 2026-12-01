@TestOn('vm')
library;

// Golden vector runner (section 17 of docs/scoring.md), Dart side. Mirror of
// src/backend/tests/test_vectors.py.
//
// Every file of testdata/scoring/vectors/ is decoded with the canonical decoder
// (`decodeJson`: strict JSON, duplicate keys rejected as in Python), checked against
// config.json (the vector configuration equals the canonical one with the declared
// overrides applied), and scored two ways: event by event through a ScoringEngine and
// through `replay`. Both must equal the expected result or rejection, field by field,
// and each other. The full JSON Schema validation (extra fields, wrong types) is done
// by the Python runner; here the fields that are read are checked as they are used.
// For a vector whose options are not both on, the twin (same timeline, events and
// configuration with both options on) must not score any word higher (6.11).
//
// The outcome of every vector is written to build/vector-report-dart.json at the
// repository root (ignored by git) for the parity check of task 4.4.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/config.dart';
import 'package:typeoke_frontend/scoring/engine.dart';
import 'package:typeoke_frontend/scoring/models.dart';

/// `flutter test` runs from `src/frontend`; the vectors are in the repository root.
final Directory _scoringDir = Directory('../../testdata/scoring');
final Directory _vectorDir = Directory('${_scoringDir.path}/vectors');
final File _reportFile = File('../../build/vector-report-dart.json');
const Map<String, Object?> _bothOnJson = {
  'accent_insensitive': true,
  'case_insensitive': true,
};

typedef Problems = List<String>;

Object? _readJson(File file) => decodeJson(file.readAsStringSync());

/// A vector holds integers only (D22): the first float in a decoded value, or null.
String? _findFloat(Object? value, [String where = r'$']) {
  if (value is double) {
    return where;
  }
  final children = switch (value) {
    final Map<String, Object?> map => [
      for (final e in map.entries) ('$where.${e.key}', e.value),
    ],
    final List<Object?> list => [
      for (final (i, item) in list.indexed) ('$where[$i]', item),
    ],
    _ => const <(String, Object?)>[],
  };
  for (final (childWhere, child) in children) {
    final found = _findFloat(child, childWhere);
    if (found != null) {
      return found;
    }
  }
  return null;
}

/// Paths where two JSON values differ; a bool never equals an int.
Problems differences(Object? expected, Object? actual, [String where = r'$']) {
  if (expected is Map<String, Object?> && actual is Map<String, Object?>) {
    final found = <String>[];
    final keys = {...expected.keys, ...actual.keys}.toList()..sort();
    for (final key in keys) {
      if (!expected.containsKey(key) || !actual.containsKey(key)) {
        found.add('$where.$key: present on one side only');
      } else {
        found.addAll(differences(expected[key], actual[key], '$where.$key'));
      }
    }
    return found;
  }
  if (expected is List<Object?> && actual is List<Object?>) {
    if (expected.length != actual.length) {
      return [
        '$where: ${expected.length} items expected, ${actual.length} found',
      ];
    }
    return [
      for (var i = 0; i < expected.length; i++)
        ...differences(expected[i], actual[i], '$where[$i]'),
    ];
  }
  if (expected.runtimeType != actual.runtimeType || expected != actual) {
    return ['$where: expected $expected, found $actual'];
  }
  return const [];
}

Problems configProblems(
  Map<String, Object?> canonical,
  Map<String, Object?> doc,
) {
  final config = doc['config'];
  final overrides = doc['overrides'];
  if (config is! Map<String, Object?> || overrides is! Map<String, Object?>) {
    return ['config and overrides must be objects'];
  }
  final problems = <String>[];
  for (final MapEntry(:key, :value) in overrides.entries) {
    if (!canonical.containsKey(key)) {
      problems.add('overrides.$key is not a configuration key');
    } else if (canonical[key] == value &&
        canonical[key].runtimeType == value.runtimeType) {
      problems.add('overrides.$key repeats the canonical value $value');
    }
  }
  return problems + differences({...canonical, ...overrides}, config, 'config');
}

/// The engine fed one event at a time, as the live game does.
ParseOutcome<PlayResult> runEventByEvent(
  Timeline timeline,
  Object? rawSettings,
  Object? rawEvents,
  ScoringConfig config,
) {
  final settings = parsePlaySettings(rawSettings);
  if (settings is! Accepted<PlaySettings>) {
    return Rejected((settings as Rejected<PlaySettings>).rejection);
  }
  final events = parseEventLog(rawEvents, timeline.wordCount, config);
  if (events is! Accepted<List<Event>>) {
    return Rejected((events as Rejected<List<Event>>).rejection);
  }
  final engine = ScoringEngine(timeline, settings.value, config);
  for (final event in events.value) {
    if (event is! Seek) {
      engine.advanceTo(event.t);
    }
    final rejection = switch (event) {
      Commit(:final t, :final word, :final text) => engine.commit(
        t,
        word,
        text,
      ),
      Pause(:final t) => engine.pause(t),
      Resume(:final t) => engine.resume(t),
      Seek(:final t, :final fromMs) => engine.seek(t, fromMs),
    };
    if (rejection != null) {
      return Rejected(rejection);
    }
  }
  return Accepted(engine.finish());
}

Problems _compareOutcome(
  String way,
  ParseOutcome<PlayResult> outcome,
  Map<String, Object?> expected,
) {
  switch (outcome) {
    case Rejected(:final rejection):
      final want = expected['rejection'];
      if (want == null) {
        return [
          '$way: rejected as ${rejection.reason.wire} at '
              '${rejection.eventIndex}, a result was expected',
        ];
      }
      return differences(want, rejectionToJson(rejection), '$way.rejection');
    case Accepted(:final value):
      final want = expected['result'];
      if (want == null) {
        return ['$way: scored, a rejection was expected'];
      }
      return differences(want, resultToJson(value), '$way.result');
  }
}

Problems twinProblems(
  Timeline timeline,
  ScoringConfig config,
  Object? rawEvents,
  PlayResult own,
) {
  if (own.settings ==
      const PlaySettings(accentInsensitive: true, caseInsensitive: true)) {
    return const [];
  }
  final twin = replay(timeline, _bothOnJson, rawEvents, config);
  if (twin is! Accepted<PlayResult>) {
    final rejection = (twin as Rejected<PlayResult>).rejection;
    return ['twin with both options on is rejected: ${rejection.reason.wire}'];
  }
  final other = twin.value;
  final problems = <String>[];
  if (own.maxBaseScore != other.maxBaseScore ||
      own.scorableWords != other.scorableWords) {
    problems.add(
      'twin: max_base_score or scorable_words depends on the play settings',
    );
  }
  if (own.score > other.score) {
    problems.add(
      'twin: score ${own.score} is above the both-on score ${other.score}',
    );
  }
  final mine = [for (final line in own.lines) ...line.words];
  final theirs = [for (final line in other.lines) ...line.words];
  for (var i = 0; i < mine.length; i++) {
    final (a, b) = (mine[i], theirs[i]);
    if (a.accuracy.num * b.accuracy.den > b.accuracy.num * a.accuracy.den) {
      problems.add(
        'twin: word ${a.word} has more accuracy than with both options on',
      );
    }
    if (a.points > b.points) {
      problems.add(
        'twin: word ${a.word} has more points than with both options on',
      );
    }
  }
  return problems;
}

Problems vectorProblems(
  String name,
  Map<String, Object?> canonical,
  File file,
) {
  final Object? decoded;
  try {
    decoded = _readJson(file);
  } on FormatException catch (error) {
    return ['file is not a valid vector: ${error.message}'];
  }
  if (decoded is! Map<String, Object?>) {
    return ['a vector must be a JSON object'];
  }
  final float = _findFloat(decoded);
  if (float != null) {
    return ['a vector never contains a fraction or an exponent: $float'];
  }
  final expected = decoded['expected'];
  if (expected is! Map<String, Object?> ||
      (expected.containsKey('result') == expected.containsKey('rejection'))) {
    return ['expected must hold exactly one of result and rejection'];
  }
  final problems = <String>[];
  if (decoded['name'] != name) {
    problems.add('name ${decoded['name']} differs from the file name $name');
  }
  problems.addAll(configProblems(canonical, decoded));
  final Timeline timeline;
  final ScoringConfig config;
  try {
    timeline = timelineFromJson(decoded['timeline']);
    config = ScoringConfig.fromMap(decoded['config']! as Map<String, Object?>);
  } on Object catch (error) {
    return [...problems, 'timeline or configuration is not valid: $error'];
  }
  final settings = decoded['settings'];
  final events = decoded['events'];
  final eventByEvent = runEventByEvent(timeline, settings, events, config);
  final replayed = replay(timeline, settings, events, config);
  problems
    ..addAll(_compareOutcome('event-by-event', eventByEvent, expected))
    ..addAll(_compareOutcome('replay', replayed, expected));
  if (problems.isEmpty && replayed is Accepted<PlayResult>) {
    problems.addAll(twinProblems(timeline, config, events, replayed.value));
  }
  return problems;
}

void main() {
  final canonical =
      _readJson(File('${_scoringDir.path}/config.json'))!
          as Map<String, Object?>;
  final files =
      _vectorDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  String nameOf(File f) =>
      f.uri.pathSegments.last.replaceFirst(RegExp(r'\.json$'), '');
  final outcomes = <String, bool>{};

  tearDownAll(() {
    final report = {
      'runner': 'dart',
      'vectors': [
        for (final file in files)
          {'name': nameOf(file), 'passed': outcomes[nameOf(file)] ?? false},
      ],
    };
    _reportFile.parent.createSync(recursive: true);
    _reportFile.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(report)}\n',
    );
  });

  test('the vector directory is not empty', () {
    expect(files, isNotEmpty);
  });

  for (final file in files) {
    final name = nameOf(file);
    test('vector $name', () {
      final problems = vectorProblems(name, canonical, file);
      outcomes[name] = problems.isEmpty;
      expect(problems, isEmpty);
    });
  }

  test(
    'the canonical decoder rejects duplicate keys and non-finite numbers',
    () {
      expect(() => decodeJson('{"a": 1, "a": 2}'), throwsFormatException);
      expect(() => decodeJson('{"a": NaN}'), throwsFormatException);
    },
  );

  test('a changed expected value is reported', () {
    final doc =
        _readJson(File('${_vectorDir.path}/worked-play-section-14-6.json'))!
            as Map<String, Object?>;
    final result =
        (doc['expected']! as Map<String, Object?>)['result']!
            as Map<String, Object?>;
    result['score'] = (result['score']! as int) + 1;
    final timeline = timelineFromJson(doc['timeline']);
    final config = ScoringConfig.fromMap(
      doc['config']! as Map<String, Object?>,
    );
    final outcome = replay(timeline, doc['settings'], doc['events'], config);
    expect(
      _compareOutcome(
        'replay',
        outcome,
        doc['expected']! as Map<String, Object?>,
      ),
      hasLength(1),
    );
  });
}
