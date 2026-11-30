import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/config.dart';

/// `flutter test` runs from `src/frontend`; the canonical file is in the repository.
final File _configFile = File('../../testdata/scoring/config.json');

Map<String, Object?> _canonical() =>
    jsonDecode(_configFile.readAsStringSync()) as Map<String, Object?>;

void main() {
  test('default config equals config.json field by field, in order', () {
    final canonical = _canonical();
    final mine = defaultConfig.toMap();
    expect(mine.keys.toList(), canonical.keys.toList());
    for (final key in canonical.keys) {
      expect(mine[key], canonical[key], reason: key);
      expect(mine[key].runtimeType, canonical[key].runtimeType, reason: key);
    }
  });

  test('config.json has the documented default flags', () {
    final canonical = _canonical();
    expect(canonical['default_accent_insensitive'], isTrue);
    expect(canonical['default_case_insensitive'], isTrue);
    expect(defaultConfig.defaultAccentInsensitive, isTrue);
    expect(defaultConfig.defaultCaseInsensitive, isTrue);
  });

  test('config.json is LF without BOM', () {
    final raw = _configFile.readAsBytesSync();
    expect(raw.contains(13), isFalse);
    expect(raw.take(3).toList(), isNot([0xEF, 0xBB, 0xBF]));
    expect(raw.last, 10);
    expect(raw[raw.length - 2], 125);
  });

  test('map round trip keeps equality and hash', () {
    final again = ScoringConfig.fromMap(
      jsonDecode(jsonEncode(defaultConfig.toMap())) as Map<String, Object?>,
    );
    expect(again, defaultConfig);
    expect(again.hashCode, defaultConfig.hashCode);
    expect(defaultConfig == const ScoringConfig(leadInMs: 1), isFalse);
    expect(defaultConfig == Object(), isFalse);
  });

  test('fromMap rejects missing and extra keys', () {
    final canonical = _canonical();
    final missing = Map<String, Object?>.of(canonical)..remove('line_bonus');
    expect(
      () => ScoringConfig.fromMap(missing),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          contains('line_bonus'),
        ),
      ),
    );
    expect(
      () => ScoringConfig.fromMap({...canonical, 'surprise': 1}),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          contains('surprise'),
        ),
      ),
    );
  });

  test('fromMap rejects values of the wrong type', () {
    final canonical = _canonical();
    for (final change in <Map<String, Object?>>[
      {'lead_in_ms': 1.5},
      {'lead_in_ms': true},
      {'lead_in_ms': '1'},
      {'lead_in_ms': null},
      {'default_case_insensitive': 1},
    ]) {
      expect(
        () => ScoringConfig.fromMap({...canonical, ...change}),
        throwsArgumentError,
        reason: '$change',
      );
    }
  });

  group('invalid configuration throws', () {
    final invalid = <String, ScoringConfig>{
      'great limit not above perfect': const ScoringConfig(
        tierGreatLimitMs: 600,
      ),
      'ok limit not above good': const ScoringConfig(tierOkLimitMs: 2200),
      'perfect pct 101': const ScoringConfig(tierPerfectPct: 101),
      'early pct -1': const ScoringConfig(tierEarlyPct: -1),
      'min accuracy 1001': const ScoringConfig(minAccuracyPct: 1001),
      'base points 0': const ScoringConfig(basePointsPerChar: 0),
      'base points 101': const ScoringConfig(basePointsPerChar: 101),
      'combo step words 0': const ScoringConfig(comboStepWords: 0),
      'combo step words 1000001': const ScoringConfig(comboStepWords: 1000001),
      'combo cap 1001': const ScoringConfig(comboCapPct: 1001),
      'rank a not below s': const ScoringConfig(rankAPct: 90),
      'rank c not below b': const ScoringConfig(rankCPct: 55),
      'lead in 3600001': const ScoringConfig(leadInMs: 3600001),
      'max line window -1': const ScoringConfig(maxLineWindowMs: -1),
      'max typed chars 0': const ScoringConfig(maxTypedChars: 0),
      'max typed chars 65': const ScoringConfig(maxTypedChars: 65),
      'line bonus -1': const ScoringConfig(lineBonus: -1),
      'line bonus above 2^53 - 1': const ScoringConfig(
        lineBonus: maxJsonInt + 1,
      ),
    };
    invalid.forEach((name, config) {
      test(name, () => expect(config.validate, throwsArgumentError));
    });
  });

  group('boundary values are valid', () {
    final valid = <String, ScoringConfig>{
      'base points 1': const ScoringConfig(basePointsPerChar: 1),
      'base points 100': const ScoringConfig(basePointsPerChar: 100),
      'combo step words 1000000': const ScoringConfig(comboStepWords: 1000000),
      'max typed chars 1': const ScoringConfig(maxTypedChars: 1),
      'lead in 3600000': const ScoringConfig(leadInMs: 3600000),
      'early pct 0': const ScoringConfig(tierEarlyPct: 0),
      'flag off': const ScoringConfig(defaultAccentInsensitive: false),
      'line bonus 2^53 - 1': const ScoringConfig(lineBonus: maxJsonInt),
    };
    valid.forEach((name, config) {
      test(name, () => expect(config.validate, returnsNormally));
    });
  });

  test('fromMap validates ranges', () {
    expect(
      () => ScoringConfig.fromMap({..._canonical(), 'max_typed_chars': 65}),
      throwsArgumentError,
    );
  });
}
