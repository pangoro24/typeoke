/// Loading and validation of the song fixtures packaged with the application.
///
/// Every `.json` file under `assets/fixtures/` is read from the asset bundle (no
/// network) and checked against the finished-song shape of
/// `testdata/fixture.schema.json` (`#/$defs/fullSong`) plus the cross-field rules
/// of requirements 11.5 and 11.6. Each file yields a [FixtureSong] or a
/// [FixtureFailure]; one invalid file never blocks the others (A25).
///
/// A word that is not scorable (empty under the song normalization, section 3.2
/// of `docs/scoring.md`) must carry `expected_ms: null`, and every scorable word
/// must carry an integer time; this is the scoring document's rule 9 and the
/// schema's "null for an empty-normalized word".
library;

import 'dart:convert';

import 'package:flutter/services.dart';

import '../scoring/models.dart';
import '../scoring/text.dart';

const String _fixturesFolder = 'assets/fixtures/';
const int _maxDurationS = 300;
final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');
const Set<String> _languages = {'en', 'es'};

/// Why a fixture was rejected.
enum FixtureProblem {
  unreadable,
  notJsonObject,
  missingField,
  wrongType,
  unsupportedLanguage,
  durationOutOfRange,
  invalidVideoId,
  timeOutOfRange,
  timesNotIncreasing,
  timeBeyondDuration,
  wordWithoutTime,
  timeOnUnscorableWord,
}

/// A valid song read from a fixture file.
class Song {
  const Song({
    required this.title,
    required this.language,
    required this.durationS,
    required this.videoId,
    required this.timeline,
  });

  final String title;
  final String language;
  final int durationS;
  final String videoId;
  final Timeline timeline;
}

/// The outcome for one fixture file.
sealed class FixtureOutcome {
  const FixtureOutcome(this.assetPath);

  /// Path of the file in the asset bundle.
  final String assetPath;
}

/// A fixture that passed validation.
final class FixtureSong extends FixtureOutcome {
  const FixtureSong(super.assetPath, this.song);

  final Song song;
}

/// A fixture that failed validation; it stays in the list as unavailable (A25).
final class FixtureFailure extends FixtureOutcome {
  const FixtureFailure(
    super.assetPath,
    this.problem,
    this.detail, {
    this.title,
  });

  final FixtureProblem problem;

  /// The offending field or position, for the message.
  final String detail;

  /// The title when it could be read.
  final String? title;

  /// The title, or the file name when the title cannot be read.
  String get displayName => title ?? assetPath.split('/').last;
}

class _Invalid implements Exception {
  const _Invalid(this.problem, this.detail);

  final FixtureProblem problem;
  final String detail;
}

/// Loads and validates every fixture of the bundle, ordered by file path.
Future<List<FixtureOutcome>> loadFixtures(AssetBundle bundle) async {
  final manifest = await AssetManifest.loadFromAssetBundle(bundle);
  final paths =
      manifest
          .listAssets()
          .where((p) => p.startsWith(_fixturesFolder) && p.endsWith('.json'))
          .toList()
        ..sort();
  final outcomes = <FixtureOutcome>[];
  for (final path in paths) {
    try {
      outcomes.add(parseFixture(path, await bundle.loadString(path)));
    } on Object {
      outcomes.add(FixtureFailure(path, FixtureProblem.unreadable, 'asset'));
    }
  }
  return outcomes;
}

/// Parses and validates the text of one fixture file.
FixtureOutcome parseFixture(String assetPath, String source) {
  Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException {
    return FixtureFailure(assetPath, FixtureProblem.notJsonObject, 'JSON');
  }
  if (decoded is! Map<String, Object?>) {
    return FixtureFailure(assetPath, FixtureProblem.notJsonObject, 'root');
  }
  final rawTitle = decoded['title'];
  final title = rawTitle is String && rawTitle.isNotEmpty ? rawTitle : null;
  try {
    return FixtureSong(assetPath, _song(decoded));
  } on _Invalid catch (error) {
    return FixtureFailure(assetPath, error.problem, error.detail, title: title);
  }
}

