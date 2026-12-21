import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';

import '../api/api_support.dart';
import '../auth/auth_support.dart';
import 'account_support.dart';
import 'app_support.dart';
import 'fake_visibility.dart';
import 'game_rig.dart';

/// The answer of a started session with the timeline of the game tests.
Map<String, Object?> startedBody() => {
  'sessionId': 'session-1',
  'timeline': timelineToJson(testTimeline),
  'settings': settingsJson,
};

/// A player that reports `playing` only when the test says so, as the real one
/// does some time after it was asked to play.
class LaggyPlayer extends RigPlayer {
  int playRequests = 0;

  @override
  void play() => playRequests++;

  /// The video starts.
  void reportPlaying() => super.play();
}

/// The app on the game of the resolved song `abcdefghijk`, with a scripted API,
/// a simulated player and an injected wall clock.
class ServerGameRig {
  ServerGameRig._(this.account) {
    account.startSession = (_) => jsonReply(startedBody());
  }

  static Future<ServerGameRig> create() async =>
      ServerGameRig._(await AccountRig.create());

  final AccountRig account;
  RigPlayer player = RigPlayer();
  final FakeVisibility visibility = FakeVisibility();
  int wall = 1000;

  /// The date the app reads.
  DateTime now = start;

  int get startCalls => account.callsTo('POST', '/v1/sessions').length;

  Widget app() {
    return testApp(
      settings: AppSettings(),
      fixtures: Future.value(const []),
      createPlayer: (_) =>
          PlayerHandle(clock: player, view: const SizedBox.expand()),
      visibility: visibility,
      nowMs: () => wall,
      session: account.session,
      api: account.env.client,
      clock: () => now,
      toLocal: (utc) => utc.toUtc(),
      development: false,
    );
  }

  /// Opens the address of the game.
  Future<void> open(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    tester.platformDispatcher.defaultRouteNameTestValue =
        '/play/song/abcdefghijk';
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(app());
    await settle(tester);
  }

  /// Lets requests, state events and page changes finish without moving the
  /// video (the game tick keeps running, so `pumpAndSettle` could not end).
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Plays the video for [ms] in steps of 50 ms.
  Future<void> run(WidgetTester tester, int ms) async {
    for (var done = 0; done < ms; done += 50) {
      wall += 50;
      player.advance(50);
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pressStart(WidgetTester tester) async {
    await tester.tap(find.text('Start'));
    await settle(tester);
  }

  /// The player presses play on the YouTube player.
  Future<void> pressVideoPlay(WidgetTester tester) async {
    player.play();
    await settle(tester);
  }
}
