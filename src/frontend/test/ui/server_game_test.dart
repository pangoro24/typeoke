import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';
import 'package:typeoke_frontend/ui/leave_song_dialog.dart';
import 'package:typeoke_frontend/ui/typing_area.dart';

import '../support/account_support.dart';
import '../support/game_rig.dart' show expectPlayerAreaClear;
import '../support/server_game_support.dart';

const _waiting = 'Getting the lyrics… The video waits.';
const _counts = 'Starting counts one play. Plays left today: 2 of 3.';
const _dailyLimit = 'You used all 3 plays of your Free plan today.';

FilledButton _startButton(WidgetTester tester) => tester.widget(
  find.ancestor(
    of: find.byIcon(Icons.play_arrow),
    matching: find.byWidgetPredicate((widget) => widget is FilledButton),
  ),
);

/// The browser asks for [location], as its Back button does.
Future<void> _browserGoes(WidgetTester tester, String location) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': location, 'state': null}),
    ),
    (_) {},
  );
}

Future<void> _back(WidgetTester tester, ServerGameRig rig) async {
  await tester.tap(find.text('Back to songs'));
  await rig.settle(tester);
}

bool _focused(WidgetTester tester, String label) =>
    Focus.of(tester.element(find.text(label))).hasPrimaryFocus;

Rect _dialogRect(WidgetTester tester) => tester.getRect(
  find
      .descendant(
        of: find.byKey(leaveSongDialogKey),
        matching: find.byType(Material),
      )
      .first,
);

/// A rig whose start answers only when the test completes [_Held.answer].
Future<(ServerGameRig, Completer<http.Response>)> _held(
  WidgetTester tester,
) async {
  final rig = await ServerGameRig.create();
  final answer = Completer<http.Response>();
  rig.account.startSession = (_) => answer.future;
  await rig.open(tester);
  return (rig, answer);
}

