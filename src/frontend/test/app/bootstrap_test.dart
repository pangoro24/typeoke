import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/ui/play_screen.dart';
import 'package:typeoke_frontend/app/bootstrap.dart';
import 'package:typeoke_frontend/app/runtime_config.dart';
import 'package:typeoke_frontend/dev/simulated_server.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/ui/sign_in_screen.dart';

import '../auth/auth_support.dart';
import '../support/fake_visibility.dart';
import '../support/song_fixtures.dart';

const ServerConfig _server = ServerConfig(
  apiBaseUrl: 'https://api.example.test',
  cognitoClientId: 'abc123DEF456',
  region: 'us-east-1',
);

class _Requests {
  final List<Uri> urls = [];

  late final MockClient client = MockClient((request) async {
    urls.add(request.url);
    return http.Response('{}', 200);
  });
}

Widget _build(
  RuntimeConfig config,
  _Requests requests, {
  FakeRefreshTokenStorage? storage,
  SimulatedServer? simulated,
  AppSettings? settings,
}) => buildTypeokeApp(
  config: config,
  settings: settings ?? AppSettings(),
  fixtures: Future.value(mixedFixtures),
  createPlayer: simulatedPlayers(),
  visibility: FakeVisibility(),
  tokenStorage: storage ?? FakeRefreshTokenStorage(),
  httpClient: requests.client,
  simulatedServer: simulated,
  development: false,
);

Future<void> _pump(WidgetTester tester, Widget app) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
}

void main() {
  group('a configuration error (release build)', () {
    const broken = ConfigurationErrorConfig(['TYPEOKE_API_URL is missing']);

    testWidgets('shows the plain error screen and makes no request', (
      tester,
    ) async {
      final requests = _Requests();
      // Even a stored session must not be used: nothing can reach the network.
      final storage = FakeRefreshTokenStorage()..value = 'refresh-1';
      await _pump(tester, _build(broken, requests, storage: storage));

      expect(find.text('This build is not configured'), findsOneWidget);
      expect(find.textContaining('TYPEOKE_API_URL'), findsOneWidget);
      expect(find.byKey(SignInScreen.screenKey), findsNothing);
      expect(find.byKey(PlayScreen.screenKey), findsNothing);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
      expect(requests.urls, isEmpty);
      expect(storage.value, 'refresh-1');
    });

    testWidgets('is written in the chosen language', (tester) async {
      final settings = AppSettings()..language = AppLanguage.es;
      await _pump(tester, _build(broken, _Requests(), settings: settings));
      expect(find.text('Esta versión no está configurada'), findsOneWidget);
    });

    testWidgets('the simulated configuration without a server is an error '
        'too', (tester) async {
      final requests = _Requests();
      await _pump(tester, _build(const SimulatedServerConfig(), requests));
      expect(find.text('This build is not configured'), findsOneWidget);
      expect(requests.urls, isEmpty);
    });
  });

  group('a real configuration', () {
    testWidgets('without a stored session it shows Sign in and sends '
        'nothing', (tester) async {
      final requests = _Requests();
      await _pump(tester, _build(_server, requests));
      expect(find.byKey(SignInScreen.screenKey), findsOneWidget);
      expect(requests.urls, isEmpty);
    });

    testWidgets('with a stored session it asks the sign-in service once', (
      tester,
    ) async {
      final requests = _Requests();
      final storage = FakeRefreshTokenStorage()..value = 'refresh-1';
      await _pump(tester, _build(_server, requests, storage: storage));
      expect(requests.urls, [
        Uri.parse('https://cognito-idp.us-east-1.amazonaws.com/'),
      ]);
      // The empty answer is not a session: the player signs in again.
      expect(find.byKey(SignInScreen.screenKey), findsOneWidget);
    });
  });

  group('the API client', () {
    testWidgets('a real configuration sends account calls to the API base URL '
        'with the access token', (tester) async {
      final urls = <Uri>[];
      final bearers = <String?>[];
      final client = MockClient((request) async {
        urls.add(request.url);
        if (request.url.host.startsWith('cognito-idp.')) {
          return authResult(access: 'access-9');
        }
        bearers.add(request.headers['Authorization']);
        return http.Response(
          jsonEncode({
            'plan': 'free',
            'expiresAt': null,
            'plays': {'used': 1, 'allowance': 3, 'left': 2},
            'resolutions': {'left': 7, 'limit': 10},
            'nextResetAt': '2026-12-14T00:00:00Z',
          }),
          200,
        );
      });
      final storage = FakeRefreshTokenStorage()..value = 'refresh-1';
      tester.platformDispatcher.defaultRouteNameTestValue = '/account';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      await _pump(
        tester,
        buildTypeokeApp(
          config: _server,
          settings: AppSettings(),
          fixtures: Future.value(mixedFixtures),
          createPlayer: simulatedPlayers(),
          visibility: FakeVisibility(),
          tokenStorage: storage,
          httpClient: client,
          development: false,
        ),
      );
      expect(find.text('Plays: 1 of 3 used, 2 left'), findsOneWidget);
      expect(urls.last, Uri.parse('https://api.example.test/v1/me'));
      expect(bearers, ['Bearer access-9']);
    });

    testWidgets('the simulated server answers the account too', (tester) async {
      final server = SimulatedServer(songs: const [], clock: () => start);
      final storage = FakeRefreshTokenStorage();
      final app = buildTypeokeApp(
        config: const SimulatedServerConfig(),
        settings: AppSettings(),
        fixtures: Future.value(mixedFixtures),
        createPlayer: simulatedPlayers(),
        visibility: FakeVisibility(),
        tokenStorage: storage,
        httpClient: server,
        simulatedServer: server,
        development: false,
      );
      tester.platformDispatcher.defaultRouteNameTestValue = '/account';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      await _pump(tester, app);
      await tester.enterText(
        find.widgetWithText(TextField, 'Email'),
        server.exampleEmail,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Password'),
        'any-password',
      );
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(find.text('Plays: 1 of 3 used, 2 left'), findsOneWidget);
    });
  });

  group('the simulated configuration (development builds)', () {
    testWidgets('uses the simulated server for sign-in and shows its chip', (
      tester,
    ) async {
      final requests = _Requests();
      final server = SimulatedServer(songs: const [], clock: () => start);
      await _pump(
        tester,
        _build(const SimulatedServerConfig(), requests, simulated: server),
      );
      expect(find.byKey(SignInScreen.screenKey), findsOneWidget);
      expect(find.text('Simulated server'), findsOneWidget);
      expect(requests.urls, isEmpty);
    });
  });
}
