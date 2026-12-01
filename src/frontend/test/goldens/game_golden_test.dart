@Tags(['golden'])
library;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/game/recording_export.dart';
import 'package:typeoke_frontend/ui/typing_area.dart';

import '../support/game_rig.dart';
import '../support/golden.dart';
import '../ui/results_view_test.dart' show finishPlay;

class _NoSaver implements RecordingSaver {
  @override
  void save({required String fileName, required String json}) {}
}

/// Plays the first line well, so the screen shows a PERFECT popup, a locked
/// current word with two typed letters and two "Not yet" lines.
Future<void> playWithPopup(WidgetTester tester, GameRig rig) async {
  await rig.start(tester);
  for (final (at, word) in [
    (11000, 'Hello'),
    (12000, 'bright'),
    (13000, 'moon'),
  ]) {
    await rig.run(tester, at);
    for (var n = 1; n <= word.length; n++) {
      await tester.enterText(find.byKey(typingFieldKey), word.substring(0, n));
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
  }
  await tester.enterText(find.byKey(typingFieldKey), 's');
  await tester.enterText(find.byKey(typingFieldKey), 'sk');
  await tester.pump();
}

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
      'game playing with a PERFECT popup, a locked word and a not-yet line, '
      '${brightness.name}',
      (tester) async {
        final rig = GameRig();
        await expectScreenGolden(
          tester,
          name: 'game_playing',
          size: const Size(1280, 800),
          brightness: brightness,
          app: rig.app(),
          prepare: (_) => playWithPopup(tester, rig),
        );
      },
    );

    testWidgets('game keyboard lost notice, ${brightness.name}', (
      tester,
    ) async {
      final rig = GameRig();
      await expectScreenGolden(
        tester,
        name: 'game_keyboard_lost',
        size: const Size(1280, 800),
        brightness: brightness,
        app: rig.app(),
        prepare: (_) async {
          await rig.start(tester);
          await rig.run(tester, 9000);
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          await tester.pump();
        },
      );
    });

    testWidgets('game paused with the jumped-in-the-video notice, '
        '${brightness.name}', (tester) async {
      final rig = GameRig();
      await expectScreenGolden(
        tester,
        name: 'game_paused_seek',
        size: const Size(1280, 800),
        brightness: brightness,
        app: rig.app(),
        prepare: (_) async {
          await rig.start(tester);
          await rig.run(tester, 11000);
          rig.player.seek(17000);
          await rig.run(tester, 11200);
          rig.player.pause();
          await rig.run(tester, 0);
          await tester.pump();
          await tester.pump();
          final hint = find.text(
            'Type the highlighted word, then press Space or Enter.',
          );
          expect(
            tester.getRect(hint).bottom,
            lessThanOrEqualTo(800),
            reason: 'the typing hint fits the window with both notices',
          );
        },
      );
    });

    testWidgets('results of a play that jumped, options mixed, '
        '${brightness.name}', (tester) async {
      final rig = GameRig(recordingSaver: _NoSaver());
      await expectScreenGolden(
        tester,
        name: 'results_seeked_mixed',
        size: const Size(1280, 800),
        brightness: brightness,
        app: rig.app(),
        prepare: (_) async {
          await tester.tap(find.byType(Switch).first);
          await tester.pump();
          await finishPlay(tester, rig, jump: true);
        },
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

  testWidgets('game playing at text scale 2.0, light', (tester) async {
    final rig = GameRig();
    await expectScreenGolden(
      tester,
      name: 'game_playing_text_scale',
      size: const Size(1280, 800),
      brightness: Brightness.light,
      textScale: 2,
      app: rig.app(),
      prepare: (_) => playWithPopup(tester, rig),
    );
  });
}
