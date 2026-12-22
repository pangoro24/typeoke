import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:typeoke_frontend/api/api_client.dart';
import 'package:typeoke_frontend/app/runtime_config.dart';
import 'package:typeoke_frontend/auth/auth_controller.dart';
import 'package:typeoke_frontend/scoring/models.dart';

import '../auth/auth_support.dart';

const apiBase = 'https://api.example.test';

const settingsJson = {'accent_insensitive': true, 'case_insensitive': false};

const songJson = {
  'videoId': 'abcdefghijk',
  'title': 'A song',
  'artist': 'An artist',
  'trackName': 'A track',
  'language': 'en',
  'durationSeconds': 200,
  'lineCount': 10,
  'scorableWordCount': 80,
};

const timelineJson = {
  'lines': [
    {
      'start_ms': 0,
      'end_ms': 1000,
      'text': 'hi there',
      'words': [
        {'text': 'hi', 'expected_ms': 100},
        {'text': 'there', 'expected_ms': 500},
      ],
    },
  ],
};

const resultJson = {
  'settings': settingsJson,
  'score': 1200,
  'accuracy_bp': 9000,
  'hit_rate_bp': 8000,
  'max_combo': 5,
  'rank': 'A',
  'seeked': false,
  'scorable_words': 2,
  'hit_words': 2,
  'max_base_score': 2000,
  'lines': [
    {
      'line': 0,
      'points': 1200,
      'bonus': 0,
      'words': [
        {
          'word': 0,
          'tier': 'GREAT',
          'accuracy': {'num': 1, 'den': 1},
          'points': 600,
        },
      ],
    },
  ],
};

PlayResult get samplePlayResult => resultFromJson(resultJson);

/// One request seen by the fake API.
class ApiCall {
  ApiCall(this.request);

  final http.Request request;

  Map<String, Object?> get body =>
      jsonDecode(request.body) as Map<String, Object?>;

  String get bearer => request.headers['Authorization']!;
}

/// The API under test: a scripted answer per call, plus a signed-in session.
class ApiEnv {
  ApiEnv._(this.service, this.clock, this.controller);

  static Future<ApiEnv> create({Map<ApiRoute, Duration>? timeouts}) async {
    var issued = 0;
    late final ApiEnv env;
    final clock = FakeClock(start);
    final service = FakeService((call) {
      final refresh = call.body['AuthFlow'] == 'REFRESH_TOKEN_AUTH';
      if (refresh && env.loseRefresh) throw http.ClientException('down');
      if (refresh && env.refuseRefresh) {
        return failure('NotAuthorizedException');
      }
      if (env.requireReset && call.target == 'InitiateAuth') {
        return failure('PasswordResetRequiredException');
      }
      return authResult(
        access: jwtWithExp(
          clock.now.add(const Duration(minutes: 5)),
          tag: 'tok${++issued}',
        ),
        refresh: refresh ? null : 'refresh-1',
      );
    });
    final controller = controllerFor(service, FakeRefreshTokenStorage(), clock);
    env = ApiEnv._(service, clock, controller);
    await controller.signIn('a@b.test', 'pw');
    env.client = ApiClient(
      config: const ServerConfig(
        apiBaseUrl: apiBase,
        cognitoClientId: clientId,
        region: 'us-east-2',
      ),
      auth: controller,
      httpClient: MockClient((request) async {
        final call = ApiCall(request);
        env.calls.add(call);
        return env.respond(call);
      }),
      timeouts: timeouts,
    );
    return env;
  }

  final FakeService service;
  final FakeClock clock;
  final AuthController controller;
  late final ApiClient client;
  final List<ApiCall> calls = [];

  /// When true the sign-in service refuses every refresh.
  bool refuseRefresh = false;

  /// When true every refresh gets no answer.
  bool loseRefresh = false;

  /// When true a password sign-in answers that a reset is required.
  bool requireReset = false;

  /// Decides the answer; tests replace it.
  Future<http.Response> Function(ApiCall call) respond = (_) async =>
      http.Response('{}', 200);

  void answerJson(Object body, [int status = 200]) =>
      respond = (_) async => http.Response(jsonEncode(body), status);

  int get refreshCalls => [
    for (final c in service.calls)
      if (c.body['AuthFlow'] == 'REFRESH_TOKEN_AUTH') c,
  ].length;
}
