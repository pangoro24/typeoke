@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/ui/app.dart';

import '../support/golden.dart';
import '../support/song_fixtures.dart';
import '../support/fake_visibility.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final brightness in Brightness.values) {
    testWidgets('song list with an unavailable song, ${brightness.name}', (
      tester,
    ) async {
      await expectScreenGolden(
        tester,
        name: 'song_list_unavailable',
        size: const Size(1280, 800),
        brightness: brightness,
        app: TypeokeApp(
          settings: AppSettings(),
          fixtures: Future.value(mixedFixtures),
          createPlayer: simulatedPlayers(),
          visibility: FakeVisibility(),
        ),
      );
    });

    testWidgets('song list with the device notice, ${brightness.name}', (
      tester,
    ) async {
      await expectScreenGolden(
        tester,
        name: 'song_list_device_notice',
        size: const Size(1024, 768),
        brightness: brightness,
        app: TypeokeApp(
          settings: AppSettings(),
          fixtures: Future.value(mixedFixtures),
          createPlayer: simulatedPlayers(),
          visibility: FakeVisibility(),
        ),
      );
    });
  }
}
