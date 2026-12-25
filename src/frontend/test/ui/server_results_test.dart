import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';
import 'package:typeoke_frontend/ui/leave_song_dialog.dart';
import 'package:typeoke_frontend/ui/results_view.dart';
import 'package:typeoke_frontend/ui/sign_in_again_dialog.dart';
import 'package:typeoke_frontend/ui/typing_area.dart';

import '../api/api_support.dart';
import '../support/account_support.dart';
import '../support/game_rig.dart';
import '../support/server_game_support.dart';

const _saving = 'Saving your result…';
const _notSaved =
    'Your result was not saved. The play still counts toward today.';

/// Starts a play and lets the video end.
Future<void> _finishPlay(WidgetTester tester, ServerGameRig rig) async {
  await rig.pressStart(tester);
  await rig.run(tester, 500);
  rig.player.end();
  await rig.settle(tester);
}

/// A play that ends with the sign-in expired.
Future<ServerGameRig> _expired(WidgetTester tester) async {
  final rig = await ServerGameRig.create();
  rig.account.finish = (_) {
    if (rig.account.env.refuseRefresh) {
      return jsonReply({'message': 'Unauthorized'}, 401);
    }
    return jsonReply(resultJson);
  };
  await rig.open(tester);
  await rig.pressStart(tester);
  rig.account.env.refuseRefresh = true;
  rig.player.end();
  await rig.settle(tester);
  return rig;
}

Future<void> _signIn(WidgetTester tester, ServerGameRig rig) async {
  rig.account.env.refuseRefresh = false;
  final fields = find.descendant(
    of: find.byKey(signInAgainDialogKey),
    matching: find.byType(TextField),
  );
  await tester.enterText(fields.first, 'a@b.test');
  await tester.enterText(fields.last, 'a-password');
  await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
  await rig.settle(tester);
}

/// A player that reports the moment it is asked to play.
class _WatchedPlayer extends RigPlayer {
  VoidCallback? onPlay;

  @override
  void play() {
    onPlay?.call();
    super.play();
  }
}

Future<void> _browserBack(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(
      const MethodCall('pushRouteInformation', {
        'location': '/play',
        'state': null,
      }),
    ),
    (_) {},
  );
}

int _finishCalls(ServerGameRig rig) =>
    rig.account.callsTo('POST', '/v1/sessions/session-1/finish').length;

FilledButton _playAgain(WidgetTester tester) =>
    tester.widget(find.byKey(playAgainKey));

Rect _dialogRect(WidgetTester tester, Key key) => tester.getRect(
  find.descendant(of: find.byKey(key), matching: find.byType(Material)).first,
);

ScrollPosition _page(WidgetTester tester) => Scrollable.of(
  tester.element(find.byKey(playerAreaKey)),
  axis: Axis.vertical,
).position;

/// Records the browser tab titles the app sets.
List<String> _titles(WidgetTester tester) {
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
  return titles;
}

const _askTitle = 'Leave without saving?';

Future<void> _backToSongs(WidgetTester tester, ServerGameRig rig) async {
  await tester.tap(find.text('Back to songs'));
  await rig.settle(tester);
}

/// A play whose every finish attempt gets [reply].
Future<ServerGameRig> _finished(
  WidgetTester tester,
  FutureOr<http.Response> Function() reply,
) async {
  final rig = await ServerGameRig.create();
  rig.account.finish = (_) => reply();
  await rig.open(tester);
  await _finishPlay(tester, rig);
  return rig;
}

/// A result left as "not saved" after a refused body.
Future<ServerGameRig> _refused(WidgetTester tester) =>
    _finished(tester, () => errorReply('VALIDATION_ERROR', 400));

