/// The client of the seven routes of `docs/openapi.yaml`.
///
/// Every call goes through `AuthController.run`, so it carries the bearer
/// access token and gets one refresh and one retry on a 401. Nothing here logs
/// or prints a body, a token, lyric text or typed text; error answers are
/// reduced to an [ApiException] without their message text.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../app/runtime_config.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_errors.dart';
import '../scoring/models.dart';
import 'api_errors.dart';
import 'api_models.dart';

/// The routes, with the time the app waits for each answer.
///
/// Each limit is a little above the integration timeout of the route in
/// `template.yaml` (resolve and the two session routes 28 s, account and
/// plays and vouchers 18 s, delete 20 s), so the gateway answers first.
enum ApiRoute {
  resolveSong(Duration(seconds: 30)),
  startSession(Duration(seconds: 30)),
  finishSession(Duration(seconds: 30)),
  getAccount(Duration(seconds: 20)),
  listPlays(Duration(seconds: 20)),
  redeemVoucher(Duration(seconds: 20)),
  deleteAccount(Duration(seconds: 22));

  const ApiRoute(this.timeout);

  final Duration timeout;
}

final RegExp _sessionIdPattern = RegExp(r'^[A-Za-z0-9-]{1,64}$');

/// Calls the Typeoke API as the signed-in player.
class ApiClient {
  ApiClient({
    required ServerConfig config,
    required this.auth,
    required http.Client httpClient,
    Map<ApiRoute, Duration>? timeouts,
  }) : _base = config.apiBaseUrl,
       _http = httpClient,
       _timeouts = timeouts ?? {for (final r in ApiRoute.values) r: r.timeout};

  /// The session that provides the access token.
  final AuthController auth;

  final String _base;
  final http.Client _http;
  final Map<ApiRoute, Duration> _timeouts;

  /// `POST /v1/songs/resolve`.
  Future<SongSummary> resolveSong(String url) => _call(
    ApiRoute.resolveSong,
    'POST',
    '/v1/songs/resolve',
    body: {'url': url},
    parse: SongSummary.fromJson,
  );

  /// `POST /v1/sessions`: counts one play.
  Future<SessionStarted> startSession({
    required String videoId,
    required PlaySettings settings,
  }) => _call(
    ApiRoute.startSession,
    'POST',
    '/v1/sessions',
    body: {'videoId': videoId, 'settings': playSettingsToJson(settings)},
    parse: SessionStarted.fromJson,
  );

  /// `POST /v1/sessions/{sessionId}/finish`; the server result is returned.
  Future<PlayResult> finishSession({
    required String sessionId,
    required List<Event> events,
    required PlayResult clientResult,
  }) {
    if (!_sessionIdPattern.hasMatch(sessionId)) {
      throw ArgumentError.value(sessionId, 'sessionId', 'not a session id');
    }
    return _call(
      ApiRoute.finishSession,
      'POST',
      '/v1/sessions/$sessionId/finish',
      body: {
        'events': eventLogToJson(events),
        'clientResult': resultToJson(clientResult),
      },
      parse: resultFromJson,
    );
  }

  /// `GET /v1/me`.
  Future<Account> getAccount() =>
      _call(ApiRoute.getAccount, 'GET', '/v1/me', parse: Account.fromJson);

  /// `GET /v1/me/plays`; [next] is the token of the previous page.
  Future<PlayHistoryPage> listPlays({String? next}) => _call(
    ApiRoute.listPlays,
    'GET',
    '/v1/me/plays',
    query: next == null ? null : {'next': next},
    parse: PlayHistoryPage.fromJson,
  );

  /// `POST /v1/me/vouchers`. [confirmSwitch] answers the switch plan dialog.
  Future<VoucherRedeemed> redeemVoucher({
    required String code,
    bool confirmSwitch = false,
  }) => _call(
    ApiRoute.redeemVoucher,
    'POST',
    '/v1/me/vouchers',
    body: {'code': code, if (confirmSwitch) 'confirmSwitch': true},
    parse: VoucherRedeemed.fromJson,
  );

