import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:typeoke_frontend/auth/auth_errors.dart';
import 'package:typeoke_frontend/auth/cognito_client.dart';

import 'auth_support.dart';

Future<AuthOutcome> _outcomeOf(Future<Object?> call) async {
  try {
    await call;
  } on AuthException catch (error) {
    return error.outcome;
  }
  throw StateError('no error');
}

void main() {
  group('request bodies and targets', () {
    test('password sign-in', () async {
      final service = FakeService((_) => authResult(access: 'a'));
      final response = await clientFor(service).signIn('a@b.test', 'pw');
      expect(response, isA<SignedIn>());
      final call = service.calls.single;
      expect(call.target, 'InitiateAuth');
      expect(call.body, {
        'AuthFlow': 'USER_PASSWORD_AUTH',
        'ClientId': clientId,
        'AuthParameters': {'USERNAME': 'a@b.test', 'PASSWORD': 'pw'},
      });
    });

    test('refresh', () async {
      final service = FakeService(
        (_) => authResult(access: 'a', refresh: null),
      );
      final tokens = await clientFor(service).refresh('r1');
      expect(tokens.refreshToken, isNull);
      expect(service.calls.single.target, 'InitiateAuth');
      expect(service.calls.single.body, {
        'AuthFlow': 'REFRESH_TOKEN_AUTH',
        'ClientId': clientId,
        'AuthParameters': {'REFRESH_TOKEN': 'r1'},
      });
    });

    test('new password challenge', () async {
      final service = FakeService((_) => authResult(access: 'a'));
      await clientFor(service)
          .respondNewPassword(session: 's', username: 'u', newPassword: 'np');
      expect(service.calls.single.target, 'RespondToAuthChallenge');
      expect(service.calls.single.body, {
        'ChallengeName': 'NEW_PASSWORD_REQUIRED',
        'ClientId': clientId,
        'Session': 's',
        'ChallengeResponses': {'USERNAME': 'u', 'NEW_PASSWORD': 'np'},
      });
    });

    test('forgot password, confirm and revoke', () async {
      final service = FakeService((_) => json({}));
      final client = clientFor(service);
      await client.forgotPassword('a@b.test');
      await client.confirmForgotPassword(
        email: 'a@b.test',
        code: '123456',
        newPassword: 'np',
      );
      await client.revoke('r1');
      expect(service.targets, [
        'ForgotPassword',
        'ConfirmForgotPassword',
        'RevokeToken',
      ]);
      expect(service.calls[0].body, {
        'ClientId': clientId,
        'Username': 'a@b.test',
      });
      expect(service.calls[1].body, {
        'ClientId': clientId,
        'Username': 'a@b.test',
        'ConfirmationCode': '123456',
        'Password': 'np',
      });
      expect(service.calls[2].body, {'ClientId': clientId, 'Token': 'r1'});
    });

    test('the challenge answer uses the user id the service reports', () async {
      final service = FakeService(
        (_) => json({
          'ChallengeName': 'NEW_PASSWORD_REQUIRED',
          'Session': 'sess',
          'ChallengeParameters': {'USER_ID_FOR_SRP': 'uuid-1'},
        }),
      );
      final response = await clientFor(
        service,
      ).signIn('a@b.test', 'pw') as NewPasswordRequired;
      expect(response.session, 'sess');
      expect(response.username, 'uuid-1');
    });

    test('a challenge without a session is a server error', () async {
      final service = FakeService(
        (_) => json({'ChallengeName': 'NEW_PASSWORD_REQUIRED'}),
      );
      expect(
        await _outcomeOf(clientFor(service).signIn('a', 'b')),
        AuthOutcome.serverError,
      );
    });

    test('a success without tokens is a server error', () async {
      final service = FakeService((_) => json({'Other': 1}));
      expect(
        await _outcomeOf(clientFor(service).signIn('a', 'b')),
        AuthOutcome.serverError,
      );
    });
  });

  group('error answers', () {
    final cases = <(AuthOperation, String, String, AuthOutcome)>[
      (
        AuthOperation.signIn,
        'NotAuthorizedException',
        'Incorrect username or password.',
        AuthOutcome.wrongCredentials,
      ),
      (
        AuthOperation.signIn,
        'NotAuthorizedException',
        '',
        AuthOutcome.wrongCredentials,
      ),
      (
        AuthOperation.signIn,
        'NotAuthorizedException',
        'Password attempts exceeded',
        AuthOutcome.tooManyAttempts,
      ),
      (
        AuthOperation.signIn,
        'NotAuthorizedException',
        'Temporary password has expired and must be reset by an administrator.',
        AuthOutcome.temporaryPasswordExpired,
      ),
      (
        AuthOperation.signIn,
        'UserNotFoundException',
        '',
        AuthOutcome.wrongCredentials,
      ),
      (
        AuthOperation.refresh,
        'UserNotFoundException',
        '',
        AuthOutcome.wrongCredentials,
      ),
      (
        AuthOperation.signIn,
        'PasswordResetRequiredException',
        '',
        AuthOutcome.passwordResetRequired,
      ),
      (
        AuthOperation.signIn,
        'TooManyRequestsException',
        '',
        AuthOutcome.tooManyAttempts,
      ),
      (
        AuthOperation.signIn,
        'LimitExceededException',
        '',
        AuthOutcome.tooManyAttempts,
      ),
      (
        AuthOperation.signIn,
        'InternalErrorException',
        '',
        AuthOutcome.serverError,
      ),
      (
        AuthOperation.newPasswordChallenge,
        'NotAuthorizedException',
        'Invalid session for the user.',
        AuthOutcome.stepTookTooLong,
      ),
      (
        AuthOperation.newPasswordChallenge,
        'InvalidPasswordException',
        '',
        AuthOutcome.passwordPolicy,
      ),
      (
        AuthOperation.newPasswordChallenge,
        'TooManyRequestsException',
        '',
        AuthOutcome.tooManyAttempts,
      ),
      (
        AuthOperation.confirmForgotPassword,
        'CodeMismatchException',
        '',
        AuthOutcome.wrongResetCode,
      ),
      (
        AuthOperation.confirmForgotPassword,
        'ExpiredCodeException',
        '',
        AuthOutcome.resetCodeExpired,
      ),
      (
        AuthOperation.confirmForgotPassword,
        'InvalidPasswordException',
        '',
        AuthOutcome.passwordPolicy,
      ),
      (
        AuthOperation.confirmForgotPassword,
        'TooManyFailedAttemptsException',
        '',
        AuthOutcome.tooManyAttempts,
      ),
      (
        AuthOperation.confirmForgotPassword,
        'LimitExceededException',
        '',
        AuthOutcome.tooManyAttempts,
      ),
      (
        AuthOperation.confirmForgotPassword,
        'UserNotFoundException',
        '',
        AuthOutcome.wrongResetCode,
      ),
      (
        AuthOperation.confirmForgotPassword,
        'NotAuthorizedException',
        'Password attempts exceeded',
        AuthOutcome.tooManyAttempts,
      ),
      (
        AuthOperation.confirmForgotPassword,
        'NotAuthorizedException',
        'other',
        AuthOutcome.serverError,
      ),
      (
        AuthOperation.forgotPassword,
        'LimitExceededException',
        '',
        AuthOutcome.tooManyAttempts,
      ),
      (
        AuthOperation.forgotPassword,
        'InvalidParameterException',
        '',
        AuthOutcome.serverError,
      ),
      (
        AuthOperation.refresh,
        'NotAuthorizedException',
        '',
        AuthOutcome.wrongCredentials,
      ),
      (
        AuthOperation.revoke,
        'UnsupportedTokenTypeException',
        '',
        AuthOutcome.serverError,
      ),
      (
        AuthOperation.forgotPassword,
        'CodeMismatchException',
        '',
        AuthOutcome.serverError,
      ),
      (
        AuthOperation.forgotPassword,
        'ExpiredCodeException',
        '',
        AuthOutcome.serverError,
      ),
      (
        AuthOperation.forgotPassword,
        'PasswordResetRequiredException',
        '',
        AuthOutcome.serverError,
      ),
      (
        AuthOperation.forgotPassword,
        'UserNotFoundException',
        '',
        AuthOutcome.serverError,
      ),
    ];
    for (final (operation, name, message, expected) in cases) {
      test('$operation $name "$message" -> $expected', () {
        expect(mapAuthError(operation, name: name, message: message), expected);
      });
    }

    test('a namespaced exception name and a 5xx are understood', () async {
      final service = FakeService(
        (_) => failure(
          'com.amazonaws.cognito.identity.idp#TooManyRequestsException:x',
        ),
      );
      expect(
        await _outcomeOf(clientFor(service).signIn('a', 'b')),
        AuthOutcome.tooManyAttempts,
      );
      final broken = FakeService((_) => http.Response('<html>', 502));
      expect(
        await _outcomeOf(clientFor(broken).signIn('a', 'b')),
        AuthOutcome.serverError,
      );
    });

    test('a gateway 429 without a name is too many attempts', () async {
      final service = FakeService((_) => http.Response('', 429));
      expect(
        await _outcomeOf(clientFor(service).signIn('a', 'b')),
        AuthOutcome.tooManyAttempts,
      );
    });

    test('the message text is not kept in the exception', () async {
      final service = FakeService(
        (_) => failure('NotAuthorizedException', 'secret-looking text'),
      );
      try {
        await clientFor(service).signIn('a', 'b');
        fail('the call should have failed');
      } on AuthException catch (error) {
        expect(error.toString(), isNot(contains('secret')));
      }
    });
  });

  group('forgot password answers the same for every email', () {
    for (final type in ['UserNotFoundException', 'NotAuthorizedException']) {
      test('$type is swallowed', () async {
        final service = FakeService((_) => failure(type));
        await clientFor(service).forgotPassword('nobody@b.test');
      });
    }

    test('a rate limit still surfaces', () async {
      final service = FakeService((_) => failure('LimitExceededException'));
      expect(
        await _outcomeOf(clientFor(service).forgotPassword('a@b.test')),
        AuthOutcome.tooManyAttempts,
      );
    });
  });

  group('transport', () {
    test('a network error is unreachable', () async {
      final client = CognitoClient(
        httpClient: MockClient((_) async => throw http.ClientException('x')),
        clientId: clientId,
      );
      expect(
        await _outcomeOf(client.signIn('a', 'b')),
        AuthOutcome.unreachable,
      );
    });

    test('a timeout is unreachable', () async {
      final client = CognitoClient(
        httpClient: MockClient((_) => Completer<http.Response>().future),
        clientId: clientId,
        timeout: const Duration(milliseconds: 10),
      );
      expect(
        await _outcomeOf(client.signIn('a', 'b')),
        AuthOutcome.unreachable,
      );
    });
  });
}
