/// Build-time flags.
///
/// The development flag is a compile-time constant from a `--dart-define`
/// value, so a release build made without it drops every branch guarded by
/// `if (developmentBuild)` (requirement 15.6, assumption A24). Code that must
/// run both ways in tests takes the flag, or a value derived from it, as a
/// constructor parameter that defaults to this constant.
library;

/// True in a development build (`--dart-define=TYPEOKE_DEV=true`); false when
/// the define is absent. Development builds offer the recording export, the
/// practice songs and the simulated server.
const bool developmentBuild = bool.fromEnvironment('TYPEOKE_DEV');

/// Guards the texts that only development features show. False only in a release
/// build without the define, so dart2js drops those texts from it. True in debug
/// builds, where tests reach the features through their constructor parameters.
const bool developmentTexts =
    developmentBuild || !bool.fromEnvironment('dart.vm.product');
