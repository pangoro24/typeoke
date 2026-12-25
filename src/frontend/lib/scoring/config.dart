/// Scoring configuration: the constants of section 2 of `docs/scoring.md`.
///
/// Mirror of `typeoke_core/config.py`. An invalid configuration is a programming
/// error and throws [ArgumentError] (the counterpart of Python's `ValueError`); it
/// is never a rejection of a play.
///
/// Integer bound: every scoring value is a Dart `int` kept below 2^53 (see
/// [maxJsonInt]), so the arithmetic is exact on the VM (64-bit) and in the browser,
/// where `int` is backed by a JavaScript number. No `double` is used in scoring.
library;

/// Largest integer that is exact in a JavaScript number: 2^53 - 1.
const int maxJsonInt = 9007199254740991;

/// Largest valid `line_bonus`.
///
/// Magnitude bound (section 1.6): a line is worth at most
/// `100 * 10000 * 100 * 1000 / 10^4 = 10^7` points, so with at most 10^6 playable
/// lines the score stays below `10^6 * (10^7 + 10^6) = 1.1 * 10^13`, and
/// `score * 100` of the rank below `1.1 * 10^15`, under 2^53 (about 9 * 10^15),
/// also in the browser.
const int maxLineBonus = 1000000;

const int _maxMs = 3600000;
const int _maxPct = 1000;
const int _maxBasePointsPerChar = 100;
const int _maxComboStepLines = 1000000;
const int _maxTypedCharsLimit = 1000;

const List<String> _msKeys = [
  'lead_in_ms',
  'late_margin_ms',
  'max_line_window_ms',
  'last_line_window_ms',
];
const List<String> _timingPctKeys = ['timing_on_time_pct', 'timing_late_pct'];
const List<String> _otherPctKeys = [
  'min_accuracy_pct',
  'base_points_per_char',
  'combo_base_pct',
  'combo_step_pct',
  'combo_cap_pct',
  'combo_accuracy_pct',
  'rank_s_pct',
  'rank_a_pct',
  'rank_b_pct',
  'rank_c_pct',
  'expected_time_pct',
];
const List<String> _boolKeys = [
  'default_accent_insensitive',
  'default_case_insensitive',
];

/// Every constant of the scoring rules, in the order of the table of section 2.
///
/// The constructor is `const` and does not validate; [fromMap] and [validate] do.
class ScoringConfig {
  const ScoringConfig({
    this.leadInMs = 1500,
    this.lateMarginMs = 3000,
    this.minAccuracyPct = 60,
    this.timingOnTimePct = 100,
    this.timingLatePct = 80,
    this.basePointsPerChar = 10,
    this.comboBasePct = 100,
    this.comboStepLines = 4,
    this.comboStepPct = 25,
    this.comboCapPct = 200,
    this.comboAccuracyPct = 80,
    this.lineBonus = 50,
    this.defaultAccentInsensitive = true,
    this.defaultCaseInsensitive = true,
    this.rankSPct = 90,
    this.rankAPct = 75,
    this.rankBPct = 55,
    this.rankCPct = 35,
    this.expectedTimePct = 90,
    this.maxLineWindowMs = 6000,
    this.lastLineWindowMs = 5000,
    this.maxTypedChars = 300,
  });

  /// Builds a configuration from a flat object with exactly the keys of section 2.
  ///
  /// Throws [ArgumentError] on missing or unexpected keys, a value of the wrong
  /// type (`bool` or `double` where an integer is required) or a value out of range.
  factory ScoringConfig.fromMap(Map<String, Object?> data) {
    final expected = _keys.toSet();
    final missing = expected.difference(data.keys.toSet()).toList()..sort();
    final extra = data.keys.toSet().difference(expected).toList()..sort();
    if (missing.isNotEmpty || extra.isNotEmpty) {
      throw ArgumentError(
        'configuration keys differ: missing $missing, unexpected $extra',
      );
    }
    for (final key in _keys) {
      final value = data[key];
      if (_boolKeys.contains(key)) {
        if (value is! bool) {
          throw ArgumentError('$key must be a boolean');
        }
      } else if (value is! int) {
        // On the VM `1.0 is int` is false; in a browser `1.0 is int` is true,
        // but this parser only runs where the vectors run (the VM).
        throw ArgumentError('$key must be an integer');
      }
    }
    int number(String key) => data[key]! as int;
    bool flag(String key) => data[key]! as bool;
    final config = ScoringConfig(
      leadInMs: number('lead_in_ms'),
      lateMarginMs: number('late_margin_ms'),
      minAccuracyPct: number('min_accuracy_pct'),
      timingOnTimePct: number('timing_on_time_pct'),
      timingLatePct: number('timing_late_pct'),
      basePointsPerChar: number('base_points_per_char'),
      comboBasePct: number('combo_base_pct'),
      comboStepLines: number('combo_step_lines'),
      comboStepPct: number('combo_step_pct'),
      comboCapPct: number('combo_cap_pct'),
      comboAccuracyPct: number('combo_accuracy_pct'),
      lineBonus: number('line_bonus'),
      defaultAccentInsensitive: flag('default_accent_insensitive'),
      defaultCaseInsensitive: flag('default_case_insensitive'),
      rankSPct: number('rank_s_pct'),
      rankAPct: number('rank_a_pct'),
      rankBPct: number('rank_b_pct'),
      rankCPct: number('rank_c_pct'),
      expectedTimePct: number('expected_time_pct'),
      maxLineWindowMs: number('max_line_window_ms'),
      lastLineWindowMs: number('last_line_window_ms'),
      maxTypedChars: number('max_typed_chars'),
    );
    config.validate();
    return config;
  }

