import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:typeoke_frontend/auth/auth_controller.dart';
import 'package:typeoke_frontend/auth/auth_errors.dart';

import 'auth_support.dart';

const _fiveMinutes = Duration(minutes: 5);

class _Env {
  _Env() {
    clock = FakeClock(start);
    service = FakeService(_answer);
    controller = controllerFor(service, storage, clock);
  }

  late final FakeClock clock;
  late final FakeService service;
  late final AuthController controller;
  final FakeRefreshTokenStorage storage = FakeRefreshTokenStorage();

  /// Answers by operation; tests replace the entries they care about.
  final Map<String, http.Response Function(Call)> script = {};
  int _issued = 0;

  http.Response _answer(Call call) {
    final key = call.body['AuthFlow'] == 'REFRESH_TOKEN_AUTH'
        ? 'refresh'
        : call.target;
    final handler = script[key];
    if (handler != null) return handler(call);
    switch (key) {
      case 'InitiateAuth' || 'refresh':
        return newTokens(refresh: key == 'refresh' ? null : 'refresh-1');
      default:
        return json({});
    }
  }

  http.Response newTokens({String? refresh}) {
    _issued++;
    return authResult(
      access: jwtWithExp(clock.now.add(_fiveMinutes), tag: 't$_issued'),
      refresh: refresh,
    );
  }

  List<Call> callsOf(String target) => [
    for (final c in service.calls)
      if (c.target == target) c,
  ];

  int get refreshCalls => [
    for (final c in service.calls)
      if (c.body['AuthFlow'] == 'REFRESH_TOKEN_AUTH') c,
  ].length;

  Future<void> signedIn() async {
    await controller.signIn('a@b.test', 'pw');
  }
}

