import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/ui/app.dart';
import 'package:typeoke_frontend/ui/play_screen.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/dev/simulated_scenarios.dart';
import 'package:typeoke_frontend/dev/simulated_server.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/l10n/app_localizations.dart';
import 'package:typeoke_frontend/ui/account_screen.dart';
import 'package:typeoke_frontend/ui/app_frame.dart';
import 'package:typeoke_frontend/ui/app_shell.dart';
import 'package:typeoke_frontend/ui/device_notice.dart';
import 'package:typeoke_frontend/ui/history_screen.dart';
import 'package:typeoke_frontend/ui/new_password_screen.dart';
import 'package:typeoke_frontend/ui/reset_password_screen.dart';
import 'package:typeoke_frontend/ui/sign_in_screen.dart';

import '../auth/auth_support.dart';
import '../support/app_support.dart';
import '../support/fake_visibility.dart';
import '../support/song_fixtures.dart';

const String _videoId = 'dQw4w9WgXcQ';
const String _invalidLinkMessage =
    'This is not a YouTube video link. Paste a link like https://youtu.be/…';

Future<void> _pump(
  WidgetTester tester, {
  String route = '/play',
  Size size = const Size(1280, 800),
  AppSession? session,
  bool development = true,
  SimulatedServer? simulated,
  AppSettings? settings,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.defaultRouteNameTestValue = route;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
  await tester.pumpWidget(
    testApp(
      settings: settings ?? AppSettings(),
      fixtures: Future.value(mixedFixtures),
      createPlayer: simulatedPlayers(),
      visibility: FakeVisibility(),
      session: session,
      development: development,
      simulatedServer: simulated,
    ),
  );
  await tester.pumpAndSettle();
}

/// The browser delivers an address (Back, Forward, a typed address).
Future<void> _deliver(WidgetTester tester, String location) async {
  final message = const JSONMethodCodec().encodeMethodCall(
    MethodCall('pushRouteInformation', {'location': location}),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    message,
    (_) {},
  );
  await tester.pumpAndSettle();
}

/// Collects the browser tab titles the app sets.
List<String> _captureTitles(WidgetTester tester) {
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

SimulatedServer _simulatedServer() =>
    SimulatedServer(songs: const [], clock: () => start);

final Finder _play = find.byKey(PlayScreen.screenKey);
final Finder _history = find.byKey(HistoryScreen.screenKey);
final Finder _account = find.byKey(AccountScreen.screenKey);
final Finder _song = find.byKey(songPageKey);
final Finder _signIn = find.byKey(SignInScreen.screenKey);
final Finder _newPassword = find.byKey(NewPasswordScreen.screenKey);
final Finder _reset = find.byKey(ResetPasswordScreen.screenKey);

Finder _menuItem(String name) =>
    find.descendant(of: find.byType(NavigationRail), matching: find.text(name));

void main() {
  group('signed in: every address of the table', () {
    testWidgets('Play, History and Account show with the menu', (tester) async {
      await _pump(tester);
      expect(_play, findsOneWidget);
      expect(find.byType(NavigationRail), findsOneWidget);

      await _deliver(tester, '/history');
      expect(_history, findsOneWidget);

      await _deliver(tester, '/account');
      expect(_account, findsOneWidget);
    });

    for (final (address, shows) in [
      ('/history', _history),
      ('/account', _account),
      ('/play', _play),
    ]) {
      testWidgets('reloading $address shows the same screen', (tester) async {
        await _pump(tester, route: address);
        expect(shows, findsOneWidget);
      });
    }

    for (final address in [
      '/sign-in',
      '/sign-in/new-password',
      '/reset-password',
      '/nothing-here',
      '/',
    ]) {
      testWidgets('$address goes to Play', (tester) async {
        await _pump(tester, route: address);
        expect(_play, findsOneWidget);
        expect(_signIn, findsNothing);
      });
    }

    testWidgets('a song address opens the game on top of Play, no menu', (
      tester,
    ) async {
      await _pump(tester, route: '/play/song/$_videoId');
      expect(_song, findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
    });

    testWidgets('an invalid video id goes to Play with the INVALID_URL '
        'message', (tester) async {
      await _pump(tester, route: '/play/song/short');
      expect(_play, findsOneWidget);
      expect(_song, findsNothing);
      expect(find.text(_invalidLinkMessage), findsOneWidget);
    });

    testWidgets('the message is in Spanish when the language is Spanish', (
      tester,
    ) async {
      final settings = AppSettings()..language = AppLanguage.es;
      await _pump(tester, route: '/play/song/short', settings: settings);
      expect(
        find.text(
          'Este no es un enlace a un video de YouTube. '
          'Pega un enlace como https://youtu.be/…',
        ),
        findsOneWidget,
      );
      expect(_menuItem('Jugar'), findsOneWidget);
      expect(_menuItem('Historial'), findsOneWidget);
      expect(_menuItem('Cuenta'), findsOneWidget);
    });

    testWidgets('the practice address opens a practice song', (tester) async {
      await _pump(tester, route: '/play/practice/en-practice');
      expect(find.text('Typing Practice Walk - English'), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
    });

    testWidgets('an unknown practice song goes back to Play', (tester) async {
      await _pump(tester, route: '/play/practice/nothing');
      expect(_play, findsOneWidget);
    });

    testWidgets('the practice address does not exist in a release build', (
      tester,
    ) async {
      await _pump(
        tester,
        route: '/play/practice/en-practice',
        development: false,
      );
      expect(_play, findsOneWidget);
      expect(find.text('Typing Practice Walk'), findsNothing);
      expect(find.text('Typing Practice Walk - English'), findsNothing);
    });
  });

  group('signed out: no game content and no menu (14.1, 14.3)', () {
    const out = SessionStatus.signedOut;

    for (final address in [
      '/play',
      '/play/song/$_videoId',
      '/play/practice/en-practice',
      '/history',
      '/account',
      '/nothing-here',
      '/sign-in/new-password',
    ]) {
      testWidgets('$address goes to Sign in', (tester) async {
        await _pump(
          tester,
          route: address,
          session: testSession(status: out),
        );
        expect(_signIn, findsOneWidget);
        expect(find.byType(NavigationRail), findsNothing);
        expect(find.byType(NavigationBar), findsNothing);
        expect(_play, findsNothing);
        expect(_history, findsNothing);
        expect(_account, findsNothing);
        expect(_song, findsNothing);
        expect(find.text('Typing Practice Walk'), findsNothing);
      });
    }

    testWidgets('Sign in and Reset password show; the app bar keeps Language '
        'and Reduce motion', (tester) async {
      await _pump(
        tester,
        route: '/sign-in',
        session: testSession(status: out),
      );
      expect(_signIn, findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Reduce motion'), findsOneWidget);

      await _deliver(tester, '/reset-password');
      expect(_reset, findsOneWidget);
    });

    testWidgets('after signing in the player returns to the address they '
        'asked for', (tester) async {
      final rig = SessionRig();
      await _pump(tester, route: '/history', session: rig.session);
      expect(_signIn, findsOneWidget);

      await rig.session.signIn('a@example.test', 'pw');
      await tester.pumpAndSettle();
      expect(_history, findsOneWidget);
      expect(_signIn, findsNothing);
    });

    testWidgets('signing out shows Sign in and removes the menu', (
      tester,
    ) async {
      final rig = SessionRig();
      await _pump(tester, session: rig.session);
      await rig.session.signIn('a@example.test', 'pw');
      await tester.pumpAndSettle();
      expect(_play, findsOneWidget);

      await rig.session.signOut();
      await tester.pumpAndSettle();
      expect(_signIn, findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
    });

    testWidgets('the temporary-password step opens after the challenge and '
        'Back discards it', (tester) async {
      final rig = SessionRig(challenge: true);
      await _pump(tester, route: '/sign-in', session: rig.session);
      await rig.session.signIn('a@example.test', 'temporary');
      await tester.pumpAndSettle();
      expect(_newPassword, findsOneWidget);

      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(_newPassword, findsNothing);
      expect(_signIn, findsOneWidget);
      expect(rig.session.newPasswordPending, isFalse);
    });

    testWidgets('Reset password has Sign in below it: Back returns', (
      tester,
    ) async {
      await _pump(
        tester,
        route: '/reset-password',
        session: testSession(status: out),
      );
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(_signIn, findsOneWidget);
    });

    testWidgets('a reloaded tab with a stored session continues signed in', (
      tester,
    ) async {
      final rig = SessionRig(
        status: SessionStatus.restoring,
        storedRefreshToken: 'refresh-1',
      );
      await _pump(tester, route: '/account', session: rig.session);
      expect(_account, findsOneWidget);
      expect(rig.service.targets, ['InitiateAuth']);
    });

    testWidgets('a reloaded tab whose session is refused shows Sign in', (
      tester,
    ) async {
      final rig = SessionRig(
        status: SessionStatus.restoring,
        storedRefreshToken: 'refresh-1',
        refreshWorks: false,
      );
      await _pump(tester, route: '/account', session: rig.session);
      expect(_signIn, findsOneWidget);
    });

    testWidgets('while the session is checked only a loading line shows', (
      tester,
    ) async {
      final rig = SessionRig(status: SessionStatus.restoring);
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        testApp(
          settings: AppSettings(),
          fixtures: Future.value(mixedFixtures),
          createPlayer: simulatedPlayers(),
          visibility: FakeVisibility(),
          session: rig.session,
        ),
      );
      // No stored token: the check ends at once without a request.
      await tester.pumpAndSettle();
      expect(_signIn, findsOneWidget);
      expect(rig.service.calls, isEmpty);
    });
  });

  group('back', () {
    testWidgets('the system Back button of History and Account goes to '
        'Play, and Play leaves the app', (tester) async {
      await _pump(tester, route: '/account');
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(_play, findsOneWidget);

      await tester.tap(_menuItem('History'));
      await tester.pumpAndSettle();
      expect(_history, findsOneWidget);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(_play, findsOneWidget);

      expect(await tester.binding.handlePopRoute(), isFalse);
    });

    testWidgets('Back from the game goes to Play', (tester) async {
      await _pump(tester, route: '/play/song/$_videoId');
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(_song, findsNothing);
      expect(_play, findsOneWidget);
    });

    testWidgets('the browser Back button delivers the earlier address', (
      tester,
    ) async {
      await _pump(tester);
      await tester.tap(_menuItem('Account'));
      await tester.pumpAndSettle();
      expect(_account, findsOneWidget);

      await _deliver(tester, '/play');
      expect(_play, findsOneWidget);
      await _deliver(tester, '/account');
      expect(_account, findsOneWidget);
    });
  });

  group('browser history entries', () {
    testWidgets('a menu switch adds an entry, a redirect replaces it', (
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
      final rig = SessionRig();
      await _pump(tester, session: rig.session);
      await rig.session.signIn('a@example.test', 'pw');
      await tester.pumpAndSettle();

      replaced.clear();
      await tester.tap(_menuItem('History'));
      await tester.pumpAndSettle();
      expect(replaced, [false]);

      replaced.clear();
      await rig.session.signOut();
      await tester.pumpAndSettle();
      expect(_signIn, findsOneWidget);
      expect(replaced, [true]);
    });
  });

  group('the adaptive menu', () {
    testWidgets('at 840 px and wider it is a side menu with names beside the '
        'icons', (tester) async {
      await _pump(tester, size: const Size(840, 800));
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.extended, isTrue);
      expect(find.byType(NavigationBar), findsNothing);
      expect(_menuItem('Play'), findsOneWidget);
      expect(_menuItem('History'), findsOneWidget);
      expect(_menuItem('Account'), findsOneWidget);
    });

    testWidgets('from 600 to 839 px it is a rail with names', (tester) async {
      await _pump(tester, size: const Size(839, 800));
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.extended, isFalse);
      expect(rail.labelType, NavigationRailLabelType.all);
      expect(find.byType(NavigationBar), findsNothing);
      expect(_menuItem('History'), findsOneWidget);
      expect(find.text('Español'), findsOneWidget);
    });

    testWidgets('under 600 px it is a bottom bar with names', (tester) async {
      await _pump(tester, size: const Size(599, 800));
      expect(find.byType(NavigationRail), findsNothing);
      final bar = find.byType(NavigationBar);
      expect(bar, findsOneWidget);
      for (final name in ['Play', 'History', 'Account']) {
        expect(
          find.descendant(of: bar, matching: find.text(name)),
          findsOneWidget,
        );
      }
      expect(find.text('Español'), findsOneWidget);
      expect(find.text('Reduce motion'), findsOneWidget);

      await tester.tap(
        find.descendant(of: bar, matching: find.text('History')),
      );
      await tester.pumpAndSettle();
      expect(_history, findsOneWidget);
    });

    testWidgets('choosing a destination opens its screen', (tester) async {
      await _pump(tester);
      await tester.tap(_menuItem('History'));
      await tester.pumpAndSettle();
      expect(_history, findsOneWidget);
      await tester.tap(_menuItem('Account'));
      await tester.pumpAndSettle();
      expect(_account, findsOneWidget);
      await tester.tap(_menuItem('Play'));
      await tester.pumpAndSettle();
      expect(_play, findsOneWidget);
    });

    testWidgets('the app bar shows the screen title, Language and Reduce '
        'motion', (tester) async {
      await _pump(tester, route: '/history');
      final title = find.descendant(
        of: find.byType(AppBar),
        matching: find.text('History'),
      );
      expect(title, findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Español'), findsOneWidget);
      expect(find.text('Reduce motion'), findsOneWidget);
    });
  });

  group('destinations keep their state', () {
    testWidgets('a destination is built on first use and then kept', (
      tester,
    ) async {
      final built = <Destination>[];
      var selected = Destination.play;
      late StateSetter update;
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return AppShell(
                destination: selected,
                onSelect: (_) {},
                settings: AppSettings(),
                pointer: const FinePointer(),
                builder: (context, destination) =>
                    _Probe(destination, built.add),
              );
            },
          ),
        ),
      );
      expect(built, [Destination.play]);

      update(() => selected = Destination.history);
      await tester.pump();
      update(() => selected = Destination.play);
      await tester.pump();
      update(() => selected = Destination.history);
      await tester.pump();
      expect(built, [Destination.play, Destination.history]);
    });

    testWidgets('the scroll position of a destination survives a switch', (
      tester,
    ) async {
      var selected = Destination.play;
      late StateSetter update;
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return AppShell(
                destination: selected,
                onSelect: (_) {},
                settings: AppSettings(),
                pointer: const FinePointer(),
                builder: (context, destination) =>
                    destination == Destination.play
                    ? ListView(
                        controller: controller,
                        children: [
                          for (var i = 0; i < 80; i++)
                            SizedBox(height: 60, child: Text('row $i')),
                        ],
                      )
                    : const SizedBox.expand(),
              );
            },
          ),
        ),
      );
      controller.jumpTo(600);
      await tester.pump();
      update(() => selected = Destination.account);
      await tester.pump();
      update(() => selected = Destination.play);
      await tester.pump();
      expect(controller.offset, 600);
    });
  });

  group('browser tab titles', () {
    testWidgets('one title per screen, "<name> - Typeoke"', (tester) async {
      final titles = _captureTitles(tester);
      await _pump(tester, route: '/history');
      expect(titles.last, 'History - Typeoke');

      await _deliver(tester, '/account');
      expect(titles.last, 'Account - Typeoke');
      await _deliver(tester, '/play');
      expect(titles.last, 'Play - Typeoke');
    });

    testWidgets('the sign-in screens have their own titles', (tester) async {
      final titles = _captureTitles(tester);
      final session = testSession(status: SessionStatus.signedOut);
      await _pump(tester, route: '/sign-in', session: session);
      expect(titles.last, 'Sign in - Typeoke');
      await _deliver(tester, '/reset-password');
      expect(titles.last, 'Reset password - Typeoke');
    });

    testWidgets('the new-password step has its title', (tester) async {
      final titles = _captureTitles(tester);
      final rig = SessionRig(challenge: true);
      await _pump(tester, route: '/sign-in', session: rig.session);
      await rig.session.signIn('a@example.test', 'temporary');
      await tester.pumpAndSettle();
      expect(titles.last, 'Choose your password - Typeoke');
    });

    testWidgets('the title follows the language', (tester) async {
      final titles = _captureTitles(tester);
      final settings = AppSettings();
      await _pump(tester, route: '/history', settings: settings);
      settings.language = AppLanguage.es;
      await tester.pumpAndSettle();
      expect(titles.last, 'Historial - Typeoke');
    });

    testWidgets('Back from the new-password step restores the Sign in title', (
      tester,
    ) async {
      final titles = _captureTitles(tester);
      final rig = SessionRig(challenge: true);
      await _pump(tester, route: '/sign-in', session: rig.session);
      await rig.session.signIn('a@example.test', 'temporary');
      await tester.pumpAndSettle();
      expect(titles.last, 'Choose your password - Typeoke');
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(titles.last, 'Sign in - Typeoke');
    });

    testWidgets('Back from Reset password restores the Sign in title', (
      tester,
    ) async {
      final titles = _captureTitles(tester);
      final session = testSession(status: SessionStatus.signedOut);
      await _pump(tester, route: '/sign-in', session: session);
      await _deliver(tester, '/reset-password');
      expect(titles.last, 'Reset password - Typeoke');
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(titles.last, 'Sign in - Typeoke');
    });

    testWidgets('a practice game keeps the page title of Play for its close', (
      tester,
    ) async {
      final titles = _captureTitles(tester);
      await _pump(tester, route: '/play/practice/en-practice');
      expect(titles.last, 'Typing Practice Walk - Typeoke');
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(titles.last, 'Play - Typeoke');
    });

    testWidgets('a release build has no prefix', (tester) async {
      final titles = _captureTitles(tester);
      await _pump(tester, development: false);
      expect(titles.where((t) => t.contains('Simulated')), isEmpty);
    });
  });

  group('development builds: the simulated server', () {
    testWidgets('the chip, its scenarios and the title prefix show with the '
        'server', (tester) async {
      final titles = _captureTitles(tester);
      final server = _simulatedServer();
      await _pump(tester, simulated: server);
      expect(find.text('Simulated server'), findsOneWidget);
      expect(find.byIcon(Icons.science), findsOneWidget);
      expect(titles.last, '[Simulated] Play - Typeoke');

      await tester.tap(find.text('Simulated server'));
      await tester.pumpAndSettle();
      expect(find.text('Free plan, plays left'), findsOneWidget);
      expect(find.text('Account deletion fails once'), findsOneWidget);
      await tester.tap(find.text('Pro plan, 30 days left'));
      await tester.pumpAndSettle();
      expect(server.scenario, SimulatedScenario.pro30Days);
    });

    testWidgets('the chip is on the sign-in screens too', (tester) async {
      await _pump(
        tester,
        route: '/sign-in',
        session: testSession(status: SessionStatus.signedOut),
        simulated: _simulatedServer(),
      );
      expect(find.text('Simulated server'), findsOneWidget);
    });

    testWidgets('the chip is in the game header, and its title has the '
        'prefix', (tester) async {
      final titles = _captureTitles(tester);
      await _pump(
        tester,
        route: '/play/practice/en-practice',
        simulated: _simulatedServer(),
      );
      expect(find.text('Simulated server'), findsOneWidget);
      expect(titles.last, '[Simulated] Typing Practice Walk - Typeoke');
    });

    testWidgets('the scenario labels are in Spanish too', (tester) async {
      final settings = AppSettings()..language = AppLanguage.es;
      await _pump(tester, simulated: _simulatedServer(), settings: settings);
      await tester.tap(find.text('Servidor simulado'));
      await tester.pumpAndSettle();
      expect(find.text('Plan Pro, quedan 30 días'), findsOneWidget);
    });

    testWidgets('a release build (no server) shows no chip and no practice '
        'songs', (tester) async {
      await _pump(tester, development: false);
      expect(find.text('Simulated server'), findsNothing);
      expect(find.byIcon(Icons.science), findsNothing);
      expect(find.text('Typing Practice Walk'), findsNothing);
      expect(find.text('Practice songs'), findsNothing);
    });

    test(
      'the simulated server is created only behind if (developmentBuild)',
      () {
        const markers = [
          'SimulatedServer(',
          'SimulatedServer.new',
          'simulatedEmail',
          'simulated.player@example.com',
          'simulatedServerMarker',
          'simulatedResetCode',
          'simulatedExpiredResetCode',
          "'123456'",
          "'000000'",
        ];
        final offenders = <String>[];
        for (final entity in Directory('lib').listSync(recursive: true)) {
          if (entity is! File || !entity.path.endsWith('.dart')) continue;
          final path = entity.path.replaceAll(r'\', '/');
          if (path.startsWith('lib/dev/') || path.startsWith('lib/l10n/')) {
            continue;
          }
          final text = entity.readAsStringSync();
          for (final marker in markers) {
            for (final at in _occurrences(text, marker)) {
              final allowed =
                  path == 'lib/main.dart' &&
                  marker == 'SimulatedServer(' &&
                  _insideDevelopmentBranch(text, at);
              if (!allowed) offenders.add('$path uses $marker');
            }
          }
        }
        expect(offenders, isEmpty);
      },
    );
  });
}

Iterable<int> _occurrences(String text, String marker) sync* {
  var at = text.indexOf(marker);
  while (at >= 0) {
    yield at;
    at = text.indexOf(marker, at + marker.length);
  }
}

/// True when [position] is inside the block of the `if (developmentBuild && ...)`
/// statement of `main.dart`.
bool _insideDevelopmentBranch(String text, int position) {
  const opener = 'if (developmentBuild && config is';
  final start = text.indexOf(opener);
  if (start < 0 || start > position) return false;
  var depth = 0;
  for (var i = text.indexOf('{', start); i < text.length; i++) {
    if (text[i] == '{') depth++;
    if (text[i] == '}') depth--;
    if (depth == 0) return position < i;
  }
  return false;
}

/// Records when a destination is first built.
class _Probe extends StatefulWidget {
  const _Probe(this.destination, this.onBuilt);

  final Destination destination;
  final void Function(Destination destination) onBuilt;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.onBuilt(widget.destination);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
