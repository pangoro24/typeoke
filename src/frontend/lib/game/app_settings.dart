/// Settings that live only for the life of the page (A23, A33, 18.6).
///
/// Nothing here is written to storage: a reload returns to English, the system
/// motion preference and the player options of the scoring configuration.
library;

import 'package:flutter/foundation.dart';

import '../scoring/config.dart';
import '../scoring/models.dart';

/// Languages the interface is written in.
enum AppLanguage { en, es }

/// Language, reduced-motion switch, the device notice and the last chosen
/// player options.
class AppSettings extends ChangeNotifier {
  AppSettings({this.config = defaultConfig})
    : _playerOptions = PlaySettings(
        accentInsensitive: config.defaultAccentInsensitive,
        caseInsensitive: config.defaultCaseInsensitive,
      );

  /// The scoring configuration whose defaults start the player options.
  final ScoringConfig config;

  AppLanguage _language = AppLanguage.en;
  bool _reduceMotion = false;
  bool _deviceNoticeDismissed = false;
  PlaySettings _playerOptions;

  /// The language of the interface; English at start (12.1).
  AppLanguage get language => _language;

  /// The in-app reduced-motion switch (the system preference is read apart).
  bool get reduceMotion => _reduceMotion;

  /// True after "Continue anyway" hid the device notice; a reload shows it
  /// again (A28).
  bool get deviceNoticeDismissed => _deviceNoticeDismissed;

  /// The options the next play starts from: the last ones chosen, or the
  /// configuration defaults when none was chosen yet (A33).
  PlaySettings get playerOptions => _playerOptions;

  set language(AppLanguage value) {
    if (value == _language) return;
    _language = value;
    notifyListeners();
  }

  set reduceMotion(bool value) {
    if (value == _reduceMotion) return;
    _reduceMotion = value;
    notifyListeners();
  }

  /// Hides the device notice until the page is reloaded.
  void dismissDeviceNotice() {
    if (_deviceNoticeDismissed) return;
    _deviceNoticeDismissed = true;
    notifyListeners();
  }

  /// Remembers the options of the play that is starting or just changed.
  void rememberPlayerOptions(PlaySettings value) {
    if (value == _playerOptions) return;
    _playerOptions = value;
    notifyListeners();
  }
}
