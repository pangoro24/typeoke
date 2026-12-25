@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/game/recording_export.dart';

import '../support/game_rig.dart';
import '../support/golden.dart';
import '../ui/results_view_test.dart' show finishPlay;
import '../ui/typing_area_test.dart' show typeText;

class _NoSaver implements RecordingSaver {
  @override
  void save({required String fileName, required String json}) {}
}

/// Plays the video to [toMs] and types [text] into the current line.
Future<void> typeAt(
  WidgetTester tester,
  GameRig rig,
  int toMs,
  String text,
) async {
  await rig.run(tester, toMs);
  await typeText(tester, text);
}

/// Sends the first line, then types the second with a wrong letter, so the
/// screen shows right and wrong letters and the result of the previous line.
Future<void> playWithMarks(WidgetTester tester, GameRig rig) async {
  await rig.start(tester);
  await typeAt(tester, rig, 11000, 'Hello bright moon');
  await typeAt(tester, rig, 20500, 'sx u');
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

    final states = <String, Future<void> Function(WidgetTester, GameRig)>{
      'game_playing': playWithMarks,
      'game_waiting_line': (tester, rig) async {
        await rig.start(tester);
        await typeAt(tester, rig, 2000, 'Hel');
      },
      'game_extra_time': (tester, rig) async {
        await rig.start(tester);
        await typeAt(tester, rig, 21000, 'Hello brigt');
      },
      'game_popup_on_time': (tester, rig) async {
        await rig.start(tester);
        await typeAt(tester, rig, 11000, 'Hello bright moon');
      },
      'game_popup_late': (tester, rig) async {
        await rig.start(tester);
        await typeAt(tester, rig, 21000, 'Hello bright moon');
      },
      'game_popup_miss': (tester, rig) async {
        await rig.start(tester);
        await rig.run(tester, 23100);
      },
      'game_speed_refused': (tester, rig) async {
        rig.player.refusesRate = true;
        await tester.tap(find.text('0.80x'));
        await tester.pump();
        await rig.start(tester);
        await rig.run(tester, 3000);
      },
    };
    for (final MapEntry(key: name, value: prepare) in states.entries) {
      testWidgets('$name, ${brightness.name}', (tester) async {
        final rig = GameRig();
        await expectScreenGolden(
          tester,
          name: name,
          size: const Size(1280, 800),
          brightness: brightness,
          app: rig.app(),
          prepare: (_) => prepare(tester, rig),
        );
      });
    }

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
            'The line is sent when it is right. Press Enter to send it '
            'with mistakes.',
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
          await tester.tap(find.text('0.90x'));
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
      prepare: (_) => playWithMarks(tester, rig),
    );
  });
}
