@TestOn('vm')
library;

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
}
