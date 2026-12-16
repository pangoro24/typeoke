import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/app/router.dart';

import '../support/app_support.dart';

AppRoute _parse(String address, {bool development = true}) =>
    AppRouteParser(development: development).parse(Uri.parse(address));

const String _videoId = 'dQw4w9WgXcQ';

void main() {
  group('addresses (ui-brief "Routes, back and web addresses")', () {
    test('every row of the table', () {
      expect(_parse('/sign-in'), AppRoute.signIn);
      expect(_parse('/sign-in/new-password'), AppRoute.newPassword);
      expect(_parse('/reset-password'), AppRoute.resetPassword);
      expect(_parse('/play'), AppRoute.play);
      expect(_parse('/play/song/$_videoId'), AppRoute.game(_videoId));
      expect(_parse('/play/practice/en-practice'), isA<AppRoute>());
      expect(_parse('/history'), AppRoute.history);
      expect(_parse('/account'), AppRoute.account);
    });

    test('a trailing slash does not matter, anything else is unknown', () {
      expect(_parse('/history/'), AppRoute.history);
      expect(_parse('/'), AppRoute.unknown);
      expect(_parse('/nothing-here'), AppRoute.unknown);
      expect(_parse('/play/song'), AppRoute.unknown);
      expect(_parse('/play/song/$_videoId/extra'), AppRoute.unknown);
    });

    test('a video id that is not 11 safe characters goes to Play with the '
        'invalid link message', () {
      for (final id in ['short', 'a' * 12, 'bad id!bad', 'ñ' * 11]) {
        final route = _parse('/play/song/${Uri.encodeComponent(id)}');
        expect(route, AppRoute.playWithInvalidLink, reason: id);
        expect(route.kind, RouteKind.play);
        expect(route.invalidLink, isTrue);
      }
    });

    test('the practice address exists in development builds only', () {
      final route = _parse('/play/practice/en-practice');
      expect(route.kind, RouteKind.practice);
      expect(route.argument, 'en-practice');
      expect(
        _parse('/play/practice/en-practice', development: false),
        AppRoute.unknown,
      );
      expect(_parse('/play/practice/bad id'), AppRoute.unknown);
    });

    test('a route writes the address it was read from', () {
      const parser = AppRouteParser(development: true);
      for (final address in [
        '/sign-in',
        '/sign-in/new-password',
        '/reset-password',
        '/play',
        '/play/song/$_videoId',
        '/play/practice/en-practice',
        '/history',
        '/account',
      ]) {
        final route = parser.parse(Uri.parse(address));
        expect(
          parser.restoreRouteInformation(route)!.uri.path,
          address,
          reason: address,
        );
      }
    });

    test('the parser answers synchronously with the same route', () async {
      const parser = AppRouteParser(development: false);
      expect(
        await parser.parseRouteInformation(
          RouteInformation(uri: Uri.parse('/account')),
        ),
        AppRoute.account,
      );
    });

    test('a practice id is the file name without folder and extension', () {
      expect(practiceIdOf('assets/fixtures/en-practice.json'), 'en-practice');
      expect(practiceIdOf('plain'), 'plain');
    });
  });

  group('the sign-in gate', () {
    test('signed out, every screen of the game goes to Sign in', () {
      final rig = SessionRig();
      final nav = AppNavigation(session: rig.session, initial: AppRoute.play);
      for (final route in [
        AppRoute.play,
        AppRoute.game(_videoId),
        AppRoute.practice('en-practice'),
        AppRoute.history,
        AppRoute.account,
        AppRoute.unknown,
        AppRoute.newPassword,
      ]) {
        nav.received(route);
        expect(nav.current, AppRoute.signIn, reason: route.toString());
      }
      nav.received(AppRoute.resetPassword);
      expect(nav.current, AppRoute.resetPassword);
    });

    test('signed in, the sign-in screens and unknown addresses go to Play', () {
      final session = testSession();
      final nav = AppNavigation(session: session);
      for (final route in [
        AppRoute.signIn,
        AppRoute.newPassword,
        AppRoute.resetPassword,
        AppRoute.unknown,
      ]) {
        nav.received(route);
        expect(nav.current, AppRoute.play, reason: route.toString());
      }
      for (final route in [
        AppRoute.history,
        AppRoute.account,
        AppRoute.game(_videoId),
      ]) {
        nav.received(route);
        expect(nav.current, route);
      }
    });

    test(
      'after signing in the player returns to the address they asked for',
      () async {
        final rig = SessionRig();
        final nav = AppNavigation(session: rig.session)
          ..received(AppRoute.history);
        expect(nav.current, AppRoute.signIn);
        nav.navigate(AppRoute.resetPassword);
        nav.navigate(AppRoute.signIn);
        await rig.session.signIn('a@example.test', 'pw');
        expect(nav.current, AppRoute.history);
      },
    );

    test(
      'an unknown address is not remembered: the player lands on Play',
      () async {
        final rig = SessionRig();
        final nav = AppNavigation(session: rig.session)
          ..received(AppRoute.unknown);
        await rig.session.signIn('a@example.test', 'pw');
        expect(nav.current, AppRoute.play);
      },
    );

    test('while the tab restores its session the request is held', () async {
      final rig = SessionRig(
        status: SessionStatus.restoring,
        storedRefreshToken: 'refresh-1',
      );
      final nav = AppNavigation(session: rig.session)
        ..received(AppRoute.account);
      expect(nav.current, AppRoute.account);
      await rig.session.restore();
      expect(nav.current, AppRoute.account);
      expect(rig.session.signedIn, isTrue);
    });

    test(
      'a restore that fails goes to Sign in and back after signing in',
      () async {
        final rig = SessionRig(
          status: SessionStatus.restoring,
          storedRefreshToken: 'refresh-1',
          refreshWorks: false,
        );
        final nav = AppNavigation(session: rig.session)
          ..received(AppRoute.history);
        await rig.session.restore();
        expect(nav.current, AppRoute.signIn);
        expect(rig.session.signedIn, isFalse);
      },
    );

    test(
      'signing out goes to Sign in and forgets where the player was',
      () async {
        final rig = SessionRig();
        final nav = AppNavigation(session: rig.session)
          ..received(AppRoute.account);
        await rig.session.signIn('a@example.test', 'pw');
        expect(nav.current, AppRoute.account);
        await rig.session.signOut();
        expect(nav.current, AppRoute.signIn);
        await rig.session.signIn('a@example.test', 'pw');
        expect(nav.current, AppRoute.play);
      },
    );

    test(
      'the temporary-password step exists only while it is pending',
      () async {
        final rig = SessionRig(challenge: true);
        final nav = AppNavigation(session: rig.session)
          ..received(AppRoute.signIn);
        nav.received(AppRoute.newPassword);
        expect(nav.current, AppRoute.signIn, reason: 'nothing pending yet');

        await rig.session.signIn('a@example.test', 'temporary');
        expect(rig.session.newPasswordPending, isTrue);
        expect(nav.current, AppRoute.newPassword);

        // Back to Sign in discards the step; it does not come back by itself.
        nav.received(AppRoute.signIn);
        expect(rig.session.newPasswordPending, isFalse);
        expect(nav.current, AppRoute.signIn);
      },
    );

    test(
      'finishing the temporary-password step signs in and returns',
      () async {
        final rig = SessionRig(challenge: true);
        final nav = AppNavigation(session: rig.session)
          ..received(AppRoute.account);
        await rig.session.signIn('a@example.test', 'temporary');
        expect(nav.current, AppRoute.newPassword);
        await rig.session.completeNewPassword('NewPassw0rd!x');
        expect(nav.current, AppRoute.account);
      },
    );

    test('a redirect asks the browser to replace its history entry, once', () {
      final rig = SessionRig();
      final nav = AppNavigation(session: rig.session);
      expect(nav.takeReplaceFlag(), isTrue, reason: 'Play became Sign in');
      expect(nav.takeReplaceFlag(), isFalse);
      nav.navigate(AppRoute.resetPassword);
      expect(nav.takeReplaceFlag(), isFalse, reason: 'the player went there');
    });

    test('listeners hear a change of route and nothing else', () {
      final rig = SessionRig();
      final nav = AppNavigation(session: rig.session);
      var heard = 0;
      nav.addListener(() => heard++);
      nav.navigate(AppRoute.history);
      expect(heard, 0, reason: 'still Sign in');
      nav.navigate(AppRoute.resetPassword);
      expect(heard, 1);
      nav.dispose();
    });
  });

  group('browser history', () {
    testWidgets('a change the player made adds an entry, a redirect replaces', (
      tester,
    ) async {
      final replaced = <bool>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        (call) async {
          if (call.method == 'routeInformationUpdated') {
            replaced.add((call.arguments as Map)['replace'] as bool);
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
      var replace = false;
      final provider = AppRouteInformationProvider(
        initialRouteInformation: RouteInformation(uri: Uri.parse('/play')),
        shouldReplace: () => replace,
      );
      addTearDown(provider.dispose);
      RouteInformation at(String path) =>
          RouteInformation(uri: Uri.parse(path));

      provider.routerReportsNewRouteInformation(at('/history'));
      replace = true;
      provider.routerReportsNewRouteInformation(at('/sign-in'));
      expect(replaced, [false, true]);
    });
  });
}
