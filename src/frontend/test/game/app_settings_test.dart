import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/scoring/config.dart';
import 'package:typeoke_frontend/scoring/models.dart';

void main() {
  test(
    'starts in English, with motion normal and the configuration defaults',
    () {
      final settings = AppSettings();
      expect(settings.language, AppLanguage.en);
      expect(settings.reduceMotion, isFalse);
      expect(settings.playerOptions.accentInsensitive, isTrue);
      expect(settings.playerOptions.caseInsensitive, isTrue);
      expect(settings.playerOptions.speedPct, 100);
    },
  );

  test('starts from the defaults of a different configuration', () {
    final settings = AppSettings(
      config: const ScoringConfig(
        defaultAccentInsensitive: false,
        defaultCaseInsensitive: true,
      ),
    );
    expect(settings.playerOptions.accentInsensitive, isFalse);
    expect(settings.playerOptions.caseInsensitive, isTrue);
  });

  test('remembered options are the start of the next play, even after a '
      'change of song, and a new page starts from the defaults again', () {
    final settings = AppSettings();
    settings.rememberPlayerOptions(
      const PlaySettings(
        accentInsensitive: false,
        caseInsensitive: true,
        speedPct: 75,
      ),
    );
    expect(settings.playerOptions.speedPct, 75);
    expect(settings.playerOptions.accentInsensitive, isFalse);
    expect(AppSettings().playerOptions.accentInsensitive, isTrue);
  });

  test('listeners hear a change only when the value changes', () {
    final settings = AppSettings();
    var calls = 0;
    settings.addListener(() => calls++);
    settings.language = AppLanguage.en;
    settings.reduceMotion = false;
    settings.rememberPlayerOptions(settings.playerOptions);
    expect(calls, 0);
    settings.language = AppLanguage.es;
    settings.reduceMotion = true;
    settings.rememberPlayerOptions(
      const PlaySettings(accentInsensitive: false, caseInsensitive: false),
    );
    expect(calls, 3);
  });
}
