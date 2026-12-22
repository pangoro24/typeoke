@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/app_settings.dart';

import '../support/account_support.dart';
import '../support/golden.dart';
import '../support/history_support.dart';
import '../support/play_support.dart';

const Size _wide = Size(1280, 800);
const Size _narrow = Size(412, 915);

void _route(WidgetTester tester) {
  tester.platformDispatcher.defaultRouteNameTestValue = '/history';
  addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
}

void main() {
  setUpAll(loadAppFonts);

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    for (final (label, size) in [('1280', _wide), ('412', _narrow)]) {
      testWidgets('history, list, $label, $theme', (tester) async {
        _route(tester);
        final rig = await AccountRig.create();
        rig.plays = () => jsonReply(historyBody(variedPlays(), next: 'two'));
        await expectScreenGolden(
          tester,
          name: 'history_list_$label',
          size: size,
          brightness: brightness,
          app: playApp(
            rig,
            settings: size == _narrow
                ? (AppSettings()..dismissDeviceNotice())
                : null,
          ),
        );
      });
    }

    testWidgets('history, empty, $theme', (tester) async {
      _route(tester);
      final rig = await AccountRig.create();
      await expectScreenGolden(
        tester,
        name: 'history_empty',
        size: _wide,
        brightness: brightness,
        app: playApp(rig),
      );
    });

    testWidgets('history, error, $theme', (tester) async {
      _route(tester);
      final rig = await AccountRig.create();
      rig.plays = () => errorReply('INTERNAL_ERROR', 500);
      await expectScreenGolden(
        tester,
        name: 'history_error',
        size: _wide,
        brightness: brightness,
        app: playApp(rig),
      );
    });
  }
}