void main() {
  testWidgets('saving shows no score; then the server result takes its place', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    final answer = Completer<http.Response>();
    rig.account.finish = (_) => answer.future;
    await rig.open(tester);
    await _finishPlay(tester, rig);

    expect(find.text(_saving), findsOneWidget);
    expect(find.byKey(resultsBreakdownKey), findsNothing);
    expect(find.text('Score'), findsNothing);
    expect(find.byKey(playAgainKey), findsNothing);
    final body = rig.account
        .callsTo('POST', '/v1/sessions/session-1/finish')
        .single
        .body;
    expect(body.keys, containsAll(['events', 'clientResult']));

    answer.complete(jsonReply(resultJson));
    await rig.settle(tester);

    // The server's score, not the live one (nothing was typed).
    expect(find.text('1,200'), findsOneWidget);
    expect(find.byKey(resultsBreakdownKey), findsOneWidget);
    expect(find.text(_saving), findsNothing);
    expect(_playAgain(tester).focusNode!.hasFocus, isTrue);
    expect(
      find.text('Starting counts one play. Plays left today: 1 of 3.'),
      findsOneWidget,
    );
    expectPlayerAreaClear(tester, const Size(640, 360));
  });

  testWidgets('a server result of a play that jumped says so', (tester) async {
    final rig = await ServerGameRig.create();
    rig.account.finish = (_) => jsonReply({...resultJson, 'seeked': true});
    await rig.open(tester);
    await _finishPlay(tester, rig);

    expect(
      find.text('Not eligible for leaderboards: you jumped in the video.'),
      findsOneWidget,
    );
  });

  testWidgets('retries are told; then Try saving again sends the same log', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    var broken = true;
    rig.account.finish = (_) =>
        broken ? errorReply('INTERNAL_ERROR', 500) : jsonReply(resultJson);
    await rig.open(tester);
    await _finishPlay(tester, rig);

    for (final (retry, delay) in [(1, 2), (2, 4), (3, 8)]) {
      expect(
        find.text('Could not reach the server. Trying again ($retry of 3)…'),
        findsOneWidget,
      );
      await tester.pump(Duration(seconds: delay));
      await rig.settle(tester);
    }

    expect(find.text(_notSaved), findsOneWidget);
    expect(find.text('Not saved'), findsOneWidget);
    expect(find.byKey(resultsBreakdownKey), findsNothing);
    expect(find.byKey(playAgainKey), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(trySavingAgainKey))
          .focusNode!
          .hasFocus,
      isTrue,
    );

    broken = false;
    await tester.tap(find.byKey(trySavingAgainKey));
    await rig.settle(tester);

    expect(find.text('1,200'), findsOneWidget);
    expect(_finishCalls(rig), 5);
  });

  for (final (name, reply, message) in [
    (
      'a damaged log',
      () => jsonReply({
        'code': 'PLAY_REJECTED',
        'message': 'generic text',
        'reason': 'NON_MONOTONIC_TIME',
      }, 422),
      'This play was not scored: the recording of your typing was damaged.',
    ),
    (
      'typing too fast',
      () => jsonReply({
        'code': 'PLAY_REJECTED',
        'message': 'generic text',
        'reason': 'IMPLAUSIBLE_TYPING_SPEED',
      }, 422),
      'This play was not scored: the typing was faster than a person can '
          'type.',
    ),
    (
      'an unknown reason',
      () => errorReply('PLAY_REJECTED', 422),
      'This play was not scored.',
    ),
    (
      'SESSION_EXPIRED',
      () => errorReply('SESSION_EXPIRED', 410),
      'Your result was not saved because the game session ended. The play '
          'still counts toward today.',
    ),
    (
      'SESSION_FINISHED',
      () => errorReply('SESSION_FINISHED', 409),
      'This result was already saved. You can see it in History.',
    ),
  ]) {
    testWidgets('$name is told without a score', (tester) async {
      final rig = await ServerGameRig.create();
      rig.account.finish = (_) => reply();
      await rig.open(tester);
      await _finishPlay(tester, rig);

      expect(find.text(message), findsOneWidget);
      expect(find.text('Score'), findsNothing);
      expect(
        find.text("It still counts as one of today's plays."),
        message.startsWith('This play was') ? findsOneWidget : findsNothing,
      );
      expect(_playAgain(tester).onPressed, isNotNull);
    });
  }

  testWidgets('after the last play, Play again waits for the reset', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    rig.account.account = () => jsonReply(accountBody(used: 2));
    await rig.open(tester);
    await _finishPlay(tester, rig);

    expect(_playAgain(tester).onPressed, isNull);
    expect(
      find.textContaining('You used all 3 plays of your Free plan today.'),
      findsOneWidget,
    );

    final wait = nextReset.difference(rig.now);
    rig.now = nextReset.add(const Duration(seconds: 2));
    rig.account.account = () => jsonReply(accountBody(used: 0));
    await tester.pump(wait + const Duration(seconds: 2));
    await rig.settle(tester);

    expect(_playAgain(tester).onPressed, isNotNull);
  });

  testWidgets('Play again starts a new session', (tester) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await _finishPlay(tester, rig);

    await tester.tap(find.byKey(playAgainKey));
    await rig.settle(tester);
    expect(rig.startCalls, 1);
    await _finishPlay(tester, rig);

    expect(rig.startCalls, 2);
    expect(_finishCalls(rig), 2);
  });

  testWidgets('an expired sign-in asks over the results and sends once', (
    tester,
  ) async {
    final rig = await _expired(tester);

    expect(find.byKey(signInAgainDialogKey), findsOneWidget);
    expect(find.byType(GameScreen), findsOneWidget);
    final dialog = _dialogRect(tester, signInAgainDialogKey);
    expect(dialog.overlaps(tester.getRect(find.byKey(playerAreaKey))), isFalse);
    expect(_finishCalls(rig), 1);

    await _signIn(tester, rig);

    expect(find.byKey(signInAgainDialogKey), findsNothing);
    expect(find.text('1,200'), findsOneWidget);
    expect(_finishCalls(rig), 2);
    final calls = rig.account.callsTo('POST', '/v1/sessions/session-1/finish');
    expect(calls.last.body, calls.first.body);
  });

  testWidgets('the expired sign-in is said once while the dialog is open', (
    tester,
  ) async {
    await _expired(tester);

    expect(
      find.text('Your sign-in expired. Sign in again to continue.'),
      findsOneWidget,
    );
  });

  testWidgets('a required password reset goes to its second step', (
    tester,
  ) async {
    final rig = await _expired(tester);
    rig.account.env.requireReset = true;

    await _signIn(tester, rig);
    await tester.pumpAndSettle();

    expect(find.byType(GameScreen), findsNothing);
    expect(
      find.text(
        'You need to choose a new password. We sent a code to your email.',
      ),
      findsOneWidget,
    );
    expect(find.text('Save new password'), findsOneWidget);
  });

  testWidgets('empty fields keep the dialog open', (tester) async {
    await _expired(tester);

    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Fill in every field to continue.'), findsOneWidget);
    expect(find.byKey(signInAgainDialogKey), findsOneWidget);
  });

  testWidgets('Esc keeps the result to be saved later', (tester) async {
    final rig = await _expired(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await rig.settle(tester);

    expect(find.byKey(signInAgainDialogKey), findsNothing);
    expect(find.text(_notSaved), findsOneWidget);
    await tester.tap(find.byKey(trySavingAgainKey));
    await rig.settle(tester);
    expect(find.byKey(signInAgainDialogKey), findsOneWidget);
  });

  testWidgets('browser Back closes Sign in again and stays on the game', (
    tester,
  ) async {
    final rig = await _expired(tester);

    await _browserBack(tester);
    await rig.settle(tester);

    expect(find.byKey(signInAgainDialogKey), findsNothing);
    expect(find.byType(GameScreen), findsOneWidget);
    expect(find.text(_notSaved), findsOneWidget);
  });

  testWidgets('Sign out in the dialog goes to Sign in', (tester) async {
    await _expired(tester);

    await tester.tap(find.widgetWithText(TextButton, 'Sign out'));
    await tester.pumpAndSettle();

    expect(find.byType(GameScreen), findsNothing);
    expect(find.text('You signed out.'), findsOneWidget);
  });

  for (final size in const [Size(1024, 768), Size(800, 500), Size(560, 700)]) {
    testWidgets('Sign in again never covers the player at $size, text 2.0', (
      tester,
    ) async {
      final rig = await _expired(tester);
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await rig.settle(tester);

      final player = tester.getRect(find.byKey(playerAreaKey));
      final dialog = _dialogRect(tester, signInAgainDialogKey);
      expect(dialog.overlaps(player), isFalse, reason: '$dialog $player');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Keep playing scrolls back to the player before it plays', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    final player = _WatchedPlayer();
    rig.player = player;
    await rig.open(tester);
    await rig.pressStart(tester);
    tester.view.physicalSize = const Size(800, 500);
    await rig.settle(tester);
    final before = _page(tester).pixels;

    await tester.binding.handlePopRoute();
    await rig.settle(tester);
    expect(_page(tester).pixels, greaterThan(before));
    double? playedAt;
    player.onPlay = () => playedAt = _page(tester).pixels;

    await tester.ensureVisible(find.text('Keep playing'));
    await tester.tap(find.text('Keep playing'));
    await rig.settle(tester);

    expect(playedAt, before);
  });

  testWidgets('Keep playing with the tab hidden does not play', (tester) async {
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.pressStart(tester);
    await rig.run(tester, 500);
    await tester.tap(find.text('Back to songs'));
    await rig.settle(tester);

    rig.visibility.setHidden(true);
    await tester.tap(find.text('Keep playing'));
    await rig.settle(tester);

    expect(find.byKey(leaveSongDialogKey), findsNothing);
    expect(rig.player.state, PlayerState.paused);
    expect(find.byKey(typingFieldKey), findsOneWidget);
    rig.visibility.setHidden(false);
    await rig.settle(tester);
    expect(rig.player.state, PlayerState.paused);
    await tester.tap(find.text('Resume'));
    await rig.settle(tester);
    expect(rig.player.state, PlayerState.playing);
  });

  testWidgets('the tab keeps the song title while a dialog is open', (
    tester,
  ) async {
    final titles = _titles(tester);
    final rig = await ServerGameRig.create();
    await rig.open(tester);
    await rig.pressStart(tester);
    expect(titles.last, 'A song - Typeoke');
    // The browser shows the title of the history entry it went back to until
    // the app sets one again.
    titles.clear();

    await _browserBack(tester);
    await rig.settle(tester);

    expect(find.byKey(leaveSongDialogKey), findsOneWidget);
    expect(titles.last, 'A song - Typeoke');
  });

  testWidgets('a locked long word fits at 400 x 700, text 2.0', (tester) async {
    const long = 'Extraordinariamente';
    final rig = GameRig(
      song: const Song(
        title: 'Test Song',
        language: 'es',
        durationS: 60,
        videoId: 'aaaaaaaaaaa',
        timeline: Timeline([
          Line(10000, 15000, long, [Word(long, 11000)]),
        ]),
      ),
    );
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await rig.pump(tester, size: const Size(400, 700));
    await rig.start(tester);

    expect(find.text(long), findsOneWidget);
    expect(tester.takeException(), isNull);
    // And once it is resolved, with its result beside it.
    await rig.run(tester, 14000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving an unsent result asks; Stay keeps the log', (
    tester,
  ) async {
    final rig = await _refused(tester);

    await _backToSongs(tester, rig);

    expect(find.text(_askTitle), findsOneWidget);
    expect(
      find.text(
        'Your result is not saved yet. If you leave, it is discarded. The play '
        'still counts toward today.',
      ),
      findsOneWidget,
    );
    final dialog = _dialogRect(tester, leaveSongDialogKey);
    expect(dialog.overlaps(tester.getRect(find.byKey(playerAreaKey))), isFalse);
    // Stay has the focus.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await rig.settle(tester);
    expect(find.byKey(leaveSongDialogKey), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(trySavingAgainKey))
          .focusNode!
          .hasFocus,
      isTrue,
    );
    await tester.tap(find.byKey(trySavingAgainKey));
    await rig.settle(tester);
    final calls = rig.account.callsTo('POST', '/v1/sessions/session-1/finish');
    expect(calls, hasLength(2));
    expect(calls.last.body, calls.first.body);
  });

  testWidgets('confirming leaves and sends nothing more', (tester) async {
    final rig = await _finished(
      tester,
      () => errorReply('INTERNAL_ERROR', 500),
    );

    await _backToSongs(tester, rig);
    expect(find.text(_askTitle), findsOneWidget);
    await tester.tap(find.text('Leave song'));
    await tester.pumpAndSettle();
    final sent = _finishCalls(rig);
    await tester.pump(const Duration(seconds: 30));

    expect(find.byType(GameScreen), findsNothing);
    expect(_finishCalls(rig), sent);
  });

  testWidgets('staying while retrying keeps the retries going', (tester) async {
    final rig = await _finished(
      tester,
      () => errorReply('INTERNAL_ERROR', 500),
    );

    await _backToSongs(tester, rig);
    await tester.tap(find.text('Stay'));
    await rig.settle(tester);
    await tester.pump(const Duration(seconds: 2));
    await rig.settle(tester);

    expect(_finishCalls(rig), 2);
  });

  testWidgets('an answer while asking closes the question', (tester) async {
    final answer = Completer<http.Response>();
    final rig = await _finished(tester, () => answer.future);

    await _backToSongs(tester, rig);
    expect(find.text(_askTitle), findsOneWidget);
    answer.complete(jsonReply(resultJson));
    await rig.settle(tester);

    expect(find.byKey(leaveSongDialogKey), findsNothing);
    expect(find.text('1,200'), findsOneWidget);
    expect(_playAgain(tester).focusNode!.hasFocus, isTrue);
  });

  testWidgets('browser Back with an unsent result asks too', (tester) async {
    final rig = await _refused(tester);

    await _browserBack(tester);
    await rig.settle(tester);

    expect(find.text(_askTitle), findsOneWidget);
    expect(find.byType(GameScreen), findsOneWidget);
  });

  testWidgets('a sign-in needed while asking waits for Stay', (tester) async {
    final rig = await ServerGameRig.create();
    final answer = Completer<http.Response>();
    rig.account.finish = (_) => answer.future;
    await rig.open(tester);
    await _finishPlay(tester, rig);
    await _backToSongs(tester, rig);

    rig.account.env.refuseRefresh = true;
    answer.complete(jsonReply({'message': 'Unauthorized'}, 401));
    await rig.settle(tester);
    expect(find.byKey(signInAgainDialogKey), findsNothing);
    expect(find.text(_askTitle), findsOneWidget);

    await tester.tap(find.text('Stay'));
    await rig.settle(tester);
    expect(find.byKey(signInAgainDialogKey), findsOneWidget);
  });

  for (final (name, reply) in [
    ('saved', () => jsonReply(resultJson)),
    ('rejected', () => errorReply('PLAY_REJECTED', 422)),
    ('out of session', () => errorReply('SESSION_EXPIRED', 410)),
  ]) {
    testWidgets('a result that is $name leaves without asking', (tester) async {
      final rig = await _finished(tester, reply);

      await _backToSongs(tester, rig);
      await tester.pumpAndSettle();

      expect(find.byType(GameScreen), findsNothing);
    });
  }

  testWidgets('after the deadline there is nothing to ask about', (
    tester,
  ) async {
    final rig = await _refused(tester);

    await tester.pump(const Duration(minutes: 20));
    await rig.settle(tester);
    await _backToSongs(tester, rig);
    await tester.pumpAndSettle();

    expect(find.byType(GameScreen), findsNothing);
  });

  testWidgets('an answer while the game closes keeps the Play page', (
    tester,
  ) async {
    final answer = Completer<http.Response>();
    final rig = await _finished(tester, () => answer.future);
    await _backToSongs(tester, rig);

    await tester.tap(find.text('Leave song'));
    await tester.pump();
    answer.complete(jsonReply(resultJson));
    await tester.pumpAndSettle();

    expect(find.byType(GameScreen), findsNothing);
    expect(find.text('Check song'), findsOneWidget);
  });

  testWidgets('a start answered while the game closes keeps the Play page', (
    tester,
  ) async {
    final rig = await ServerGameRig.create();
    final answer = Completer<http.Response>();
    rig.account.startSession = (_) => answer.future;
    await rig.open(tester);
    await rig.pressStart(tester);
    await _backToSongs(tester, rig);

    await tester.tap(find.text('Leave song'));
    await tester.pump();
    answer.complete(jsonReply(startedBody()));
    await tester.pumpAndSettle();

    expect(find.byType(GameScreen), findsNothing);
    expect(find.text('Check song'), findsOneWidget);
  });
}
