import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:typeoke_frontend/auth/auth_controller.dart';
import 'package:typeoke_frontend/auth/cognito_client.dart';
import 'package:typeoke_frontend/auth/token_store.dart';

const clientId = 'abc123DEF456';

/// A refresh token storage that records what was written.
class FakeRefreshTokenStorage implements RefreshTokenStorage {
  String? value;
  final List<String> writes = [];
  int clears = 0;

  @override
  String? read() => value;

  @override
  void write(String token) {
    value = token;
    writes.add(token);
  }

  @override
  void clear() {
    value = null;
    clears++;
  }
}

/// A storage the browser refuses to write to.
class RefusingStorage extends FakeRefreshTokenStorage {
  @override
  void write(String token) {
    writes.add(token);
  }
}

/// A clock the test moves by hand.
class FakeClock {
  FakeClock(this.now);

  DateTime now;

  DateTime call() => now;

  void advance(Duration by) => now = now.add(by);
}

final DateTime start = DateTime.utc(2026, 12, 13, 10);

/// A JWT-shaped string whose payload carries `exp`.
String jwtWithExp(DateTime exp, {String tag = 'a'}) {
  String part(Map<String, Object?> map) =>
      base64Url.encode(utf8.encode(jsonEncode(map))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'exp': exp.millisecondsSinceEpoch ~/ 1000, 'tag': tag})}.sig';
}

/// One recorded request to the sign-in service.
class Call {
  Call(this.target, this.body);

  final String target;
  final Map<String, Object?> body;
}

/// A scripted sign-in service: [respond] decides the answer to each call.
class FakeService {
  FakeService(this.respond);

  final http.Response Function(Call call) respond;
  final List<Call> calls = [];

  /// Runs before each answer; a test can hold a call back here.
  Future<void> Function(Call call)? beforeAnswer;

  MockClient get client => MockClient((request) async {
    expectHeaders(request);
    final call = Call(
      request.headers['X-Amz-Target']!.split('.').last,
      jsonDecode(request.body) as Map<String, Object?>,
    );
    calls.add(call);
    await beforeAnswer?.call(call);
    return respond(call);
  });

  void expectHeaders(http.Request request) {
    if (request.url.toString() !=
            'https://cognito-idp.us-east-2.amazonaws.com/' ||
        request.method != 'POST' ||
        request.headers['Content-Type'] != 'application/x-amz-json-1.1') {
      throw StateError('unexpected request');
    }
  }

  List<String> get targets => [for (final c in calls) c.target];
}

http.Response json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/x-amz-json-1.1'},
);

http.Response authResult({
  required String access,
  String id = 'id-token',
  String? refresh = 'refresh-1',
  int expiresIn = 300,
}) => json({
  'AuthenticationResult': {
    'AccessToken': access,
    'IdToken': id,
    'RefreshToken': ?refresh,
    'ExpiresIn': expiresIn,
  },
});

http.Response failure(
  String type, [
  String message = 'text',
  int status = 400,
]) => json({'__type': type, 'message': message}, status);

CognitoClient clientFor(FakeService service) =>
    CognitoClient(httpClient: service.client, clientId: clientId);

AuthController controllerFor(
  FakeService service,
  FakeRefreshTokenStorage storage,
  FakeClock clock,
) => AuthController(
  client: clientFor(service),
  store: TokenStore(storage),
  clock: clock.call,
);
