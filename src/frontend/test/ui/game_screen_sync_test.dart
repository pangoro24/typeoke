import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/ui/app.dart';
import 'package:typeoke_frontend/ui/lyrics_view.dart';
import 'package:typeoke_frontend/ui/typing_area.dart';

import '../support/game_rig.dart';
import 'typing_area_test.dart' show inPopup, inWord, loseFocus, press, typeText;

const String pausedNotice =
    'Paused. Press Resume or play the video to continue.';
const String hiddenNotice =
    'Paused because you left the tab. Press Resume to continue.';
const String bufferingNotice = 'Loading the video… The game waits.';
const String seekNotice =
    'You jumped in the video, so this play will not be eligible for '
    'leaderboards.';

/// Starts the play and runs the video to [toMs].
Future<GameRig> playing(
  WidgetTester tester,
  int toMs, {
  GameRig? rig,
  Size size = const Size(1280, 800),
}) async {
  final game = rig ?? GameRig();
  await game.pump(tester, size: size);
  await game.start(tester);
  await game.run(tester, toMs);
  return game;
}

Finder resumeButton() => find.widgetWithText(FilledButton, 'Resume');

/// A player that ignores a pause, like one that is throttled in a hidden tab.
class _DeafPlayer extends RigPlayer {
  @override
  void pause() {}

  void pauseForReal() => super.pause();
}

/// A player that counts how often the game reads its clock.
class _CountingPlayer extends RigPlayer {
  int reads = 0;

  @override
  int get currentTimeMs {
    reads++;
    return super.currentTimeMs;
  }
}

