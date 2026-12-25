import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:typeoke_frontend/api/api_client.dart';
import 'package:typeoke_frontend/api/api_errors.dart';
import 'package:typeoke_frontend/api/api_models.dart';
import 'package:typeoke_frontend/auth/auth_errors.dart';
import 'package:typeoke_frontend/scoring/models.dart';

import 'api_support.dart';

Future<ApiException> _failure(Future<Object?> call) async {
  try {
    await call;
  } on ApiException catch (error) {
    return error;
  }
  throw StateError('the call should have failed');
}

Map<String, Object?> _error(String code, [Map<String, Object?>? extra]) => {
  'code': code,
  'message': 'generic text',
  ...?extra,
};

void main() {
  group('requests', () {
    test('resolve sends the url with the bearer token', () async {
      final env = await ApiEnv.create();
      env.answerJson(songJson);
      final song = await env.client.resolveSong('https://youtu.be/abcdefghijk');
      expect(song.videoId, 'abcdefghijk');
      final call = env.calls.single;
      expect(call.request.method, 'POST');
      expect(call.request.url.toString(), '$apiBase/v1/songs/resolve');
      expect(call.bearer, startsWith('Bearer '));
      expect(
        call.request.headers['Content-Type'],
        startsWith('application/json'),
      );
      expect(call.body, {'url': 'https://youtu.be/abcdefghijk'});
    });

    test('start session sends the video and the settings', () async {
      final env = await ApiEnv.create();
      env.answerJson({
        'sessionId': 'sess-1',
        'timeline': timelineJson,
        'settings': settingsJson,
      });
      final started = await env.client.startSession(
        videoId: 'abcdefghijk',
        settings: const PlaySettings(
          accentInsensitive: true,
          caseInsensitive: false,
        ),
      );
      expect(started.sessionId, 'sess-1');
      expect(started.timeline.lines.single.words, hasLength(2));
      expect(started.settings.accentInsensitive, isTrue);
      expect(env.calls.single.request.url.path, '/v1/sessions');
      expect(env.calls.single.body, {
        'videoId': 'abcdefghijk',
        'settings': settingsJson,
      });
    });

    test(
      'finish sends events and the client result and returns the server result',
      () async {
        final env = await ApiEnv.create();
        env.answerJson(resultJson);
        final result = await env.client.finishSession(
          sessionId: 'sess-1',
          events: const [LineEvent(100, 0, 'hi')],
          clientResult: samplePlayResult,
        );
        expect(result, samplePlayResult);
        final call = env.calls.single;
        expect(call.request.url.path, '/v1/sessions/sess-1/finish');
        expect(call.body['events'], [
          {'type': 'line', 't': 100, 'line': 0, 'text': 'hi'},
        ]);
        expect(call.body['clientResult'], resultJson);
      },
    );

    test('finish refuses a malformed session id before any request', () async {
      final env = await ApiEnv.create();
      expect(
        () => env.client.finishSession(
          sessionId: '../x',
          events: const [],
          clientResult: samplePlayResult,
        ),
        throwsArgumentError,
      );
      expect(env.calls, isEmpty);
    });

    test('account and plays use GET without a body', () async {
      final env = await ApiEnv.create();
      env.answerJson({
        'plan': 'pro',
        'expiresAt': '2027-01-01T00:00:00Z',
        'plays': {'used': 1, 'allowance': 10, 'left': 9},
        'resolutions': {'left': 3, 'limit': 5},
        'nextResetAt': '2026-12-14T00:00:00Z',
      });
      final account = await env.client.getAccount();
      expect(account.plan, Plan.pro);
      expect(account.plays.left, 9);
      expect(env.calls.single.request.method, 'GET');
      expect(env.calls.single.request.url.toString(), '$apiBase/v1/me');
      expect(env.calls.single.request.body, isEmpty);

      env.calls.clear();
      env.answerJson({'entries': [], 'lifetimeTotal': 0});
      await env.client.listPlays();
      expect(env.calls.single.request.url.toString(), '$apiBase/v1/me/plays');
      await env.client.listPlays(next: 'a b&c');
      expect(env.calls.last.request.url.queryParameters, {'next': 'a b&c'});
    });

    test('voucher sends confirmSwitch only when asked', () async {
      final env = await ApiEnv.create();
      env.answerJson({'plan': 'max', 'expiresAt': '2027-01-01T00:00:00Z'});
      await env.client.redeemVoucher(code: 'ABC');
      await env.client.redeemVoucher(code: 'ABC', confirmSwitch: true);
      expect(env.calls[0].body, {'code': 'ABC'});
      expect(env.calls[1].body, {'code': 'ABC', 'confirmSwitch': true});
    });

    test('delete uses DELETE and accepts an empty object', () async {
      final env = await ApiEnv.create();
      env.answerJson({});
      await env.client.deleteAccount();
      expect(env.calls.single.request.method, 'DELETE');
      expect(env.calls.single.request.url.path, '/v1/me');
    });
  });

  group('401 and refresh', () {
    test('a 401 refreshes once and retries with the new token', () async {
      final env = await ApiEnv.create();
      env.respond = (call) async => call.bearer == env.calls.first.bearer
          ? http.Response('{"message":"Unauthorized"}', 401)
          : http.Response(
              '{"plan":"free","expiresAt":null,"plays":{"used":0,"allowance":3,"left":3},'
              '"resolutions":{"left":1,"limit":1},"nextResetAt":"2026-12-14T00:00:00Z"}',
              200,
            );
      final account = await env.client.getAccount();
      expect(account.plan, Plan.free);
      expect(account.expiresAt, isNull);
      expect(env.calls, hasLength(2));
      expect(env.calls[1].bearer, isNot(env.calls[0].bearer));
      expect(env.refreshCalls, 1);
    });

    test('a second 401 asks to sign in again', () async {
      final env = await ApiEnv.create();
      env.respond = (_) async =>
          http.Response('{"message":"Unauthorized"}', 401);
      await expectLater(
        env.client.getAccount(),
        throwsA(isA<SignInAgainException>()),
      );
      expect(env.calls, hasLength(2));
    });

    test('the replay repeats the whole call after signing in again', () async {
      final env = await ApiEnv.create();
      env.clock.advance(const Duration(minutes: 4));
      env.refuseRefresh = true;
      env.answerJson({
        'plan': 'free',
        'expiresAt': null,
        'plays': {'used': 0, 'allowance': 3, 'left': 3},
        'resolutions': {'left': 1, 'limit': 1},
        'nextResetAt': '2026-12-14T00:00:00Z',
      });
      SignInAgainException? raised;
      try {
        await env.client.getAccount();
      } on SignInAgainException catch (error) {
        raised = error;
      }
      expect(raised, isNotNull);
      expect(raised!.sessionKept, isFalse);
      expect(env.calls, isEmpty);

      env.refuseRefresh = false;
      await env.controller.signIn('a@b.test', 'pw');
      final replayed = await raised.replay!();
      expect(replayed, isA<Account>());
      expect(env.calls.single.request.url.path, '/v1/me');
    });

    test('a 401 with the UNAUTHENTICATED body is handled alike', () async {
      final env = await ApiEnv.create();
      env.answerJson(_error('UNAUTHENTICATED'), 401);
      await expectLater(
        env.client.getAccount(),
        throwsA(isA<SignInAgainException>()),
      );
    });
  });

  group('error answers', () {
    test('a gateway 429 without a body is RATE_LIMITED, not a 401', () async {
      final env = await ApiEnv.create();
      env.respond = (_) async => http.Response('', 429);
      final error = await _failure(env.client.getAccount());
      expect(error.code, ApiErrorCode.rateLimited);
      expect(error.status, 429);
      expect(env.refreshCalls, 0);
      expect(env.calls, hasLength(1));
    });

    test('a 429 with a code keeps its code', () async {
      final env = await ApiEnv.create();
      env.answerJson(_error('DAILY_LIMIT'), 429);
      expect(
        (await _failure(
          env.client.startSession(
            videoId: 'abcdefghijk',
            settings: const PlaySettings(
              accentInsensitive: false,
              caseInsensitive: false,
            ),
          ),
        )).code,
        ApiErrorCode.dailyLimit,
      );
    });

    test('known 5xx codes are kept', () async {
      final env = await ApiEnv.create();
      for (final (status, code, expected) in [
        (503, 'PLAN_UNAVAILABLE', ApiErrorCode.planUnavailable),
        (503, 'UPSTREAM_UNAVAILABLE', ApiErrorCode.upstreamUnavailable),
        (500, 'DELETION_INCOMPLETE', ApiErrorCode.deletionIncomplete),
        (500, 'INTERNAL_ERROR', ApiErrorCode.internalError),
      ]) {
        env.answerJson(_error(code), status);
        expect((await _failure(env.client.deleteAccount())).code, expected);
      }
    });

    test(
      'an unknown code, a 5xx without a body or text are the generic error',
      () async {
        final env = await ApiEnv.create();
        env.answerJson(_error('SOMETHING_NEW'), 422);
        expect(
          (await _failure(env.client.getAccount())).code,
          ApiErrorCode.serverError,
        );
        env.respond = (_) async =>
            http.Response('<html>Bad gateway</html>', 502);
        expect(
          (await _failure(env.client.getAccount())).code,
          ApiErrorCode.serverError,
        );
        env.respond = (_) async => http.Response('["x"]', 400);
        expect(
          (await _failure(env.client.getAccount())).code,
          ApiErrorCode.serverError,
        );
      },
    );

    test('a 403 or 404 without a body is the generic error', () async {
      final env = await ApiEnv.create();
      for (final status in [403, 404]) {
        env.respond = (_) async => http.Response('', status);
        final error = await _failure(env.client.getAccount());
        expect(error.code, ApiErrorCode.serverError);
        expect(error.status, status);
      }
    });

    test('a history page keeps rejected and abandoned entries', () async {
      final env = await ApiEnv.create();
      Map<String, Object?> entry(String status, [Map<String, Object?>? more]) =>
          {
            'startedAt': '2026-12-13T10:00:00Z',
            'videoId': 'abcdefghijk',
            'title': 'T',
            'artist': 'A',
            'status': status,
            'settings': settingsJson,
            ...?more,
          };
      env.answerJson({
        'entries': [
          entry('rejected', {'reason': 'NON_MONOTONIC_TIME'}),
          entry('abandoned'),
        ],
        'lifetimeTotal': 7,
        'next': 'more',
      });
      final page = await env.client.listPlays(next: 'prev');
      expect(page.entries.map((e) => e.status), [
        PlayStatus.rejected,
        PlayStatus.abandoned,
      ]);
      expect(page.next, 'more');
      expect(page.lifetimeTotal, 7);
    });

    test('the message text is not kept', () async {
      final env = await ApiEnv.create();
      env.answerJson({
        'code': 'INTERNAL_ERROR',
        'message': 'lyric-looking text',
      }, 500);
      final error = await _failure(env.client.getAccount());
      expect(error.toString(), isNot(contains('lyric')));
    });

    test('409 carries the five fields', () async {
      final env = await ApiEnv.create();
      env.answerJson(
        _error('VOUCHER_CONFIRMATION_REQUIRED', {
          'currentPlan': 'pro',
          'currentExpiresAt': '2027-01-01T00:00:00Z',
          'currentDaysLeft': 12,
          'newPlan': 'max',
          'voucherDays': 30,
        }),
        409,
      );
      final error = await _failure(env.client.redeemVoucher(code: 'X'));
      expect(error.code, ApiErrorCode.voucherConfirmationRequired);
      final confirmation = error.confirmation!;
      expect(confirmation.currentPlan, Plan.pro);
      expect(confirmation.currentExpiresAt, DateTime.utc(2027));
      expect(confirmation.currentDaysLeft, 12);
      expect(confirmation.newPlan, Plan.max);
      expect(confirmation.voucherDays, 30);
    });

    test('a 409 with missing fields is the generic error', () async {
      final env = await ApiEnv.create();
      env.answerJson(
        _error('VOUCHER_CONFIRMATION_REQUIRED', {'newPlan': 'max'}),
        409,
      );
      expect(
        (await _failure(env.client.redeemVoucher(code: 'X'))).code,
        ApiErrorCode.serverError,
      );
    });

    test('PLAY_REJECTED carries its reason', () async {
      final env = await ApiEnv.create();
      env.answerJson(
        _error('PLAY_REJECTED', {'reason': 'IMPLAUSIBLE_TYPING_SPEED'}),
        422,
      );
      Future<ApiException> finish() => _failure(
        env.client.finishSession(
          sessionId: 's1',
          events: const [],
          clientResult: samplePlayResult,
        ),
      );
      var error = await finish();
      expect(error.code, ApiErrorCode.playRejected);
      expect(error.reason, PlayRejectedReason.implausibleTypingSpeed);
      env.answerJson(_error('PLAY_REJECTED', {'reason': 'NEW_REASON'}), 422);
      error = await finish();
      expect(error.code, ApiErrorCode.playRejected);
      expect(error.reason, isNull);
    });
  });

  group('bad success bodies and transport', () {
    test('a success body of the wrong shape is the generic error', () async {
      final env = await ApiEnv.create();
      env.answerJson({'plan': 'gold'});
      expect(
        (await _failure(env.client.getAccount())).code,
        ApiErrorCode.serverError,
      );
      env.respond = (_) async => http.Response('not json', 200);
      expect(
        (await _failure(env.client.getAccount())).code,
        ApiErrorCode.serverError,
      );
    });

    test('a network error is unreachable', () async {
      final env = await ApiEnv.create();
      env.respond = (_) async => throw http.ClientException('down');
      expect(
        (await _failure(env.client.getAccount())).code,
        ApiErrorCode.unreachable,
      );
    });

    test('a slow answer times out as unreachable', () async {
      final env = await ApiEnv.create(
        timeouts: {
          for (final r in ApiRoute.values) r: const Duration(milliseconds: 10),
        },
      );
      env.respond = (_) => Completer<http.Response>().future;
      expect(
        (await _failure(env.client.getAccount())).code,
        ApiErrorCode.unreachable,
      );
    });
  });
}
