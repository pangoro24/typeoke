@Tags(['golden'])
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../support/account_support.dart';
import '../support/golden.dart';
import '../support/server_game_support.dart';

/// The game of a song with a server session (ui-brief goldens 12 to 15).
void main() {
  setUpAll(loadAppFonts);

  Future<void> golden(
    WidgetTester tester,
    ServerGameRig rig,
    String name,
    Brightness brightness, [
    Future<void> Function(WidgetTester tester)? prepare,
  ]) {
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
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets('ready with the plays left line, ${brightness.name}', (
      tester,
    ) async {
      final rig = await ServerGameRig.create();
      await golden(tester, rig, 'server_game_ready', brightness);
    });

    testWidgets('start refused with the daily limit, ${brightness.name}', (
      tester,
    ) async {
      final rig = await ServerGameRig.create();
      rig.account.startSession = (_) {
        rig.account.account = () => jsonReply(accountBody(used: 3));
        return errorReply('DAILY_LIMIT', 429);
      };
      await golden(
        tester,
        rig,
        'server_game_daily_limit',
        brightness,
        rig.pressStart,
      );
    });

    testWidgets('waiting for the lyrics, ${brightness.name}', (tester) async {
      final rig = await ServerGameRig.create();
      final answer = Completer<http.Response>();
      rig.account.startSession = (_) => answer.future;
      await golden(
        tester,
        rig,
        'server_game_waiting',
        brightness,
        rig.pressVideoPlay,
      );
      answer.complete(jsonReply(startedBody()));
    });

    testWidgets('leave song dialog, ${brightness.name}', (tester) async {
      final rig = await ServerGameRig.create();
      await golden(tester, rig, 'server_game_leave_dialog', brightness, (
        tester,
      ) async {
        await rig.pressStart(tester);
        await rig.run(tester, 1000);
        await tester.tap(find.text('Back to songs'));
        await rig.settle(tester);
      });
    });
  }
}
