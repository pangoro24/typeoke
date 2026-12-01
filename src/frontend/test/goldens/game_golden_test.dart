@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/player_clock.dart';

import '../support/game_rig.dart';
import '../support/golden.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final brightness in Brightness.values) {
    testWidgets('game ready with editable options, ${brightness.name}', (
      tester,
    ) async {
      final rig = GameRig();
      await expectScreenGolden(
        tester,
        name: 'game_ready',
        size: const Size(1280, 800),
        brightness: brightness,
        app: rig.app(),
      );
    });

    testWidgets(
      'game error, the player could not be loaded, ${brightness.name}',
      (tester) async {
        final rig = GameRig();
        await expectScreenGolden(
          tester,
          name: 'game_error',
          size: const Size(1280, 800),
          brightness: brightness,
          app: rig.app(),
          prepare: (_) async =>
              rig.player.raiseError(PlayerErrorReason.playerNotLoaded),
        );
      },
    );
  }
}