Song _song(Map<String, Object?> json) {
  final title = _string(json, 'title');
  final language = _string(json, 'language');
  if (!_languages.contains(language)) {
    throw _Invalid(FixtureProblem.unsupportedLanguage, language);
  }
  final durationS = _int(json, 'duration_s');
  if (durationS < 1 || durationS > _maxDurationS) {
    throw _Invalid(FixtureProblem.durationOutOfRange, '$durationS');
  }
  final videoId = _string(json, 'video_id', allowEmpty: true);
  if (!_videoIdPattern.hasMatch(videoId)) {
    throw const _Invalid(FixtureProblem.invalidVideoId, 'video_id');
  }
  final rawLines = _field(json, 'lines');
  if (rawLines is! List<Object?> || rawLines.isEmpty) {
    throw const _Invalid(FixtureProblem.wrongType, 'lines');
  }
  final lines = <Line>[];
  var previousStart = -1;
  var previousWordTime = -1;
  for (var i = 0; i < rawLines.length; i++) {
    final raw = rawLines[i];
    if (raw is! Map<String, Object?>) {
      throw _Invalid(FixtureProblem.wrongType, 'lines[$i]');
    }
    final line = _line(raw, i, durationS * 1000, previousWordTime);
    if (line.startMs <= previousStart) {
      throw _Invalid(FixtureProblem.timesNotIncreasing, 'lines[$i].start_ms');
    }
    previousStart = line.startMs;
    for (final word in line.words) {
      final time = word.expectedMs;
      if (time != null) previousWordTime = time;
    }
    lines.add(line);
  }
  return Song(
    title: title,
    language: language,
    durationS: durationS,
    videoId: videoId,
    timeline: Timeline(lines),
  );
}

Line _line(
  Map<String, Object?> json,
  int index,
  int durationMs,
  int previousWordTime,
) {
  final where = 'lines[$index]';
  final start = _time(json, 'start_ms', where, durationMs);
  final end = _time(json, 'end_ms', where, durationMs);
  if (end < start) {
    throw _Invalid(FixtureProblem.timesNotIncreasing, '$where.end_ms');
  }
  final text = _string(json, 'text', allowEmpty: true, where: where);
  final rawWords = _field(json, 'words', where: where);
  if (rawWords is! List<Object?> || rawWords.isEmpty) {
    throw _Invalid(FixtureProblem.wrongType, '$where.words');
  }
  final words = <Word>[];
  var last = previousWordTime;
  for (var i = 0; i < rawWords.length; i++) {
    final raw = rawWords[i];
    final at = '$where.words[$i]';
    if (raw is! Map<String, Object?>) {
      throw _Invalid(FixtureProblem.wrongType, at);
    }
    final word = _word(raw, at, durationMs);
    final time = word.expectedMs;
    if (time != null) {
      if (time < last) {
        throw _Invalid(FixtureProblem.timesNotIncreasing, '$at.expected_ms');
      }
      last = time;
    }
    words.add(word);
  }
  return Line(start, end, text, words);
}

Word _word(Map<String, Object?> json, String where, int durationMs) {
  final text = _string(json, 'text', where: where);
  final raw = _field(json, 'expected_ms', where: where);
  final scorable = isScorable(text);
  if (raw == null) {
    if (scorable) throw _Invalid(FixtureProblem.wordWithoutTime, where);
    return Word(text, null);
  }
  if (!scorable) throw _Invalid(FixtureProblem.timeOnUnscorableWord, where);
  return Word(text, _time(json, 'expected_ms', where, durationMs));
}

Object? _field(Map<String, Object?> json, String key, {String where = ''}) {
  if (!json.containsKey(key)) {
    throw _Invalid(
      FixtureProblem.missingField,
      where.isEmpty ? key : '$where.$key',
    );
  }
  return json[key];
}

String _string(
  Map<String, Object?> json,
  String key, {
  bool allowEmpty = false,
  String where = '',
}) {
  final value = _field(json, key, where: where);
  if (value is! String || (!allowEmpty && value.isEmpty)) {
    throw _Invalid(
      FixtureProblem.wrongType,
      where.isEmpty ? key : '$where.$key',
    );
  }
  return value;
}

int _int(Map<String, Object?> json, String key, {String where = ''}) {
  final value = _field(json, key, where: where);
  if (value is! int) {
    throw _Invalid(
      FixtureProblem.wrongType,
      where.isEmpty ? key : '$where.$key',
    );
  }
  return value;
}

int _time(Map<String, Object?> json, String key, String where, int durationMs) {
  final value = _int(json, key, where: where);
  if (value < 0) throw _Invalid(FixtureProblem.timeOutOfRange, '$where.$key');
  if (value > durationMs) {
    throw _Invalid(FixtureProblem.timeBeyondDuration, '$where.$key');
  }
  return value;
}
