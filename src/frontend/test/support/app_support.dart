import 'package:http/testing.dart';
import 'package:typeoke_frontend/api/api_client.dart';
import 'package:typeoke_frontend/api/api_errors.dart';
import 'package:typeoke_frontend/api/api_models.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/app/runtime_config.dart';
import 'package:typeoke_frontend/auth/auth_controller.dart';
import 'package:typeoke_frontend/auth/cognito_client.dart';
import 'package:typeoke_frontend/auth/token_store.dart';
import 'package:typeoke_frontend/dev/simulated_server.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/game/visibility.dart';
import 'package:typeoke_frontend/ui/app.dart';
import 'package:typeoke_frontend/ui/device_notice.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';

import '../auth/auth_support.dart';

/// A session in the given state whose sign-in service is never reached: any
/// request fails the test.
AppSession testSession({
  SessionStatus status = SessionStatus.signedIn,
  FakeRefreshTokenStorage? storage,
}) => AppSession(
  auth: AuthController(
    client: CognitoClient(
      httpClient: MockClient((_) => throw StateError('unexpected request')),
      clientId: clientId,
    ),
    store: TokenStore(storage ?? FakeRefreshTokenStorage()),
    clock: () => start,
  ),
  initialStatus: status,
);

/// An API client that never reaches a server: the account summary fails as if
/// the network were down and the history is empty. The default of [testApp] for
/// tests that do not look at either.
class OfflineApi extends ApiClient {
  OfflineApi(AuthController auth)
    : super(
        config: const ServerConfig(
          apiBaseUrl: 'https://api.example.test',
          cognitoClientId: clientId,
          region: 'us-east-2',
        ),
        auth: auth,
        httpClient: MockClient((_) => throw StateError('unexpected request')),
      );

  @override
  Future<Account> getAccount() =>
      Future.error(const ApiException(ApiErrorCode.unreachable));

  @override
  Future<SongSummary> resolveSong(String url) =>
      Future.error(const ApiException(ApiErrorCode.unreachable));

  @override
  Future<PlayHistoryPage> listPlays({String? next}) =>
      Future.value(const PlayHistoryPage(entries: [], lifetimeTotal: 0));
}

/// The app for widget tests: signed in, as a development build (practice songs
/// listed), unless a test says otherwise.
TypeokeApp testApp({
  required AppSettings settings,
  required Future<List<FixtureOutcome>> fixtures,
  required PlayerFactory createPlayer,
  required PageVisibility visibility,
  int Function()? nowMs,
  PrimaryPointer pointer = const FinePointer(),
  AppSession? session,
  ApiClient? api,
  Clock clock = DateTime.now,
  DateTime Function(DateTime utc)? toLocal,
  bool development = true,
  SimulatedServer? simulatedServer,
}) {
  final signedIn = session ?? testSession();
  return TypeokeApp(
    settings: settings,
    fixtures: fixtures,
    createPlayer: createPlayer,
    visibility: visibility,
    nowMs: nowMs,
    pointer: pointer,
    session: signedIn,
    api: api ?? OfflineApi(signedIn.auth),
    clock: clock,
    toLocal: toLocal,
    development: development,
    simulatedServer: simulatedServer,
  );
}

/// A session whose sign-in service is scripted: [challenge] answers the first
/// sign-in with the temporary-password challenge, [refreshWorks] says whether a
/// stored refresh token is accepted.
class SessionRig {
  SessionRig({
    this.challenge = false,
    this.refreshWorks = true,
    String? storedRefreshToken,
    SessionStatus status = SessionStatus.signedOut,
  }) : storage = FakeRefreshTokenStorage()..value = storedRefreshToken {
    service = FakeService((call) {
      switch (call.target) {
        case 'InitiateAuth':
          if (call.body['AuthFlow'] == 'REFRESH_TOKEN_AUTH') {
            return refreshWorks
                ? authResult(access: 'access-2', refresh: null)
                : failure('NotAuthorizedException');
          }
          return challenge
              ? json({
                  'ChallengeName': 'NEW_PASSWORD_REQUIRED',
                  'Session': 'sess-1',
                  'ChallengeParameters': {'USER_ID_FOR_SRP': 'uuid-1'},
                })
              : authResult(access: 'access-1');
        case 'RespondToAuthChallenge':
          return authResult(access: 'access-3');
        default:
          return json(<String, Object?>{});
      }
    });
    session = AppSession(
      auth: AuthController(
        client: clientFor(service),
        store: TokenStore(storage),
        clock: () => start,
      ),
      initialStatus: status,
    );
  }

  final bool challenge;
  final bool refreshWorks;
  final FakeRefreshTokenStorage storage;
  late final FakeService service;
  late final AppSession session;
}