void main() {
  testWidgets('an answer behind the leave dialog waits for Keep playing', (
    tester,
  ) async {
    final (rig, answer) = await _held(tester);
    await rig.pressStart(tester);
    await _back(tester, rig);
    expect(find.byKey(leaveSongDialogKey), findsOneWidget);

    answer.complete(jsonReply(startedBody()));
    await rig.settle(tester);
    await rig.run(tester, 500);

    expect(rig.player.state, isNot(PlayerState.playing));
    expect(rig.player.currentTimeMs, 0);
    expect(_focused(tester, 'Keep playing'), isTrue);

    await tester.tap(find.text('Keep playing'));
    await rig.settle(tester);
    expect(rig.player.state, PlayerState.playing);
  });

  testWidgets('Leave song after an answer behind the dialog plays nothing', (
    tester,
  ) async {
    final (rig, answer) = await _held(tester);
    await rig.pressVideoPlay(tester);
    await _back(tester, rig);
    answer.complete(jsonReply(startedBody()));
    await rig.settle(tester);

    expect(rig.player.state, PlayerState.paused);
    await tester.tap(find.text('Leave song'));
    await tester.pumpAndSettle();
    expect(find.byType(GameScreen), findsNothing);
  });

  testWidgets('a refusal closes the dialog asked while starting', (
    tester,
  ) async {
    final (rig, answer) = await _held(tester);
    await rig.pressStart(tester);
    await _back(tester, rig);

    answer.complete(errorReply('PLAN_UNAVAILABLE', 503));
    await rig.settle(tester);

    expect(find.byKey(leaveSongDialogKey), findsNothing);
    expect(find.byType(GameScreen), findsOneWidget);
    expect(rig.player.state, PlayerState.cued);
  });

  testWidgets('Back before the video reports playing keeps it stopped', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    final player = LaggyPlayer();
    rig.player = player;
    await rig.open(tester);
    await rig.pressStart(tester);
    expect(player.playRequests, 1);

    await _back(tester, rig);
    player.reportPlaying();
    await rig.settle(tester);

    expect(player.state, PlayerState.paused);
    expect(_focused(tester, 'Keep playing'), isTrue);
    expect(player.playRequests, 1);
    await tester.tap(find.text('Keep playing'));
    await rig.settle(tester);
    expect(player.playRequests, 2);
  });

  testWidgets('Back while buffering pauses and Keep playing plays', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.pressStart(tester);
    rig.player.startBuffering();
    await rig.settle(tester);

    await _back(tester, rig);
    expect(rig.player.state, PlayerState.paused);

    await tester.tap(find.text('Keep playing'));
    await rig.settle(tester);
    expect(rig.player.state, PlayerState.playing);
  });

  testWidgets('a player error while starting says the play counts', (
    tester,
  ) async {
    final (rig, answer) = await _held(tester);
    await rig.pressStart(tester);

    rig.player.raiseError(PlayerErrorReason.playbackError);
    await rig.settle(tester);

    expect(find.text('This play still counts toward today.'), findsOneWidget);
    answer.complete(jsonReply(startedBody()));
    await rig.settle(tester);
    expect(rig.player.state, PlayerState.cued);
  });

  testWidgets('a player error closes the leave dialog', (tester) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.pressStart(tester);
    await _back(tester, rig);

    rig.player.raiseError(PlayerErrorReason.playbackError);
    await rig.settle(tester);

    expect(find.byKey(leaveSongDialogKey), findsNothing);
    expect(find.byType(GameScreen), findsOneWidget);
    expect(rig.player.state, PlayerState.paused);
  });

  testWidgets('DAILY_LIMIT without a summary says so and allows a retry', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    rig.account.account = () => errorReply('PLAN_UNAVAILABLE', 503);
    rig.account.startSession = (_) => errorReply('DAILY_LIMIT', 429);
    await rig.open(tester);

    await rig.pressStart(tester);

    expect(
      find.text('You used all your plays for today. Try again later.'),
      findsOneWidget,
    );
    expect(_startButton(tester).onPressed, isNotNull);
    await rig.pressStart(tester);
    expect(rig.startCalls, 2);
  });

  for (final size in const [
    Size(1280, 800),
    Size(1024, 768),
    Size(1000, 500),
    Size(800, 500),
    Size(560, 700),
  ]) {
    testWidgets('the leave dialog never covers the player at $size, text 2.0', (
      tester,
    ) async {
      final rig = await ServerGameRig.create();
      await rig.open(tester);
      await rig.pressStart(tester);
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await rig.settle(tester);
      // Narrow windows cut the page: the handler is what Back calls.
      await tester.binding.handlePopRoute();
      await rig.settle(tester);

      final player = tester.getRect(find.byKey(playerAreaKey));
      final dialog = _dialogRect(tester);
      expect(dialog.overlaps(player), isFalse, reason: '$dialog $player');
      expect(
        (Offset.zero & size).contains(dialog.center),
        isTrue,
        reason: '$dialog',
      );
      await tester.ensureVisible(find.text('Keep playing'));
      await tester.tap(find.text('Keep playing'));
      await rig.settle(tester);
      expect(find.byKey(leaveSongDialogKey), findsNothing);
    });
  }

  testWidgets('a refused speed says what a new play counts; Tab reaches "Play '
      'at 1x", which starts it', (tester) async {
    final rig = await ServerGameRig.create();
    rig.player.refusesRate = true;
    // As the server does, the session echoes the settings asked for.
    rig.account.startSession = (call) =>
        jsonReply({...startedBody(), 'settings': call.body['settings']});
    await rig.open(tester);
    await tester.tap(find.text('0.80x'));
    await rig.pressStart(tester);
    await rig.run(tester, 3000);
    await rig.settle(tester);

    expect(find.textContaining('does not accept'), findsOneWidget);
    expect(find.textContaining('Starting counts one play'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await rig.settle(tester);
    expect(rig.startCalls, 1);

    rig.player.refusesRate = false;
    final button = find.widgetWithText(FilledButton, 'Play at 1x');
    for (var i = 0; i < 6; i++) {
      if (Focus.of(tester.element(find.text('Play at 1x'))).hasFocus) break;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(button, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await rig.settle(tester);
    expect(rig.startCalls, 2);
    expect(rig.player.playbackRatePct, 100);
    expect(find.textContaining('does not accept'), findsNothing);
  });

  testWidgets('opening the song starts no session and shows what it counts', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);

    expect(find.text(_counts), findsOneWidget);
    expect(find.textContaining('Hello'), findsNothing);
    final typingTop = tester.getTopLeft(find.byKey(typingFieldKey)).dy;
    await rig.pressStart(tester);
    expect(tester.getTopLeft(find.byKey(typingFieldKey)).dy, typingTop);
    expect(rig.startCalls, 1);
  });

  testWidgets('nothing is counted while the song is only open', (tester) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.run(tester, 1000);

    expect(rig.startCalls, 0);
    expectPlayerAreaClear(tester, const Size(640, 360));
  });

  testWidgets('Start asks once, then plays the returned timeline', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    final answer = Completer<http.Response>();
    rig.account.startSession = (_) => answer.future;
    await rig.open(tester);

    await rig.pressStart(tester);
    expect(find.text('Starting…'), findsOneWidget);
    expect(find.text(_waiting), findsNothing);
    expect(rig.player.state, PlayerState.cued);
    await tester.tap(find.text('Starting…'));
    await rig.settle(tester);
    expect(rig.startCalls, 1);
    expect(tester.widget<Switch>(find.byType(Switch).first).onChanged, isNull);

    answer.complete(jsonReply(startedBody()));
    await rig.settle(tester);
    await rig.run(tester, 500);

    expect(rig.player.state, PlayerState.playing);
    expect(find.text('Hello bright moon'), findsOneWidget);
    expect(find.text(_counts), findsNothing);
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    expect(find.byKey(typingFieldKey), findsOneWidget);
  });

  testWidgets(
    'play pressed on the video first: paused, then resumed from the same point',
    (tester) async {
      final rig = await ServerGameRig.create();
      final answer = Completer<http.Response>();
      rig.account.startSession = (_) => answer.future;
      await rig.open(tester);
      rig.player.seek(5000);

      await rig.pressVideoPlay(tester);

      expect(rig.player.state, PlayerState.paused);
      expect(find.text(_waiting), findsOneWidget);
      expect(find.text('Starting…'), findsOneWidget);
      // A second press while waiting is paused too and asks nothing more.
      await rig.pressVideoPlay(tester);
      expect(rig.player.state, PlayerState.paused);
      expect(rig.startCalls, 1);

      answer.complete(jsonReply(startedBody()));
      await rig.settle(tester);

      expect(rig.player.state, PlayerState.playing);
      expect(rig.player.currentTimeMs, 5000);
      expect(find.text(_waiting), findsNothing);
    },
  );

  testWidgets('a hidden tab does not start playing when the answer arrives', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    final answer = Completer<http.Response>();
    rig.account.startSession = (_) => answer.future;
    await rig.open(tester);
    await rig.pressStart(tester);

    rig.visibility.setHidden(true);
    answer.complete(jsonReply(startedBody()));
    await rig.settle(tester);
    expect(rig.player.state, PlayerState.cued);
    const counted = 'This play is already counted. Press Start to begin.';
    expect(find.text(counted), findsOneWidget);

    rig.visibility.setHidden(false);
    await rig.pressStart(tester);
    expect(rig.player.state, PlayerState.playing);
    expect(find.text(counted), findsNothing);
    expect(rig.startCalls, 1);
  });

  for (final (name, reply, message) in [
    (
      'PLAN_UNAVAILABLE',
      () => errorReply('PLAN_UNAVAILABLE', 503),
      'Your plan could not be checked right now.',
    ),
    (
      'RATE_LIMITED',
      () => errorReply('RATE_LIMITED', 429),
      'Too many requests in a short time.',
    ),
    (
      'UPSTREAM_UNAVAILABLE',
      () => errorReply('UPSTREAM_UNAVAILABLE', 503),
      'A service Typeoke needs is not answering right now.',
    ),
    (
      'a network error',
      () => throw http.ClientException('down'),
      'Could not reach the server.',
    ),
  ]) {
    testWidgets('$name keeps the video paused and Start retries', (
      tester,
    ) async {
      final rig = await ServerGameRig.create();
      var refuse = true;
      rig.account.startSession = (_) =>
          refuse ? reply() : jsonReply(startedBody());
      await rig.open(tester);

      await rig.pressVideoPlay(tester);

      expect(find.textContaining(message), findsOneWidget);
      expect(rig.player.state, PlayerState.paused);
      expect(find.text(_waiting), findsNothing);
      expect(_startButton(tester).onPressed, isNotNull);

      refuse = false;
      await rig.pressStart(tester);
      expect(find.textContaining(message), findsNothing);
      expect(rig.player.state, PlayerState.playing);
    });
  }

  testWidgets('DAILY_LIMIT disables Start and says when to play again', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    rig.account.startSession = (_) {
      rig.account.account = () => jsonReply(accountBody(used: 3));
      return errorReply('DAILY_LIMIT', 429);
    };
    await rig.open(tester);

    await rig.pressStart(tester);

    expect(find.textContaining(_dailyLimit), findsOneWidget);
    expect(find.text(_counts), findsNothing);
    expect(_startButton(tester).onPressed, isNull);
    await rig.pressVideoPlay(tester);
    expect(rig.player.state, PlayerState.paused);
    expect(rig.startCalls, 1);
  });

  testWidgets('with no plays left Start is disabled until the reset time', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    rig.account.account = () => jsonReply(accountBody(used: 3));
    await rig.open(tester);

    expect(find.textContaining(_dailyLimit), findsOneWidget);
    expect(_startButton(tester).onPressed, isNull);
    await rig.pressVideoPlay(tester);
    expect(rig.player.state, PlayerState.paused);
    expect(rig.startCalls, 0);

    rig.account.account = () => jsonReply(accountBody(used: 0));
    final wait = nextReset.difference(rig.now);
    rig.now = nextReset.add(const Duration(seconds: 2));
    await tester.pump(wait + const Duration(seconds: 2));
    await rig.settle(tester);

    expect(find.textContaining(_dailyLimit), findsNothing);
    expect(_startButton(tester).onPressed, isNotNull);
  });

  testWidgets('SONG_NOT_RESOLVED offers only the way back to Play', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    rig.account.startSession = (_) => errorReply('SONG_NOT_RESOLVED', 404);
    await rig.open(tester);

    await rig.pressStart(tester);

    expect(
      find.textContaining('This song needs to be checked again.'),
      findsOneWidget,
    );
    expect(find.text('Start'), findsNothing);
    expect(find.text('Back to songs'), findsOneWidget);
    await rig.pressVideoPlay(tester);
    expect(rig.player.state, PlayerState.paused);
    expect(rig.startCalls, 1);
    await tester.tap(find.widgetWithText(FilledButton, 'Back to songs'));
    await tester.pumpAndSettle();
    expect(find.byType(GameScreen), findsNothing);
  });

  testWidgets('a song that cannot be opened says why and goes back', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    rig.account.resolve = () => errorReply('NOT_EMBEDDABLE', 422);
    await rig.open(tester);

    expect(find.textContaining('does not allow playing it'), findsOneWidget);
    await tester.tap(find.text('Back to songs'));
    await tester.pumpAndSettle();
    expect(find.text('Check song'), findsOneWidget);
  });

  testWidgets('before Start, leaving asks nothing', (tester) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);

    await tester.tap(find.text('Back to songs'));
    await tester.pumpAndSettle();

    expect(find.byKey(leaveSongDialogKey), findsNothing);
    expect(find.byType(GameScreen), findsNothing);
    expect(rig.startCalls, 0);
  });

  testWidgets('after a start, Back to songs asks; Keep playing resumes', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.pressStart(tester);

    await tester.tap(find.text('Back to songs'));
    await rig.settle(tester);

    expect(find.text('Leave this song?'), findsOneWidget);
    expect(
      find.text(
        'The play still counts toward today, and its score is not saved.',
      ),
      findsOneWidget,
    );
    expect(rig.player.state, PlayerState.paused);
    final dialog = tester.getRect(
      find
          .descendant(
            of: find.byKey(leaveSongDialogKey),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(dialog.overlaps(tester.getRect(find.byKey(playerAreaKey))), isFalse);
    // Keep playing has the focus.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await rig.settle(tester);
    expect(find.byKey(leaveSongDialogKey), findsNothing);
    expect(rig.player.state, PlayerState.playing);
    expect(find.byType(GameScreen), findsOneWidget);
  });

  testWidgets('Leave song goes back to Play', (tester) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.pressStart(tester);

    await tester.tap(find.text('Back to songs'));
    await rig.settle(tester);
    await tester.tap(find.text('Leave song'));
    await tester.pumpAndSettle();

    expect(find.byType(GameScreen), findsNothing);
    expect(find.text('Check song'), findsOneWidget);
  });

  testWidgets('browser Back after a start asks and keeps the address', (
    tester,
  ) async {
    final reported = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      (call) async {
        if (call.method == 'routeInformationUpdated') {
          reported.add((call.arguments as Map)['uri'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        null,
      ),
    );
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.pressStart(tester);
    reported.clear();

    await _browserGoes(tester, '/play');
    await rig.settle(tester);

    expect(find.byKey(leaveSongDialogKey), findsOneWidget);
    expect(find.byType(GameScreen), findsOneWidget);
    expect(reported.last, '/play/song/abcdefghijk');

    // Back again closes the dialog like Keep playing.
    await _browserGoes(tester, '/play');
    await rig.settle(tester);
    expect(find.byKey(leaveSongDialogKey), findsNothing);
    expect(find.byType(GameScreen), findsOneWidget);

    await _browserGoes(tester, '/play');
    await rig.settle(tester);
    await tester.tap(find.text('Leave song'));
    await tester.pumpAndSettle();
    expect(find.byType(GameScreen), findsNothing);
  });

  testWidgets('a player error after a start says the play counts', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.pressStart(tester);

    rig.player.raiseError(PlayerErrorReason.playbackError);
    await rig.settle(tester);

    expect(find.text('This play still counts toward today.'), findsOneWidget);
    expect(find.text('No play was recorded.'), findsNothing);
    await tester.tap(find.text('Back to songs'));
    await tester.pumpAndSettle();
    expect(find.byType(GameScreen), findsNothing);
  });

  testWidgets('a finished play leaves without asking; Play again counts anew', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.pressStart(tester);
    rig.player.end();
    await rig.settle(tester);

    await tester.tap(find.text('Play again'));
    await rig.settle(tester);
    expect(find.text(_counts), findsOneWidget);
    expect(rig.startCalls, 1);

    await rig.pressStart(tester);
    expect(rig.startCalls, 2);
  });
}
