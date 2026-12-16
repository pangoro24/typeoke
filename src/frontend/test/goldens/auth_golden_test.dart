@Tags(['golden'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/app_settings.dart';

import '../support/app_support.dart';
import '../support/auth_screens_support.dart';
import '../support/fake_visibility.dart';
import '../support/golden.dart';
import '../support/song_fixtures.dart';

const Size _wide = Size(1280, 800);
const Size _narrow = Size(412, 915);

void _route(WidgetTester tester, String route) {
  tester.platformDispatcher.defaultRouteNameTestValue = route;
  addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
}

Widget _app(AuthRig rig) => testApp(
  settings: AppSettings(),
  fixtures: Future.value(mixedFixtures),
  createPlayer: simulatedPlayers(),
  visibility: FakeVisibility(),
  session: rig.session,
  development: false,
);

void main() {
  setUpAll(loadAppFonts);

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    for (final (label, size) in [('1280', _wide), ('412', _narrow)]) {
      testWidgets('sign in, empty, $label, $theme', (tester) async {
        _route(tester, '/sign-in');
        await expectScreenGolden(
          tester,
          name: 'sign_in_empty_$label',
          size: size,
          brightness: brightness,
          app: _app(AuthRig()),
        );
      });
    }

    testWidgets('sign in, wrong email or password, $theme', (tester) async {
      _route(tester, '/sign-in');
      final rig = AuthRig()..failsWith('NotAuthorizedException');
      await expectScreenGolden(
        tester,
        name: 'sign_in_wrong_credentials',
        size: _wide,
        brightness: brightness,
        app: _app(rig),
        prepare: (tester) async {
          await typeIn(tester, 'Email', 'player@example.test');
          await typeIn(tester, 'Password', 'not-the-password');
          await tester.tap(find.byType(FilledButton));
        },
      );
    });

    testWidgets('sign in, account deleted banner, $theme', (tester) async {
      _route(tester, '/sign-in');
      final rig = AuthRig()..signInWorks();
      await expectScreenGolden(
        tester,
        name: 'sign_in_account_deleted',
        size: _wide,
        brightness: brightness,
        app: _app(rig),
        prepare: (tester) async {
          await rig.session.signIn('player@example.test', 'pw');
          await tester.pumpAndSettle();
          await rig.session.accountDeleted();
        },
      );
    });

    testWidgets('choose your password, too weak, $theme', (tester) async {
      _route(tester, '/sign-in');
      final rig = AuthRig()..challenge();
      await expectScreenGolden(
        tester,
        name: 'new_password_too_weak',
        size: _wide,
        brightness: brightness,
        app: _app(rig),
        prepare: (tester) async {
          await rig.session.signIn('player@example.test', 'temporary');
          await tester.pumpAndSettle();
          await typeIn(tester, 'New password', 'short');
          await typeIn(tester, 'Confirm password', 'short');
          await tester.tap(find.byType(FilledButton));
        },
      );
    });

    testWidgets('reset password, step 2, code sent, $theme', (tester) async {
      _route(tester, '/reset-password');
      final rig = AuthRig();
      await expectScreenGolden(
        tester,
        name: 'reset_password_code_sent',
        size: _wide,
        brightness: brightness,
        app: _app(rig),
        prepare: (tester) async {
          await typeIn(tester, 'Email', 'player@example.test');
          await tester.tap(find.byType(FilledButton));
        },
      );
    });
  }
}