void main() {
  group('pause and buffering', () {
    testWidgets('a paused video shows the notice and a Resume button that has '
        'the focus', (tester) async {
      final rig = await playing(tester, 11000);
      expect(find.text(pausedNotice), findsNothing);
      expect(resumeButton(), findsNothing);

      rig.player.pause();
      await rig.run(tester, 0);
      await tester.pump();
      expect(find.text(pausedNotice), findsOneWidget);
      expect(resumeButton(), findsOneWidget);
      expect(find.textContaining('lost the keyboard'), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'resume',
        reason: 'the focus is on Resume while paused',
      );
    });

    testWidgets('a buffering video shows its own notice and no Resume button', (
      tester,
    ) async {
      final rig = await playing(tester, 11000);
      rig.player.startBuffering();
      await rig.run(tester, 0);
      expect(find.text(bufferingNotice), findsOneWidget);
      expect(find.text(pausedNotice), findsNothing);
      expect(resumeButton(), findsNothing);

      rig.player.finishBuffering();
      await rig.run(tester, 0);
      expect(find.text(bufferingNotice), findsNothing);
    });

    testWidgets('the Resume button resumes the video and the keyboard goes '
        'back to the typing area', (tester) async {
      final rig = await playing(tester, 11000);
      rig.player.pause();
      await rig.run(tester, 0);
      await tester.tap(resumeButton());
      await rig.run(tester, 0);
      await tester.pump();
      expect(rig.player.state, PlayerState.playing);
      expect(find.text(pausedNotice), findsNothing);
      expect(resumeButton(), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'typing');
      expect(find.textContaining('lost the keyboard'), findsNothing);
    });

    testWidgets('Resume is reached and pressed with the keyboard', (
      tester,
    ) async {
      final rig = await playing(tester, 11000);
      rig.player.pause();
      await rig.run(tester, 0);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await rig.run(tester, 0);
      expect(rig.player.state, PlayerState.playing);
    });

    testWidgets("the player's own control resumes too", (tester) async {
      final rig = await playing(tester, 11000);
      rig.player.pause();
      await rig.run(tester, 0);
      rig.player.play();
      await rig.run(tester, 0);
      await tester.pump();
      expect(find.text(pausedNotice), findsNothing);
      expect(resumeButton(), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'typing');
    });

    testWidgets('while paused nothing is committed and no word expires', (
      tester,
    ) async {
      final rig = await playing(tester, 11000);
      await typeText(tester, 'Hello');
      rig.player.pause();
      await rig.run(tester, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await rig.run(tester, 0);
      expect(find.text('0 x1'), findsOneWidget);
      expect(inWord(0, find.byType(Text)), findsNWidgets(2));
      expect(inPopup('PERFECT'), findsNothing);
    });

    testWidgets('the paused notice is in Spanish too', (tester) async {
      final rig = GameRig();
      await rig.pump(tester, locale: const Locale('es'));
      await rig.start(tester);
      rig.player.pause();
      await rig.run(tester, 0);
      expect(
        find.text('En pausa. Pulsa Reanudar o reproduce el video para seguir.'),
        findsOneWidget,
      );
      expect(find.text('Reanudar'), findsOneWidget);
    });
  });

  group('hidden tab', () {
    testWidgets('a hidden tab pauses the player and the game and stays '
        'paused when the tab is visible again', (tester) async {
      final rig = await playing(tester, 11000);
      rig.visibility.setHidden(true);
      await rig.run(tester, 0);
      expect(rig.player.state, PlayerState.paused);
      expect(find.text(hiddenNotice), findsOneWidget);
      expect(find.text(pausedNotice), findsNothing);

      rig.visibility.setHidden(false);
      await rig.run(tester, 0);
      await tester.pump();
      expect(rig.player.state, PlayerState.paused);
      expect(find.text(hiddenNotice), findsOneWidget);

      await tester.tap(resumeButton());
      await rig.run(tester, 0);
      expect(rig.player.state, PlayerState.playing);
      expect(find.text(hiddenNotice), findsNothing);
    });

    testWidgets('after resuming, a later pause shows the plain notice', (
      tester,
    ) async {
      final rig = await playing(tester, 11000);
      rig.visibility.setHidden(true);
      rig.visibility.setHidden(false);
      rig.player.play();
      await rig.run(tester, 0);
      rig.player.pause();
      await rig.run(tester, 0);
      expect(find.text(pausedNotice), findsOneWidget);
    });

    testWidgets('the game tick stops while the tab is hidden and runs again '
        'when it is visible', (tester) async {
      final player = _CountingPlayer();
      final rig = GameRig(player: player);
      await playing(tester, 11000, rig: rig);
      final running = player.reads;
      await rig.run(tester, 11500);
      expect(player.reads, greaterThan(running), reason: 'the tick runs');

      rig.visibility.setHidden(true);
      await rig.run(tester, 0);
      final hiddenAt = player.reads;
      for (var i = 0; i < 10; i++) {
        rig.wall += 500;
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(player.reads, hiddenAt);

      rig.visibility.setHidden(false);
      rig.player.play();
      for (var i = 0; i < 4; i++) {
        rig.wall += 100;
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(player.reads, greaterThan(hiddenAt), reason: 'the tick is back');
    });

    testWidgets('the tick does not run while paused with nothing to hide, '
        'and runs again on resume', (tester) async {
      final player = _CountingPlayer();
      final rig = GameRig(player: player);
      await playing(tester, 11000, rig: rig);
      player.pause();
      await rig.run(tester, 0);
      await tester.pump(const Duration(milliseconds: 200));
      final pausedAt = player.reads;
      for (var i = 0; i < 10; i++) {
        rig.wall += 500;
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(player.reads, pausedAt);

      player.play();
      await rig.run(tester, 0);
      await rig.run(tester, 500);
      expect(player.reads, greaterThan(pausedAt));
    });

    testWidgets('a popup shown before the pause is still hidden on time', (
      tester,
    ) async {
      final rig = await playing(tester, 11000);
      await typeText(tester, 'Hello');
      await press(tester, LogicalKeyboardKey.space);
      expect(inPopup('PERFECT'), findsOneWidget);
      rig.player.pause();
      await rig.run(tester, 0);
      rig.wall += 1000;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(inPopup('PERFECT'), findsNothing);
    });
  });

  group('wiring', () {
    testWidgets('the visibility source of the app reaches the game screen', (
      tester,
    ) async {
      final rig = GameRig();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        TypeokeApp(
          settings: AppSettings(),
          fixtures: Future.value([FixtureSong('a.json', testSong)]),
          createPlayer: rig.factory,
          nowMs: () => rig.wall,
          visibility: rig.visibility,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test Song'));
      await tester.pumpAndSettle();
      await rig.start(tester);
      await rig.run(tester, 500);
      rig.visibility.setHidden(true);
      await rig.run(tester, 0);
      expect(rig.player.state, PlayerState.paused);
      expect(find.text(hiddenNotice), findsOneWidget);
    });

    testWidgets('a pause the player never confirmed leaves no wording behind', (
      tester,
    ) async {
      final player = _DeafPlayer();
      final rig = GameRig(player: player);
      await playing(tester, 11000, rig: rig);
      rig.visibility.setHidden(true);
      await rig.run(tester, 0);
      expect(player.state, PlayerState.playing, reason: 'the pause was lost');
      rig.visibility.setHidden(false);
      player.pauseForReal();
      await rig.run(tester, 0);
      expect(find.text(pausedNotice), findsOneWidget);
      expect(find.text(hiddenNotice), findsNothing);
    });
  });

  group('fixed slots', () {
    for (final scale in const [1.0, 2.0]) {
      testWidgets('the lyrics and the typing area stay where they are in '
          'every state, text scale $scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final rig = GameRig();
        // Tall enough to need no scrolling: the test fonts are wider than the
        // bundled one, and a scroll to the focused button would move the page.
        await rig.pump(tester, size: const Size(1280, 3200));
        (Offset, Offset) places() => (
          tester.getTopLeft(find.byType(LyricsView)),
          tester.getTopLeft(find.byType(TypingArea)),
        );
        final ready = places();
        void expectSame(String state) => expect(places(), ready, reason: state);

        await rig.start(tester);
        await rig.run(tester, 11000);
        await tester.pump();
        expectSame('playing');

        rig.player.pause();
        await rig.run(tester, 0);
        await tester.pump();
        expect(resumeButton(), findsOneWidget);
        expectSame('paused');

        rig.player.startBuffering();
        await rig.run(tester, 0);
        expect(find.text(bufferingNotice), findsOneWidget);
        expectSame('buffering');

        rig.player.finishBuffering();
        rig.player.seek(17000);
        await rig.run(tester, 11200);
        expect(find.text(seekNotice), findsOneWidget);
        expectSame('seek notice');

        rig.visibility.setHidden(true);
        await rig.run(tester, 0);
        await tester.pump();
        expect(find.text(hiddenNotice), findsOneWidget);
        expect(find.text(seekNotice), findsOneWidget);
        expectSame('paused, hidden and seek notices');

        rig.visibility.setHidden(false);
        rig.player.play();
        await rig.run(tester, 0);
        await loseFocus(tester);
        expect(find.textContaining('lost the keyboard'), findsOneWidget);
        expectSame('keyboard lost');
      });
    }
  });

  group('seek', () {
    testWidgets('a jump shows a notice that stays until the end of the '
        'play, and the skipped words are MISS', (tester) async {
      final rig = await playing(tester, 11000);
      expect(find.text(seekNotice), findsNothing);
      rig.player.seek(17000);
      await rig.run(tester, 11200);
      expect(find.text(seekNotice), findsOneWidget);
      expect(inWord(0, find.text('MISS')), findsOneWidget);
      expect(inPopup('MISS'), findsOneWidget);

      await rig.run(tester, 14000);
      expect(find.text(seekNotice), findsOneWidget, reason: 'persistent');
      rig.player.pause();
      await rig.run(tester, 0);
      expect(find.text(seekNotice), findsOneWidget);
      expect(find.text(pausedNotice), findsOneWidget);
    });

    testWidgets('a backward seek leaves the resolved words as they were', (
      tester,
    ) async {
      final rig = await playing(tester, 11000);
      await typeText(tester, 'Hello');
      await press(tester, LogicalKeyboardKey.space);
      rig.player.seek(17000);
      await rig.run(tester, 11200);
      expect(inWord(0, find.text('PERFECT')), findsOneWidget);
      expect(inWord(1, find.text('MISS')), findsOneWidget);
      expect(inWord(2, find.text('MISS')), findsOneWidget);

      rig.player.seek(5000);
      await rig.run(tester, 11600);
      expect(find.text(seekNotice), findsOneWidget);
      expect(inWord(0, find.text('PERFECT')), findsOneWidget);
      expect(inWord(1, find.text('MISS')), findsOneWidget);
      expect(inWord(2, find.text('MISS')), findsOneWidget);
      expect(find.text('0 x1'), findsOneWidget, reason: 'no word scored again');
    });

    testWidgets('the notice is in Spanish too', (tester) async {
      final rig = GameRig();
      await rig.pump(tester, locale: const Locale('es'));
      await rig.start(tester);
      await rig.run(tester, 11000);
      rig.player.seek(30500);
      await rig.run(tester, 11200);
      expect(
        find.text(
          'Saltaste en el video, así que esta partida no será válida para las '
          'clasificaciones.',
        ),
        findsOneWidget,
      );
    });
  });

  group('layout', () {
    for (final (size, scale) in const [
      (Size(1280, 800), 1.0),
      (Size(1000, 700), 1.0),
      (Size(800, 700), 1.0),
      (Size(1280, 800), 2.0),
    ]) {
      testWidgets('nothing is drawn over the player rectangle while paused, '
          'with the Resume button and the seek notice at '
          '${size.width.toInt()} px, text scale $scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final rig = await playing(tester, 11000, size: size);
        final player = size.width >= 800
            ? const Size(640, 360)
            : const Size(480, 270);
        rig.player.seek(30500);
        await rig.run(tester, 11200);
        rig.player.pause();
        await rig.run(tester, 0);
        await tester.pump();
        expect(find.text(seekNotice), findsOneWidget);
        expect(find.text(pausedNotice), findsOneWidget);
        expect(resumeButton(), findsOneWidget);
        expectPlayerAreaClear(tester, player);

        rig.visibility.setHidden(true);
        await tester.pump();
        expectPlayerAreaClear(tester, player);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
