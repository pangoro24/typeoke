/// The sign-in service client: the public endpoint of Amazon Cognito over the
/// `X-Amz-Target` JSON protocol, with the public client id and no secret
/// (security design review 3.2, plan Round 1 Q1).
///
/// Passwords and tokens only travel in request and response bodies; this file
/// never logs or prints them, and error answers are reduced to an
/// [AuthOutcome] without their message text.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../app/runtime_config.dart';
import 'auth_errors.dart';

/// Tokens returned by a successful authentication.
class AuthTokens {
  const AuthTokens({
    required this.accessToken,
    required this.idToken,
    required this.expiresIn,
    this.refreshToken,
  });

  final String accessToken;
  final String idToken;

  /// Null on a refresh: the refresh token is not rotated.
  final String? refreshToken;

  /// Lifetime of the access token, as reported by the service.
  final Duration expiresIn;
}

/// The answer to a password sign-in.
sealed class SignInResponse {
  const SignInResponse();
}

/// The sign-in completed.
final class SignedIn extends SignInResponse {
  const SignedIn(this.tokens);

  final AuthTokens tokens;
}

/// The account has a temporary password; [session] continues the challenge.
final class NewPasswordRequired extends SignInResponse {
  const NewPasswordRequired({required this.session, required this.username});

  final String session;

  /// The user name the service wants in the challenge response.
  final String username;
}

/// A client for the seven calls of the sign-in service the app needs.
class CognitoClient {
  CognitoClient({
    required http.Client httpClient,
    required this.clientId,
    String region = requiredRegion,
    this.timeout = const Duration(seconds: 15),
  }) : _http = httpClient,
       _endpoint = Uri.https('cognito-idp.$region.amazonaws.com', '/');

  /// The public client id (no secret).
  final String clientId;

  /// Time limit of each call.
  final Duration timeout;

  final http.Client _http;
  final Uri _endpoint;

  static const String _targetPrefix = 'AWSCognitoIdentityProviderService.';

  /// `InitiateAuth` with `USER_PASSWORD_AUTH`.
  Future<SignInResponse> signIn(String email, String password) async {
    final body = await _call('InitiateAuth', AuthOperation.signIn, {
      'AuthFlow': 'USER_PASSWORD_AUTH',
      'ClientId': clientId,
      'AuthParameters': {'USERNAME': email, 'PASSWORD': password},
    });
    if (body['ChallengeName'] == 'NEW_PASSWORD_REQUIRED') {
      final session = body['Session'];
      if (session is! String || session.isEmpty) {
        throw const AuthException(AuthOutcome.serverError);
      }
      final parameters = body['ChallengeParameters'];
      final userId = parameters is Map ? parameters['USER_ID_FOR_SRP'] : null;
      return NewPasswordRequired(
        session: session,
        username: userId is String && userId.isNotEmpty ? userId : email,
      );
    }
    return SignedIn(_tokens(body));
  }

  /// `InitiateAuth` with `REFRESH_TOKEN_AUTH`.
  Future<AuthTokens> refresh(String refreshToken) async {
    final body = await _call('InitiateAuth', AuthOperation.refresh, {
      'AuthFlow': 'REFRESH_TOKEN_AUTH',
      'ClientId': clientId,
      'AuthParameters': {'REFRESH_TOKEN': refreshToken},
    });
    return _tokens(body);
  }

  /// `RespondToAuthChallenge` with `NEW_PASSWORD_REQUIRED`.
  Future<AuthTokens> respondNewPassword({
    required String session,
    required String username,
    required String newPassword,
  }) async {
    final body = await _call(
      'RespondToAuthChallenge',
      AuthOperation.newPasswordChallenge,
      {
        'ChallengeName': 'NEW_PASSWORD_REQUIRED',
        'ClientId': clientId,
        'Session': session,
        'ChallengeResponses': {
          'USERNAME': username,
          'NEW_PASSWORD': newPassword,
        },
      },
    );
    return _tokens(body);
  }

  /// `ForgotPassword`. Answers the same whether or not the email has an
  /// account (requirement 2.4): the answers that would tell are swallowed.
  Future<void> forgotPassword(String email) async {
    try {
      await _call('ForgotPassword', AuthOperation.forgotPassword, {
        'ClientId': clientId,
        'Username': email,
      });
    } on _ServiceError catch (error) {
      final hidden =
          error.name == 'UserNotFoundException' ||
          error.name == 'NotAuthorizedException';
      if (!hidden) throw AuthException(error.outcome);
    }
  }

  /// `ConfirmForgotPassword`.
  Future<void> confirmForgotPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    await _call('ConfirmForgotPassword', AuthOperation.confirmForgotPassword, {
      'ClientId': clientId,
      'Username': email,
      'ConfirmationCode': code,
      'Password': newPassword,
    });
  }

  /// `RevokeToken` for a refresh token.
  Future<void> revoke(String refreshToken) async {
    await _call('RevokeToken', AuthOperation.revoke, {
      'ClientId': clientId,
      'Token': refreshToken,
    });
  }

  AuthTokens _tokens(Map<String, Object?> body) {
    final result = body['AuthenticationResult'];
    if (result is! Map) throw const AuthException(AuthOutcome.serverError);
    final access = result['AccessToken'];
    final id = result['IdToken'];
    final refresh = result['RefreshToken'];
    final expiresIn = result['ExpiresIn'];
    if (access is! String || access.isEmpty || id is! String || id.isEmpty) {
      throw const AuthException(AuthOutcome.serverError);
    }
    return AuthTokens(
      accessToken: access,
      idToken: id,
      refreshToken: refresh is String && refresh.isNotEmpty ? refresh : null,
      expiresIn: Duration(seconds: expiresIn is int ? expiresIn : 300),
    );
  }

  Future<Map<String, Object?>> _call(
    String action,
    AuthOperation operation,
    Map<String, Object?> payload,
  ) async {
    final http.Response response;
    try {
      response = await _http
          .post(
            _endpoint,
            headers: {
              'Content-Type': 'application/x-amz-json-1.1',
              'X-Amz-Target': '$_targetPrefix$action',
            },
            body: jsonEncode(payload),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AuthException(AuthOutcome.unreachable);
    } on http.ClientException {
      throw const AuthException(AuthOutcome.unreachable);
    }

    final decoded = _decode(response);
    if (response.statusCode == 200) {
      return decoded ?? const <String, Object?>{};
    }
    final name = _exceptionName(decoded?['__type']);
    final message = decoded?['message'] ?? decoded?['Message'];
    final outcome = response.statusCode >= 500 && name == null
        ? AuthOutcome.serverError
        : mapAuthError(
            operation,
            name: name,
            message: message is String ? message : null,
            status: response.statusCode,
          );
    throw _ServiceError(name, outcome);
  }

  Map<String, Object?>? _decode(http.Response response) {
    if (response.bodyBytes.isEmpty) return null;
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      return value is Map<String, Object?> ? value : null;
    } on FormatException {
      return null;
    }
  }

  /// `com.amazonaws.cognito#NotAuthorizedException:text` -> the bare name.
  String? _exceptionName(Object? type) {
    if (type is! String || type.isEmpty) return null;
    final afterNamespace = type.split('#').last;
    final name = afterNamespace.split(':').first;
    return name.isEmpty ? null : name;
  }
}

/// An error answer of the service; callers see it as an [AuthException].
class _ServiceError extends AuthException {
  const _ServiceError(this.name, AuthOutcome outcome) : super(outcome);

  final String? name;
}
