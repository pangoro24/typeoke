/// Builds the app for a runtime configuration (tasks 7.1, 7.5, 7.7).
///
/// A configuration error gives the plain error screen and no sign-in
/// controller, so nothing can make a request. A real configuration signs in
/// through Cognito over [httpClient]; the simulated configuration (development
/// builds only) does the same over the simulated server, which `main` creates
/// only behind `if (developmentBuild)`.
library;

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../auth/auth_controller.dart';
import '../auth/cognito_client.dart';
import '../auth/token_store.dart';
import '../dev/simulated_server.dart';
import '../fixtures/fixture_loader.dart';
import '../game/app_settings.dart';
import '../game/recording_export.dart';
import '../game/visibility.dart';
import '../ui/app.dart';
import '../ui/device_notice.dart';
import '../ui/game_screen.dart';
import 'app_session.dart';
import 'build_flags.dart';
import 'runtime_config.dart';

/// The app for [config].
///
/// [httpClient] carries the sign-in calls (the simulated server in a
/// development build without values, a real client otherwise);
/// [simulatedServer] is that server, given only in a development build, and
/// adds the chip and the title prefix.
Widget buildTypeokeApp({
  required RuntimeConfig config,
  required AppSettings settings,
  required Future<List<FixtureOutcome>> fixtures,
  required PlayerFactory createPlayer,
  required PageVisibility visibility,
  required RefreshTokenStorage tokenStorage,
  required http.Client httpClient,
  SimulatedServer? simulatedServer,
  Clock clock = DateTime.now,
  int Function()? nowMs,
  RecordingSaver? recordingSaver,
  PrimaryPointer pointer = const FinePointer(),
  bool development = developmentBuild,
}) {
  final ServerConfig server;
  switch (config) {
    case ConfigurationErrorConfig():
      return ConfigurationErrorApp(settings: settings);
    case ServerConfig():
      server = config;
    case SimulatedServerConfig():
      final simulated = simulatedServer;
      if (simulated == null) return ConfigurationErrorApp(settings: settings);
      server = ServerConfig(
        apiBaseUrl: simulated.apiBaseUrl,
        cognitoClientId: simulated.clientId,
        region: requiredRegion,
      );
  }
  final auth = AuthController(
    client: CognitoClient(
      httpClient: httpClient,
      clientId: server.cognitoClientId,
      region: server.region,
    ),
    store: TokenStore(tokenStorage),
    clock: clock,
  );
  return TypeokeApp(
    settings: settings,
    fixtures: fixtures,
    createPlayer: createPlayer,
    visibility: visibility,
    session: AppSession(auth: auth),
    api: ApiClient(config: server, auth: auth, httpClient: httpClient),
    clock: clock,
    nowMs: nowMs,
    recordingSaver: recordingSaver,
    pointer: pointer,
    development: development,
    simulatedServer: simulatedServer,
  );
}
