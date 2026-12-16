@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/app_settings.dart';

import '../auth/auth_support.dart';
import '../support/account_support.dart';
import '../support/app_support.dart';
import '../support/fake_visibility.dart';
import '../support/golden.dart';
import '../support/song_fixtures.dart';

const Size _wide = Size(1280, 800);
const Size _narrow = Size(412, 915);

Widget _app(AccountRig rig, {AppSettings? settings}) => testApp(
  settings: settings ?? AppSettings(),
  fixtures: Future.value(mixedFixtures),
  createPlayer: simulatedPlayers(),
  visibility: FakeVisibility(),
  session: rig.session,
  api: rig.env.client,
  clock: () => start,
  // A fixed zone, so the image is the same wherever it is generated.
  toLocal: (utc) => utc.toUtc(),
  development: false,
);

/// The settings of a player on a narrow window who pressed "Continue anyway".
AppSettings _narrowSettings() => AppSettings()..dismissDeviceNotice();

void _route(WidgetTester tester) {
  tester.platformDispatcher.defaultRouteNameTestValue = '/account';
  addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
}

Future<AccountRig> _proRig() async {
  final rig = await AccountRig.create();
  rig.account = () => jsonReply(
    accountBody(plan: 'pro', expiresAt: planEnd, used: 4, allowance: 10),
  );
  return rig;
}

void main() {
  setUpAll(loadAppFonts);

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    for (final (label, size) in [('1280', _wide), ('412', _narrow)]) {
      testWidgets('account, free plan summary, $label, $theme', (tester) async {
        _route(tester);
        final rig = await AccountRig.create();
        await expectScreenGolden(
          tester,
          name: 'account_free_$label',
          size: size,
          brightness: brightness,
          app: _app(rig, settings: size == _narrow ? _narrowSettings() : null),
        );
      });
    }

    testWidgets('account, invalid voucher code, $theme', (tester) async {
      _route(tester);
      final rig = await AccountRig.create();
      rig.voucher = (_) => errorReply('VOUCHER_INVALID', 400);
      await expectScreenGolden(
        tester,
        name: 'account_voucher_invalid',
        size: _wide,
        brightness: brightness,
        app: _app(rig),
        prepare: (tester) async {
          await tester.enterText(
            find.widgetWithText(TextField, 'Code'),
            'MAX-0000-0000',
          );
          await tester.tap(find.widgetWithText(FilledButton, 'Redeem code'));
        },
      );
    });

    testWidgets('account, switch plan dialog, $theme', (tester) async {
      _route(tester);
      final rig = await _proRig();
      rig.voucher = (_) => jsonReply(confirmationBody(), 409);
      await expectScreenGolden(
        tester,
        name: 'account_switch_plan',
        size: _wide,
        brightness: brightness,
        app: _app(rig),
        prepare: (tester) async {
          await tester.enterText(
            find.widgetWithText(TextField, 'Code'),
            'MAX-0000-0000',
          );
          await tester.tap(find.widgetWithText(FilledButton, 'Redeem code'));
        },
      );
    });

    testWidgets('account, delete dialog with a wrong word, $theme', (
      tester,
    ) async {
      _route(tester);
      final rig = await AccountRig.create();
      await expectScreenGolden(
        tester,
        name: 'account_delete_wrong_word',
        size: _wide,
        brightness: brightness,
        app: _app(rig),
        prepare: (tester) async {
          await tester.tap(
            find.widgetWithText(OutlinedButton, 'Delete account…'),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.widgetWithText(TextField, 'Type DELETE to confirm'),
            'delet',
          );
          await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
        },
      );
    });
  }

  testWidgets('account, free plan summary, 412 at text scale 2.0, light', (
    tester,
  ) async {
    _route(tester);
    final rig = await AccountRig.create();
    await expectScreenGolden(
      tester,
      name: 'account_free_412_text2',
      size: _narrow,
      brightness: Brightness.light,
      textScale: 2,
      app: _app(rig, settings: _narrowSettings()),
    );
  });
}