  /// `DELETE /v1/me`. The caller then ends the session with
  /// `AuthController.onAccountDeleted`.
  Future<void> deleteAccount() =>
      _call(ApiRoute.deleteAccount, 'DELETE', '/v1/me', parse: (_) {});

  Future<T> _call<T>(
    ApiRoute route,
    String method,
    String path, {
    required T Function(Object? json) parse,
    Object? body,
    Map<String, String>? query,
  }) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: query);
    final http.Response response;
    var unanswered = false;
    try {
      // `run` sends the request again after one refresh on a 401, and also
      // after a network error or timeout that happens once the access token
      // has expired. In that second case a POST that counts something (start
      // session, voucher, resolve) could be processed twice if the first copy
      // reached the server. This is practically unreachable: the token is
      // refreshed 60 s before it expires and the longest timeout is 30 s.
      response = await auth.run((token) async {
        try {
          return await _send(route, method, uri, token, body);
        } on http.ClientException {
          unanswered = true;
          rethrow;
        } on TimeoutException {
          unanswered = true;
          rethrow;
        }
      });
    } on SignInAgainException catch (error) {
      // The replay repeats the whole call, parsing included, so the caller
      // gets the typed result after the user signs in again.
      throw SignInAgainException(
        replay: () =>
            _call(route, method, path, parse: parse, body: body, query: query),
        sessionKept: error.sessionKept,
        unanswered: unanswered,
      );
    } on http.ClientException {
      throw const ApiException(ApiErrorCode.unreachable);
    } on TimeoutException {
      throw const ApiException(ApiErrorCode.unreachable);
    }
    if (response.statusCode == 200) {
      try {
        return parse(_decode(response));
      } on FormatException {
        throw ApiException(ApiErrorCode.serverError, status: 200);
      }
    }
    throw _errorOf(response);
  }

  /// One attempt. A 401 becomes [UnauthorizedResponse] for the refresh path of
  /// the auth controller; a gateway 429 is an ordinary error answer.
  Future<http.Response> _send(
    ApiRoute route,
    String method,
    Uri uri,
    String token,
    Object? body,
  ) async {
    final headers = {
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
    };
    final encoded = body == null ? null : jsonEncode(body);
    final Future<http.Response> pending = switch (method) {
      'GET' => _http.get(uri, headers: headers),
      'DELETE' => _http.delete(uri, headers: headers),
      _ => _http.post(uri, headers: headers, body: encoded),
    };
    final response = await pending.timeout(_timeouts[route] ?? route.timeout);
    if (response.statusCode == 401) throw const UnauthorizedResponse();
    return response;
  }

  Object? _decode(http.Response response) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      return null;
    }
  }

  ApiException _errorOf(http.Response response) {
    final status = response.statusCode;
    final decoded = _decode(response);
    final map = decoded is Map<String, Object?> ? decoded : null;
    final code = ApiErrorCode.fromWire(map?['code']);
    if (code == null) {
      // A gateway 429 has no {code, message} body; any unknown answer is the
      // generic server error.
      return ApiException(
        status == 429 ? ApiErrorCode.rateLimited : ApiErrorCode.serverError,
        status: status,
      );
    }
    switch (code) {
      case ApiErrorCode.voucherConfirmationRequired:
        try {
          return ApiException(
            code,
            status: status,
            confirmation: VoucherConfirmation.fromJson(map),
          );
        } on FormatException {
          return ApiException(ApiErrorCode.serverError, status: status);
        }
      case ApiErrorCode.playRejected:
        return ApiException(
          code,
          status: status,
          reason: PlayRejectedReason.fromWire(map?['reason']),
        );
      default:
        return ApiException(code, status: status);
    }
  }
}
