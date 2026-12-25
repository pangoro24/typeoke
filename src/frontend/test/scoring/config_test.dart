import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/config.dart';

/// The canonical values; the file `config.json` is compared in `config_file_test.dart`
/// (VM only, so that this file also runs in the browser).
Map<String, Object?> _canonical() => defaultConfig.toMap();

void main() {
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
      'late pct 101': const ScoringConfig(timingLatePct: 101),
      'on time pct -1': const ScoringConfig(timingOnTimePct: -1),
      'late margin -1': const ScoringConfig(lateMarginMs: -1),
      'min accuracy 1001': const ScoringConfig(minAccuracyPct: 1001),
      'base points 0': const ScoringConfig(basePointsPerChar: 0),
      'base points 101': const ScoringConfig(basePointsPerChar: 101),
      'combo step lines 0': const ScoringConfig(comboStepLines: 0),
      'combo step lines 1000001': const ScoringConfig(comboStepLines: 1000001),
      'combo cap 1001': const ScoringConfig(comboCapPct: 1001),
      'rank a not below s': const ScoringConfig(rankAPct: 90),
      'rank c not below b': const ScoringConfig(rankCPct: 55),
      'lead in 3600001': const ScoringConfig(leadInMs: 3600001),
      'max line window -1': const ScoringConfig(maxLineWindowMs: -1),
      'max typed chars 0': const ScoringConfig(maxTypedChars: 0),
      'max typed chars 1001': const ScoringConfig(maxTypedChars: 1001),
      'line bonus -1': const ScoringConfig(lineBonus: -1),
      'line bonus above the maximum': const ScoringConfig(
        lineBonus: maxLineBonus + 1,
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
      'combo step lines 1000000': const ScoringConfig(comboStepLines: 1000000),
      'max typed chars 1': const ScoringConfig(maxTypedChars: 1),
      'lead in 3600000': const ScoringConfig(leadInMs: 3600000),
      'late pct 0': const ScoringConfig(timingLatePct: 0),
      'flag off': const ScoringConfig(defaultAccentInsensitive: false),
      'line bonus maximum': const ScoringConfig(lineBonus: maxLineBonus),
    };
    valid.forEach((name, config) {
      test(name, () => expect(config.validate, returnsNormally));
    });
  });

  test('fromMap validates ranges', () {
    expect(
      () => ScoringConfig.fromMap({..._canonical(), 'max_typed_chars': 1001}),
      throwsArgumentError,
    );
  });
}