void main() {
  group('sign-in', () {
    test(
      'stores tokens: access in memory, refresh in session storage',
      () async {
        final env = _Env();
        expect(
          await env.controller.signIn(' a@b.test ', 'pw'),
          SignInStep.signedIn,
        );
        expect(env.service.calls.single.body['AuthParameters'], {
          'USERNAME': 'a@b.test',
          'PASSWORD': 'pw',
        });
        expect(env.storage.writes, ['refresh-1']);
        expect(env.controller.store.accessToken, isNotNull);
        expect(env.controller.store.accessExpiry, start.add(_fiveMinutes));
        expect(env.controller.hasSession, isTrue);
      },
    );

    test('without a readable exp the reported lifetime is used', () async {
      final env = _Env();
      env.script['InitiateAuth'] = (_) =>
          authResult(access: 'opaque', expiresIn: 120);
      await env.signedIn();
      expect(
        env.controller.store.accessExpiry,
        start.add(const Duration(minutes: 2)),
      );
    });

    test('a wrong password throws the outcome and stores nothing', () async {
      final env = _Env();
      env.script['InitiateAuth'] = (_) => failure('NotAuthorizedException');
      await expectLater(
        env.signedIn(),
        throwsA(
          isA<AuthException>().having(
            (e) => e.outcome,
            'outcome',
            AuthOutcome.wrongCredentials,
          ),
        ),
      );
      expect(env.controller.hasSession, isFalse);
      expect(env.storage.writes, isEmpty);
    });

    test('a required reset sends the code and reports the outcome', () async {
      final env = _Env();
      env.script['InitiateAuth'] = (_) =>
          failure('PasswordResetRequiredException');
      await expectLater(
        env.signedIn(),
        throwsA(
          isA<AuthException>().having(
            (e) => e.outcome,
            'outcome',
            AuthOutcome.passwordResetRequired,
          ),
        ),
      );
      expect(env.service.targets, ['InitiateAuth', 'ForgotPassword']);
      expect(env.callsOf('ForgotPassword').single.body['Username'], 'a@b.test');
    });

    test('a failing code request does not hide the reset outcome', () async {
      final env = _Env();
      env.script['InitiateAuth'] = (_) =>
          failure('PasswordResetRequiredException');
      env.script['ForgotPassword'] = (_) => failure('LimitExceededException');
      await expectLater(
        env.signedIn(),
        throwsA(
          isA<AuthException>().having(
            (e) => e.outcome,
            'outcome',
            AuthOutcome.passwordResetRequired,
          ),
        ),
      );
    });
  });

  group('new password challenge', () {
    _Env challenged() {
      final env = _Env();
      env.script['InitiateAuth'] = (_) => json({
        'ChallengeName': 'NEW_PASSWORD_REQUIRED',
        'Session': 'sess-1',
        'ChallengeParameters': {'USER_ID_FOR_SRP': 'uuid-1'},
      });
      env.script['RespondToAuthChallenge'] = (_) =>
          env.newTokens(refresh: 'refresh-2');
      return env;
    }

    test('completes with the session kept in memory', () async {
      final env = challenged();
      expect(
        await env.controller.signIn('a@b.test', 'temp'),
        SignInStep.newPasswordRequired,
      );
      expect(env.storage.writes, isEmpty);
      env.clock.advance(const Duration(minutes: 4, seconds: 59));
      await env.controller.completeNewPassword('NewPassw0rd!x');
      expect(env.callsOf('RespondToAuthChallenge').single.body, {
        'ChallengeName': 'NEW_PASSWORD_REQUIRED',
        'ClientId': clientId,
        'Session': 'sess-1',
        'ChallengeResponses': {
          'USERNAME': 'uuid-1',
          'NEW_PASSWORD': 'NewPassw0rd!x',
        },
      });
      expect(env.storage.writes, ['refresh-2']);
    });

    test(
      'after 5 minutes the step took too long and nothing is sent',
      () async {
        final env = challenged();
        await env.signedIn();
        env.clock.advance(_fiveMinutes);
        await expectLater(
          env.controller.completeNewPassword('NewPassw0rd!x'),
          throwsA(
            isA<AuthException>().having(
              (e) => e.outcome,
              'outcome',
              AuthOutcome.stepTookTooLong,
            ),
          ),
        );
        expect(env.callsOf('RespondToAuthChallenge'), isEmpty);
      },
    );

    test('without a challenge the step took too long', () async {
      final env = _Env();
      await expectLater(
        env.controller.completeNewPassword('x'),
        throwsA(
          isA<AuthException>().having(
            (e) => e.outcome,
            'outcome',
            AuthOutcome.stepTookTooLong,
          ),
        ),
      );
    });

    test('a policy failure keeps the challenge for another try', () async {
      final env = challenged();
      await env.signedIn();
      env.script['RespondToAuthChallenge'] = (_) =>
          failure('InvalidPasswordException');
      await expectLater(
        env.controller.completeNewPassword('weak'),
        throwsA(
          isA<AuthException>().having(
            (e) => e.outcome,
            'outcome',
            AuthOutcome.passwordPolicy,
          ),
        ),
      );
      env.script['RespondToAuthChallenge'] = (_) =>
          env.newTokens(refresh: 'refresh-2');
      await env.controller.completeNewPassword('NewPassw0rd!x');
      expect(env.controller.hasSession, isTrue);
    });

    test('a service refusal ends the challenge', () async {
      final env = challenged();
      await env.signedIn();
      env.script['RespondToAuthChallenge'] = (_) =>
          failure('NotAuthorizedException');
      await expectLater(
        env.controller.completeNewPassword('x'),
        throwsA(isA<AuthException>()),
      );
      await expectLater(
        env.controller.completeNewPassword('x'),
        throwsA(isA<AuthException>()),
      );
      expect(env.callsOf('RespondToAuthChallenge'), hasLength(1));
    });
  });

  group('password reset', () {
    test('request and confirm trim the email and code', () async {
      final env = _Env();
      await env.controller.requestPasswordReset(' a@b.test ');
      await env.controller.confirmPasswordReset(
        email: ' a@b.test ',
        code: ' 123456 ',
        newPassword: 'NewPassw0rd!x',
      );
      expect(env.callsOf('ForgotPassword').single.body['Username'], 'a@b.test');
      expect(
        env.callsOf('ConfirmForgotPassword').single.body['ConfirmationCode'],
        '123456',
      );
    });

    test('an unknown email answers like a known one', () async {
      final env = _Env();
      env.script['ForgotPassword'] = (_) => failure('UserNotFoundException');
      await env.controller.requestPasswordReset('nobody@b.test');
    });
  });

  group('proactive refresh', () {
    test('no refresh before the margin, one after it', () async {
      final env = _Env();
      await env.signedIn();
      final first = await env.controller.accessToken();
      env.clock.advance(const Duration(minutes: 3, seconds: 59));
      expect(await env.controller.accessToken(), first);
      expect(env.refreshCalls, 0);

      env.clock.advance(const Duration(seconds: 1));
      final second = await env.controller.accessToken();
      expect(second, isNot(first));
      expect(env.refreshCalls, 1);
      expect(env.callsOf('InitiateAuth').last.body['AuthParameters'], {
        'REFRESH_TOKEN': 'refresh-1',
      });
      expect(env.storage.value, 'refresh-1');
    });

    test('two concurrent callers share one refresh', () async {
      final env = _Env();
      await env.signedIn();
      env.clock.advance(const Duration(minutes: 4));
      final tokens = await Future.wait([
        env.controller.accessToken(),
        env.controller.accessToken(),
        env.controller.accessToken(),
      ]);
      expect(env.refreshCalls, 1);
      expect(tokens.toSet(), hasLength(1));
    });

    test('a new refresh can start after the first finished', () async {
      final env = _Env();
      await env.signedIn();
      env.clock.advance(const Duration(minutes: 4));
      await env.controller.accessToken();
      env.clock.advance(const Duration(minutes: 4));
      await env.controller.accessToken();
      expect(env.refreshCalls, 2);
    });

    test('a refused refresh reports that the session ended', () async {
      final env = _Env();
      await env.signedIn();
      env.clock.advance(const Duration(minutes: 4));
      env.script['refresh'] = (_) => failure('NotAuthorizedException');
      await expectLater(
        env.controller.accessToken(),
        throwsA(
          isA<SignInAgainException>().having(
            (e) => e.sessionKept,
            'sessionKept',
            isFalse,
          ),
        ),
      );
    });

    test('a user not found on refresh ends the session', () async {
      final env = _Env();
      env.storage.value = 'old';
      env.script['refresh'] = (_) => failure('UserNotFoundException');
      expect(await env.controller.restoreSession(), isFalse);
      expect(env.storage.value, isNull);
    });

    test('a transient failure on restore keeps the stored token', () async {
      final env = _Env();
      env.storage.value = 'kept';
      env.script['refresh'] = (_) => http.Response('', 503);
      expect(await env.controller.restoreSession(), isFalse);
      expect(env.storage.value, 'kept');
      expect(env.controller.hasSession, isTrue);
      env.script.remove('refresh');
      expect(await env.controller.restoreSession(), isTrue);
    });

    test(
      'the clock plus the lifetime sets the expiry, the token exp is ignored',
      () async {
        final env = _Env();
        env.script['InitiateAuth'] = (_) => authResult(
          access: jwtWithExp(start.add(const Duration(hours: 1))),
          expiresIn: 300,
        );
        await env.signedIn();
        expect(env.controller.store.accessExpiry, start.add(_fiveMinutes));
      },
    );

    test(
      'a refresh finishing after a new sign-in does not overwrite it',
      () async {
        final env = _Env();
        await env.signedIn();
        env.clock.advance(const Duration(minutes: 4));
        final gate = Completer<void>();
        env.service.beforeAnswer = (call) async {
          if (call.body['AuthFlow'] == 'REFRESH_TOKEN_AUTH') await gate.future;
        };
        final pending = env.controller.accessToken();
        env.script['InitiateAuth'] = (_) => env.newTokens(refresh: 'refresh-2');
        await env.signedIn();
        final current = env.controller.store.accessToken;
        gate.complete();
        expect(await pending, current);
        expect(env.controller.store.accessToken, current);
        expect(env.storage.value, 'refresh-2');
      },
    );

    test('a sign-in after sign-out does not join a stale refresh', () async {
      final env = _Env();
      await env.signedIn();
      env.clock.advance(const Duration(minutes: 4));
      final gate = Completer<void>();
      var held = false;
      env.service.beforeAnswer = (call) async {
        if (call.body['AuthFlow'] == 'REFRESH_TOKEN_AUTH' && !held) {
          held = true;
          await gate.future;
        }
      };
      final stale = env.controller.accessToken().then<Object?>(
        (v) => v,
        onError: (Object e) => e,
      );
      await env.controller.signOut();
      await env.signedIn();
      env.clock.advance(const Duration(minutes: 4));
      final token = await env.controller.accessToken();
      expect(token, env.controller.store.accessToken);
      gate.complete();
      await stale;
      expect(env.controller.store.accessToken, token);
      expect(env.refreshCalls, 2);
    });

    test('a reloaded tab refreshes from the stored token', () async {
      final env = _Env();
      env.storage.value = 'refresh-stored';
      expect(await env.controller.restoreSession(), isTrue);
      expect(env.refreshCalls, 1);
      expect(env.controller.store.accessToken, isNotNull);
      expect(await env.controller.restoreSession(), isTrue);
      expect(env.refreshCalls, 1);
    });

    test('no stored token means no session', () async {
      final env = _Env();
      expect(await env.controller.restoreSession(), isFalse);
      expect(env.service.calls, isEmpty);
      await expectLater(
        env.controller.accessToken(),
        throwsA(isA<SignInAgainException>()),
      );
    });

    test('a refused stored token is dropped', () async {
      final env = _Env();
      env.storage.value = 'old';
      env.script['refresh'] = (_) => failure('NotAuthorizedException');
      expect(await env.controller.restoreSession(), isFalse);
      expect(env.storage.value, isNull);
    });
  });

  group('API 401 and expiry', () {
    test('a 401 refreshes once and retries once', () async {
      final env = _Env();
      await env.signedIn();
      final used = <String>[];
      final result = await env.controller.run((token) async {
        used.add(token);
        if (used.length == 1) throw const UnauthorizedResponse();
        return 'ok';
      });
      expect(result, 'ok');
      expect(used, hasLength(2));
      expect(used[1], isNot(used[0]));
      expect(env.refreshCalls, 1);
    });

    test('concurrent 401s share one refresh', () async {
      final env = _Env();
      await env.signedIn();
      final first = await env.controller.accessToken();
      final seen = <String>[];
      Future<String> call() => env.controller.run((token) async {
        seen.add(token);
        if (token == first) throw const UnauthorizedResponse();
        return token;
      });
      final results = await Future.wait([call(), call()]);
      expect(env.refreshCalls, 1);
      expect(results.toSet(), hasLength(1));
      expect(results.first, isNot(first));
    });

    test('a second 401 asks to sign in again and keeps the request', () async {
      final env = _Env();
      await env.signedIn();
      var calls = 0;
      Future<String> request(String token) async {
        calls++;
        if (calls <= 2) throw const UnauthorizedResponse();
        return 'replayed';
      }

      await expectLater(
        env.controller.run(request),
        throwsA(
          isA<SignInAgainException>().having(
            (e) => e.replay,
            'replay',
            isNotNull,
          ),
        ),
      );
      expect(env.storage.value, isNull);
      expect(env.callsOf('RevokeToken').single.body['Token'], 'refresh-1');
      await env.signedIn();
      try {
        await env.controller.run(request);
      } on SignInAgainException {
        fail('the request should now pass');
      }
      expect(calls, 3);
    });

    test('a network error after expiry is treated like a 401 once', () async {
      final env = _Env();
      await env.signedIn();
      var calls = 0;
      env.clock.advance(const Duration(minutes: 5));
      // The proactive refresh runs first; the clock then passes the new
      // token's expiry while the request is in flight.
      final result = await env.controller.run((token) async {
        calls++;
        if (calls == 1) {
          env.clock.advance(const Duration(minutes: 6));
          throw http.ClientException('network');
        }
        return 'ok';
      });
      expect(result, 'ok');
      expect(calls, 2);
      expect(env.refreshCalls, 2);
    });

    test('a network error with a valid token is rethrown', () async {
      final env = _Env();
      await env.signedIn();
      await expectLater(
        env.controller.run((_) async => throw http.ClientException('n')),
        throwsA(isA<http.ClientException>()),
      );
      await expectLater(
        env.controller.run((_) async => throw TimeoutException('t')),
        throwsA(isA<TimeoutException>()),
      );
      expect(env.refreshCalls, 0);
    });

    test('a timeout after expiry is also retried once', () async {
      final env = _Env();
      await env.signedIn();
      var calls = 0;
      final result = await env.controller.run((token) async {
        calls++;
        if (calls == 1) {
          env.clock.advance(const Duration(minutes: 6));
          throw TimeoutException('t');
        }
        return 'ok';
      });
      expect(result, 'ok');
    });

    test('a failed refresh keeps the pending request for replay', () async {
      final env = _Env();
      await env.signedIn();
      env.script['refresh'] = (_) => failure('NotAuthorizedException');
      var sent = 0;
      Future<String> request(String token) async {
        sent++;
        if (sent == 1) throw const UnauthorizedResponse();
        return 'done-$token';
      }

      SignInAgainException? raised;
      try {
        await env.controller.run(request);
      } on SignInAgainException catch (error) {
        raised = error;
      }
      expect(raised, isNotNull);
      expect(env.controller.hasSession, isFalse);

      env.script.remove('refresh');
      await env.signedIn();
      final value = await raised!.replay!();
      expect(value, startsWith('done-'));
      expect(sent, 2);
    });

    test('a failed proactive refresh also carries the request', () async {
      final env = _Env();
      await env.signedIn();
      env.clock.advance(const Duration(minutes: 4));
      env.script['refresh'] = (_) => failure('NotAuthorizedException');
      var sent = 0;
      await expectLater(
        env.controller.run((_) async {
          sent++;
          return 1;
        }),
        throwsA(
          isA<SignInAgainException>().having(
            (e) => e.replay,
            'replay',
            isNotNull,
          ),
        ),
      );
      expect(sent, 0);
    });

    test('a transient refresh failure keeps the refresh token', () async {
      final env = _Env();
      await env.signedIn();
      env.clock.advance(const Duration(minutes: 4));
      env.script['refresh'] = (_) => http.Response('', 503);
      await expectLater(
        env.controller.accessToken(),
        throwsA(
          isA<SignInAgainException>().having(
            (e) => e.sessionKept,
            'sessionKept',
            isTrue,
          ),
        ),
      );
      expect(env.storage.value, 'refresh-1');
      env.script.remove('refresh');
      await env.controller.accessToken();
    });
  });

  group('sign-out and deletion', () {
    test('sign-out clears the store and revokes the refresh token', () async {
      final env = _Env();
      await env.signedIn();
      await env.controller.signOut();
      expect(env.storage.value, isNull);
      expect(env.controller.store.accessToken, isNull);
      expect(env.controller.hasSession, isFalse);
      expect(env.callsOf('RevokeToken').single.body, {
        'ClientId': clientId,
        'Token': 'refresh-1',
      });
    });

    test('sign-out works when the revocation fails', () async {
      final env = _Env();
      await env.signedIn();
      env.script['RevokeToken'] = (_) =>
          failure('InternalErrorException', 'x', 500);
      await env.controller.signOut();
      expect(env.controller.hasSession, isFalse);
    });

    test('sign-out without a session sends nothing', () async {
      final env = _Env();
      await env.controller.signOut();
      expect(env.service.calls, isEmpty);
    });

    test('account deletion clears the store and revokes', () async {
      final env = _Env();
      await env.signedIn();
      await env.controller.onAccountDeleted();
      expect(env.storage.value, isNull);
      expect(env.callsOf('RevokeToken'), hasLength(1));
    });

    test(
      'a refresh finishing after sign-out does not restore the session',
      () async {
        final env = _Env();
        await env.signedIn();
        env.clock.advance(const Duration(minutes: 4));
        env.script['refresh'] = (_) => env.newTokens();
        // Start the refresh and sign out before its answer is processed.
        final pending = env.controller.accessToken();
        final outcome = pending.then<Object?>(
          (v) => v,
          onError: (Object e) => e,
        );
        await env.controller.signOut();
        expect(await outcome, isA<SignInAgainException>());
        expect(env.controller.hasSession, isFalse);
      },
    );

    test('only the refresh token ever reaches the storage', () async {
      final env = _Env();
      await env.signedIn();
      env.clock.advance(const Duration(minutes: 4));
      await env.controller.accessToken();
      expect(env.storage.writes.toSet(), {'refresh-1'});
      expect(env.controller.store.idToken, 'id-token');
    });
  });
}
