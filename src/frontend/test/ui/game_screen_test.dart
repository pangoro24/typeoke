import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/ui/app.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';
import 'package:typeoke_frontend/ui/lyrics_view.dart';
import 'package:typeoke_frontend/ui/theme.dart';

import '../support/game_rig.dart';

void main() {
  group('layout and loading', () {
    testWidgets('shows the heading, the four lanes and no values, with Start '
        'disabled while the player loads', (tester) async {
      final rig = GameRig(ready: false);
      await rig.pump(tester);
      expect(find.text('Test Song - English'), findsOneWidget);
      expect(find.text('Back to songs'), findsOneWidget);
      expect(find.byKey(lyricLineKey(0)), findsOneWidget);
      expect(find.byKey(lyricLineKey(1)), findsOneWidget);
      expect(find.byKey(lyricLineKey(2)), findsOneWidget);
      expect(find.byKey(lyricLineKey(3)), findsNothing);
      expect(find.text('Hello'), findsOneWidget);
      expect(find.text('moon'), findsOneWidget);
      expect(find.text('–'), findsNWidgets(3));
      expect(find.text('Loading the player…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(rig.button(tester, 'Start').onPressed, isNull);

      rig.player.becomeReady();
      await tester.pump();
      expect(find.text('Loading the player…'), findsNothing);
      expect(rig.button(tester, 'Start').onPressed, isNotNull);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'start');
    });

    testWidgets('shows the loading text without a spinner when the system asks '
        'for less motion', (tester) async {
      final rig = GameRig(ready: false);
      await rig.pump(tester, reduceMotion: true);
      expect(find.text('Loading the player…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('the player rectangle is 640 x 360 and nothing is drawn over '
        'it while loading, ready, playing and failed', (tester) async {
      final rig = GameRig(ready: false);
      await rig.pump(tester);
      expectPlayerAreaClear(tester, const Size(640, 360));

      rig.player.becomeReady();
      await tester.pump();
      expectPlayerAreaClear(tester, const Size(640, 360));

      await rig.start(tester);
      await rig.run(tester, 16000);
      expectPlayerAreaClear(tester, const Size(640, 360));

      rig.player.raiseError(PlayerErrorReason.playbackError);
      await tester.pump();
      expect(find.text('This video cannot be played.'), findsOneWidget);
      expectPlayerAreaClear(tester, const Size(640, 360));
    });

    testWidgets('below 1100 px the side panel moves under the player, which '
        'keeps at least 480 x 270', (tester) async {
      final rig = GameRig();
      await rig.pump(tester, size: const Size(1000, 700));
      expectPlayerAreaClear(tester, const Size(640, 360));
      final player = tester.getRect(find.byKey(playerAreaKey));
      expect(
        tester.getTopLeft(find.text('Score')).dy,
        greaterThan(player.bottom),
      );

      await rig.pump(tester, size: const Size(560, 700));
      expectPlayerAreaClear(tester, const Size(528, 297));

      await rig.pump(tester, size: const Size(400, 700));
      final small = tester.getSize(find.byKey(playerAreaKey));
      expect(small.width, 480);
      expect(small.height, 270);
      expectPlayerAreaClear(tester, const Size(480, 270));
    });
  });

  group('options and start', () {
    testWidgets('the options toggle before the start and are remembered for '
        'the next play', (tester) async {
      final settings = AppSettings();
      final rig = GameRig();
      await rig.pump(tester, settings: settings);
      expect(
        find.text('You can change these until the song starts.'),
        findsOneWidget,
      );
      expect(settings.playerOptions.accentInsensitive, isTrue);
      expect(settings.playerOptions.caseInsensitive, isTrue);

      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      await tester.tap(find.byType(Switch).last);
      await tester.pump();
      expect(settings.playerOptions.accentInsensitive, isFalse);
      expect(settings.playerOptions.caseInsensitive, isFalse);
      expect(
        tester.widgetList<Switch>(find.byType(Switch)).map((s) => s.value),
        [false, false],
      );
      expect(find.text('Off'), findsNWidgets(2));
    });

    testWidgets('the Start button starts playback and fixes the options', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await tester.tap(find.text('Start'));
      expect(rig.player.state, PlayerState.playing);
      await rig.run(tester, 500);
      expectOptionsReadOnly(tester);
      expect(find.text('Start'), findsNothing);
    });

    testWidgets("the player's own control starts the play too", (tester) async {
      final rig = GameRig();
      await rig.pump(tester);
      rig.player.play();
      await rig.run(tester, 500);
      expectOptionsReadOnly(tester);
      for (final toggle in tester.widgetList<Switch>(find.byType(Switch))) {
        expect(toggle.onChanged, isNull);
      }
    });

    testWidgets('options of the last play start the next one', (tester) async {
      final settings = AppSettings();
      settings.rememberPlayerOptions(
        const PlaySettings(accentInsensitive: false, caseInsensitive: true),
      );
      final rig = GameRig();
      await rig.pump(tester, settings: settings);
      expect(
        tester.widgetList<Switch>(find.byType(Switch)).map((s) => s.value),
        [false, true],
      );
    });
  });

  group('live values', () {
    testWidgets('the lanes follow the current line and accuracy shows after '
        'a word resolves', (tester) async {
      final rig = GameRig();
      await rig.pump(tester);
      await rig.start(tester);
      await rig.run(tester, 16000);
      final inCurrentLine = tester
          .widget<Text>(find.text('Hello'))
          .style
          ?.color;
      expect(inCurrentLine, AppTheme.light().colorScheme.onSurface);
      await rig.run(tester, 17000);
      for (var line = 0; line < 4; line++) {
        expect(find.byKey(lyricLineKey(line)), findsOneWidget);
      }
      expect(find.text('0.0%'), findsOneWidget);
      expect(find.text('0 x1'), findsOneWidget);
      expect(find.text('Score'), findsOneWidget);
      final previous = tester.widget<Text>(find.text('Hello'));
      expect(previous.style?.color, isNot(inCurrentLine));
      expect(
        previous.style?.color,
        AppTheme.light().colorScheme.onSurfaceVariant,
        reason: 'the previous line is faded',
      );
    });

    testWidgets('numbers follow the language', (tester) async {
      final rig = GameRig();
      await rig.pump(tester, locale: const Locale('es'));
      expect(find.text('Test Song - Inglés'), findsOneWidget);
      await rig.start(tester);
      await rig.run(tester, 17000);
      expect(find.textContaining('0,0'), findsOneWidget);
      expect(find.text('Puntos'), findsOneWidget);
    });
  });

  group('errors', () {
    final reasons = {
      PlayerErrorReason.invalidVideoId:
          'The video id of this song is not valid.',
      PlayerErrorReason.videoNotFound: 'The video was not found or is private.',
      PlayerErrorReason.notEmbeddable:
          'The video is unavailable or the owner does not allow playing it on '
          'other sites.',
      PlayerErrorReason.playbackError:
          'The video stopped because of a playback error.',
      PlayerErrorReason.playerNotLoaded:
          'The player could not be loaded. Check your internet connection.',
    };
    for (final entry in reasons.entries) {
      testWidgets('shows the reason for ${entry.key.name}, no Retry and the '
          'way back', (tester) async {
        final rig = GameRig(ready: false);
        await rig.pump(tester);
        rig.player.raiseError(entry.key);
        await tester.pump();
        expect(find.text('This video cannot be played.'), findsOneWidget);
        expect(find.text(entry.value), findsOneWidget);
        expect(find.text('No play was recorded.'), findsOneWidget);
        expect(find.text('Back to songs'), findsOneWidget);
        expect(find.text('Start'), findsNothing);
        expect(find.text('Hello bright moon'), findsNothing);
        expect(find.textContaining('Try again'), findsNothing);
      });
    }

    testWidgets('the error state keeps the player rectangle where it was', (
      tester,
    ) async {
      final rig = GameRig(ready: false);
      await rig.pump(tester);
      final before = tester.getRect(find.byKey(playerAreaKey));
      rig.player.raiseError(PlayerErrorReason.notEmbeddable);
      await tester.pump();
      expect(tester.getRect(find.byKey(playerAreaKey)), before);
    });

    testWidgets('an error during a play discards it and shows the error', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await rig.start(tester);
      await rig.run(tester, 11000);
      rig.player.raiseError(PlayerErrorReason.notEmbeddable);
      await tester.pump();
      expect(find.text('No play was recorded.'), findsOneWidget);
      expect(find.text('Score'), findsNothing);
      await rig.run(tester, 2000);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the error panel is announced and the way back has the focus', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final rig = GameRig(ready: false);
      await rig.pump(tester);
      rig.player.raiseError(PlayerErrorReason.playerNotLoaded);
      await tester.pump();
      final back = find.ancestor(
        of: find.text('Back to songs').last,
        matching: find.byType(FilledButton),
      );
      expect(tester.widget<FilledButton>(back).autofocus, isTrue);
      expect(
        tester
            .getSemantics(
              find.text(
                'The player could not be loaded. Check '
                'your internet connection.',
              ),
            )
            .getSemanticsData()
            .flagsCollection
            .isLiveRegion,
        isTrue,
      );
      handle.dispose();
    });

    testWidgets('a StateError from the clock shows the error state and no '
        'play', (tester) async {
      final rig = GameRig(player: _ClockFailsPlayer());
      await rig.pump(tester);
      await rig.start(tester);
      await rig.run(tester, 200);
      expect(
        find.text('The game stopped because of an internal problem.'),
        findsOneWidget,
      );
      expect(find.text('No play was recorded.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a StateError raised by a handler of the session shows the '
        'error state', (tester) async {
      final rig = GameRig(player: _HandlerFailsPlayer());
      await rig.pump(tester);
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.text('The game stopped because of an internal problem.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('navigation', () {
    testWidgets('opening a song shows the game, and Back to songs returns to '
        'the list and restores the page title', (tester) async {
      final titles = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemChrome.setApplicationSwitcherDescription') {
            titles.add((call.arguments as Map)['label'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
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
      expect(find.text('Test Song - English'), findsOneWidget);
      expect(titles, contains('Test Song - Typeoke'));

      await tester.tap(find.text('Back to songs'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a song to play.'), findsOneWidget);
      expect(titles.last, 'Typeoke');
    });

    testWidgets('a system Back (the browser Back button) closes the game like '
        'Back to songs', (tester) async {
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
      expect(find.text('Test Song - English'), findsOneWidget);

      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('Choose a song to play.'), findsOneWidget);
      expect(rig.player.disposed, isTrue);
    });

    testWidgets('leaving during a play discards it', (tester) async {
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
      await rig.run(tester, 11000);
      await tester.tap(find.text('Back to songs'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a song to play.'), findsOneWidget);
      expect(rig.player.disposed, isTrue);
    });
  });
}

/// A player whose clock fails, as an engine invariant break would.
class _ClockFailsPlayer extends RigPlayer {
  _ClockFailsPlayer() : super();

  @override
  int get currentTimeMs {
    if (state == PlayerState.playing && super.currentTimeMs > 100) {
      throw StateError('the clock failed');
    }
    return super.currentTimeMs;
  }
}

/// A player whose subscription schedules a callback that throws a StateError in
/// the zone of the session, like a failing handler would.
class _HandlerFailsPlayer extends RigPlayer {
  @override
  Stream<PlayerState> get states {
    scheduleMicrotask(() => throw StateError('a handler failed'));
    return super.states;
  }
}