  static const List<String> _keys = [
    'lead_in_ms',
    'late_margin_ms',
    'min_accuracy_pct',
    'timing_on_time_pct',
    'timing_late_pct',
    'base_points_per_char',
    'combo_base_pct',
    'combo_step_lines',
    'combo_step_pct',
    'combo_cap_pct',
    'combo_accuracy_pct',
    'line_bonus',
    'default_accent_insensitive',
    'default_case_insensitive',
    'rank_s_pct',
    'rank_a_pct',
    'rank_b_pct',
    'rank_c_pct',
    'expected_time_pct',
    'max_line_window_ms',
    'last_line_window_ms',
    'max_typed_chars',
  ];

  final int leadInMs;
  final int lateMarginMs;
  final int minAccuracyPct;
  final int timingOnTimePct;
  final int timingLatePct;
  final int basePointsPerChar;
  final int comboBasePct;
  final int comboStepLines;
  final int comboStepPct;
  final int comboCapPct;
  final int comboAccuracyPct;
  final int lineBonus;
  final bool defaultAccentInsensitive;
  final bool defaultCaseInsensitive;
  final int rankSPct;
  final int rankAPct;
  final int rankBPct;
  final int rankCPct;
  final int expectedTimePct;
  final int maxLineWindowMs;
  final int lastLineWindowMs;
  final int maxTypedChars;

  List<Object> get _values => [
    leadInMs,
    lateMarginMs,
    minAccuracyPct,
    timingOnTimePct,
    timingLatePct,
    basePointsPerChar,
    comboBasePct,
    comboStepLines,
    comboStepPct,
    comboCapPct,
    comboAccuracyPct,
    lineBonus,
    defaultAccentInsensitive,
    defaultCaseInsensitive,
    rankSPct,
    rankAPct,
    rankBPct,
    rankCPct,
    expectedTimePct,
    maxLineWindowMs,
    lastLineWindowMs,
    maxTypedChars,
  ];

  /// Flat JSON object of the configuration, keys in the order of section 2.
  Map<String, Object> toMap() {
    final values = _values;
    return {for (var i = 0; i < _keys.length; i++) _keys[i]: values[i]};
  }

  /// Checks every range and ordering rule; throws [ArgumentError] on the first break.
  void validate() {
    final values = toMap();
    for (final key in _msKeys) {
      _require(
        _within(values[key]! as int, 0, _maxMs),
        '$key must be between 0 and $_maxMs',
      );
    }
    for (final key in _timingPctKeys) {
      _require(
        _within(values[key]! as int, 0, 100),
        '$key must be between 0 and 100',
      );
    }
    for (final key in _otherPctKeys) {
      _require(
        _within(values[key]! as int, 0, _maxPct),
        '$key must be between 0 and $_maxPct',
      );
    }
    _require(
      rankSPct > rankAPct && rankAPct > rankBPct && rankBPct > rankCPct,
      'the rank percentages must strictly decrease from S to C',
    );
    _require(
      _within(basePointsPerChar, 1, _maxBasePointsPerChar),
      'base_points_per_char must be between 1 and $_maxBasePointsPerChar',
    );
    _require(
      _within(comboStepLines, 1, _maxComboStepLines),
      'combo_step_lines must be between 1 and $_maxComboStepLines',
    );
    _require(
      _within(maxTypedChars, 1, _maxTypedCharsLimit),
      'max_typed_chars must be between 1 and $_maxTypedCharsLimit',
    );
    _require(
      _within(lineBonus, 0, maxLineBonus),
      'line_bonus must be between 0 and $maxLineBonus',
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! ScoringConfig) {
      return false;
    }
    final mine = _values;
    final theirs = other._values;
    for (var i = 0; i < mine.length; i++) {
      if (mine[i] != theirs[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_values);
}

bool _within(int value, int low, int high) => value >= low && value <= high;

void _require(bool condition, String message) {
  if (!condition) {
    throw ArgumentError(message);
  }
}

/// The configuration of `testdata/scoring/config.json`.
const ScoringConfig defaultConfig = ScoringConfig();
