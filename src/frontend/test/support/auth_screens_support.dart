import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/api/api_client.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/auth/auth_controller.dart';
import 'package:typeoke_frontend/auth/token_store.dart';
import 'package:typeoke_frontend/dev/simulated_server.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/ui/device_notice.dart';

import '../auth/auth_support.dart';
import 'app_support.dart';
import 'fake_visibility.dart';
import 'song_fixtures.dart';

/// A signed-out session whose sign-in service answers with [handler], which a
/// test replaces to script the outcome of each request.
class AuthRig {
  AuthRig({
    SessionStatus status = SessionStatus.signedOut,
    String? storedRefreshToken,
  }) : storage = FakeRefreshTokenStorage()..value = storedRefreshToken {
    service = FakeService((call) => handler(call));
    session = AppSession(
      auth: AuthController(
        client: clientFor(service),
        store: TokenStore(storage),
        clock: () => start,
      ),
      initialStatus: status,
    );
  }

  final FakeRefreshTokenStorage storage;
  late final FakeService service;
  late final AppSession session;

  /// Answers every request; the default is an empty success.
  http.Response Function(Call call) handler = (_) => json(<String, Object?>{});

  /// The answers of a sign-in that works.
  void signInWorks() => handler = (call) => authResult(access: 'access-1');

  /// Every request fails with the Cognito exception [type].
  void failsWith(String type, [String message = 'text']) =>
      handler = (call) => failure(type, message);

  /// The first sign-in answers the temporary-password challenge.
  void challenge() => handler = (call) {
    if (call.target == 'InitiateAuth') {
      return json({
        'ChallengeName': 'NEW_PASSWORD_REQUIRED',
        'Session': 'sess-1',
        'ChallengeParameters': {'USER_ID_FOR_SRP': 'uuid-1'},
      });
    }
    return authResult(access: 'access-2');
  };
}

/// Pumps the whole app at [route], signed out by default, and settles it.
Future<void> pumpAuthApp(
  WidgetTester tester, {
  required AppSession session,
  String route = '/sign-in',
  Size size = const Size(1280, 800),
  AppSettings? settings,
  SimulatedServer? simulatedServer,
  ApiClient? api,
  Clock clock = DateTime.now,
  DateTime Function(DateTime utc)? toLocal,
  PrimaryPointer pointer = const FinePointer(),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.defaultRouteNameTestValue = route;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    testApp(
      settings: settings ?? AppSettings(),
      fixtures: Future.value(mixedFixtures),
      createPlayer: simulatedPlayers(),
      visibility: FakeVisibility(),
      session: session,
      api: api,
      clock: clock,
      toLocal: toLocal,
      pointer: pointer,
      simulatedServer: simulatedServer,
    ),
  );
  await tester.pumpAndSettle();
}

/// The text field with the label [label].
Finder fieldLabelled(String label) => find.widgetWithText(TextField, label);

/// Types [text] in the field with the label [label].
Future<void> typeIn(WidgetTester tester, String label, String text) =>
    tester.enterText(fieldLabelled(label), text);

/// The text of the field with the label [label].
String textOf(WidgetTester tester, String label) =>
    tester.widget<TextField>(fieldLabelled(label)).controller!.text;
