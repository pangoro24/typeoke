@Tags(['golden'])
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../api/api_support.dart';
import '../support/account_support.dart';
import '../support/golden.dart';
import '../support/server_game_support.dart';

/// The results of a game with a server session (ui-brief goldens 16 to 20).
void main() {
  setUpAll(loadAppFonts);

  /// Starts a play and lets the video end.
  Future<void> finish(WidgetTester tester, ServerGameRig rig) async {
    await rig.pressStart(tester);
    rig.player.end();
    await rig.settle(tester);
  }

  Future<void> golden(
    WidgetTester tester,
    ServerGameRig rig,
    String name,
    Brightness brightness,
    Future<void> Function(WidgetTester tester) prepare, {
    bool settle = true,
  }) {
    tester.platformDispatcher.defaultRouteNameTestValue =
        '/play/song/abcdefghijk';
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
    return expectScreenGolden(
      tester,
      name: name,
      size: const Size(1280, 800),
      brightness: brightness,
      app: rig.app(),
      prepare: prepare,
      settle: settle,
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets('saving, ${brightness.name}', (tester) async {
      final rig = await ServerGameRig.create();
      final answer = Completer<http.Response>();
      rig.account.finish = (_) => answer.future;
      await golden(
        tester,
        rig,
        'server_results_saving',
        brightness,
        (tester) => finish(tester, rig),
        settle: false,
      );
      answer.complete(jsonReply(resultJson));
    });

    testWidgets('server result of a play that jumped, ${brightness.name}', (
      tester,
    ) async {
      final rig = await ServerGameRig.create();
      rig.account.finish = (_) => jsonReply({...resultJson, 'seeked': true});
      await golden(
        tester,
        rig,
        'server_results_jumped',
        brightness,
        (tester) => finish(tester, rig),
      );
    });

    testWidgets('not counted, typed too fast, ${brightness.name}', (
      tester,
    ) async {
      final rig = await ServerGameRig.create();
      rig.account.finish = (_) => jsonReply({
        'code': 'PLAY_REJECTED',
        'message': 'generic text',
        'reason': 'IMPLAUSIBLE_TYPING_SPEED',
      }, 422);
      await golden(
        tester,
        rig,
        'server_results_rejected',
        brightness,
        (tester) => finish(tester, rig),
      );
    });

    testWidgets('not saved after three retries, ${brightness.name}', (
      tester,
    ) async {
      final rig = await ServerGameRig.create();
      rig.account.finish = (_) => errorReply('INTERNAL_ERROR', 500);
      await golden(tester, rig, 'server_results_not_saved', brightness, (
        tester,
      ) async {
        await finish(tester, rig);
        for (final delay in [2, 4, 8]) {
          await tester.pump(Duration(seconds: delay));
          await rig.settle(tester);
        }
      });
    });

    testWidgets('sign in again over the results, ${brightness.name}', (
      tester,
    ) async {
      final rig = await ServerGameRig.create();
      rig.account.finish = (_) => jsonReply({'message': 'Unauthorized'}, 401);
      await golden(tester, rig, 'server_results_sign_in_again', brightness, (
        tester,
      ) async {
        await rig.pressStart(tester);
        rig.account.env.refuseRefresh = true;
        rig.player.end();
        await rig.settle(tester);
      });
    });
  }
}
