/// Temporary measurement build of task 5.12 (never committed): what the
/// overlay needs from the browser.
library;

/// Browser services of the measurement overlay.
abstract interface class MeasureHost {
  /// High resolution time in milliseconds (the time base of key events).
  double nowMs();

  /// The user agent string.
  String userAgent();

  /// Browser family (`Chrome`, `Firefox`, `Edge` or `Other`).
  String browser();
}

/// Set by `main.dart` when the build is a measurement build.
MeasureHost? activeMeasureHost;

/// Compile-time flag of the measurement build: `--dart-define=MEASURE=true`.
const bool kMeasure = bool.fromEnvironment('MEASURE');
