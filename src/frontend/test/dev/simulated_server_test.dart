import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/api/api_client.dart';
import 'package:typeoke_frontend/api/api_errors.dart';
import 'package:typeoke_frontend/api/api_models.dart';
import 'package:typeoke_frontend/app/runtime_config.dart';
import 'package:typeoke_frontend/auth/auth_controller.dart';
import 'package:typeoke_frontend/auth/auth_errors.dart';
import 'package:typeoke_frontend/auth/cognito_client.dart';
import 'package:typeoke_frontend/auth/token_store.dart';
import 'package:typeoke_frontend/dev/simulated_scenarios.dart';
import 'package:typeoke_frontend/dev/simulated_server.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/scoring/models.dart';

import '../api/api_support.dart';
import '../auth/auth_support.dart';

const _settings = PlaySettings(
  accentInsensitive: false,
  caseInsensitive: false,
);

/// The real clients on top of the simulated server.
class _Rig {
  _Rig(this.server, this.clock, this.auth, this.api);

  final SimulatedServer server;
  final FakeClock clock;
  final AuthController auth;
  final ApiClient api;

  static Future<_Rig> create(SimulatedScenario scenario) async {
    final songs = [
      for (final outcome in await loadFixtures(rootBundle))
        if (outcome is FixtureSong) outcome.song,
    ];
    final clock = FakeClock(start);
    final server = SimulatedServer(
      songs: songs,
      clock: clock.call,
      initialScenario: scenario,
    );
    final auth = AuthController(
      client: CognitoClient(httpClient: server, clientId: 'simclient'),
      store: TokenStore(FakeRefreshTokenStorage()),
      clock: clock.call,
    );
    final api = ApiClient(
      config: const ServerConfig(
        apiBaseUrl: 'https://api.example.test',
        cognitoClientId: 'simclient',
        region: 'us-east-2',
      ),
      auth: auth,
      httpClient: server,
    );
    return _Rig(server, clock, auth, api);
  }

  Future<void> signIn() => auth.signIn(simulatedEmail, _strong());

  Future<SessionStarted> beginPlay() =>
      api.startSession(videoId: simulatedSongId(0), settings: _settings);

  Future<PlayResult> finish(String sessionId) => api.finishSession(
    sessionId: sessionId,
    events: const [],
    clientResult: resultFromJson(resultJson),
  );
}

Future<_Rig> _signedIn(SimulatedScenario scenario) async {
  final rig = await _Rig.create(scenario);
  await rig.signIn();
  return rig;
}

Future<ApiErrorCode> _codeOf(Future<Object?> call) async {
  try {
    await call;
  } on ApiException catch (error) {
    return error.code;
  }
  throw StateError('the call should have failed');
}

Future<AuthOutcome> _outcomeOf(Future<Object?> call) async {
  try {
    await call;
  } on AuthException catch (error) {
    return error.outcome;
  }
  throw StateError('the call should have failed');
}

/// A value that meets the password policy, built at run time.
String _strong() => List.filled(3, 'Aa1!').join();

void main() {
  test('a simulated song id plays the video of its fixture', () {
    const song = Song(
      title: 'A',
      language: 'en',
      durationS: 60,
      videoId: 'aaaaaaaaaaa',
      timeline: Timeline([]),
    );

    expect(playableVideoId(simulatedSongId(0), [song]), 'aaaaaaaaaaa');
    expect(playableVideoId(simulatedSongId(1), [song]), simulatedSongId(1));
    expect(playableVideoId('abcdefghijk', [song]), 'abcdefghijk');
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  group('sign-in', () {
    test(
      'the example account signs in and a wrong password does not',
      () async {
        final rig = await _Rig.create(SimulatedScenario.freePlaysLeft);
        expect(
          await _outcomeOf(rig.auth.signIn(simulatedEmail, '')),
          AuthOutcome.wrongCredentials,
        );
        expect(
          await rig.auth.signIn(simulatedEmail, _strong()),
          SignInStep.signedIn,
        );
        expect(simulatedEmail, endsWith('@example.com'));
      },
    );

    test(
      'first sign-in asks for a new password that meets the policy',
      () async {
        final rig = await _Rig.create(SimulatedScenario.firstSignIn);
        expect(
          await rig.auth.signIn(simulatedEmail, _strong()),
          SignInStep.newPasswordRequired,
        );
        expect(
          await _outcomeOf(rig.auth.completeNewPassword('weak')),
          AuthOutcome.passwordPolicy,
        );
        await rig.auth.completeNewPassword(_strong());
        expect(rig.auth.hasSession, isTrue);
        expect((await rig.api.getAccount()).plan, Plan.free);
      },
    );

    test(
      'password reset: the sign-in asks for a reset and the code works',
      () async {
        final rig = await _Rig.create(SimulatedScenario.passwordReset);
        expect(
          await _outcomeOf(rig.auth.signIn(simulatedEmail, _strong())),
          AuthOutcome.passwordResetRequired,
        );
        await rig.auth.requestPasswordReset('anyone@example.com');
        Future<void> confirm(String code, String password) =>
            rig.auth.confirmPasswordReset(
              email: simulatedEmail,
              code: code,
              newPassword: password,
            );
        expect(
          await _outcomeOf(confirm('999999', _strong())),
          AuthOutcome.wrongResetCode,
        );
        expect(
          await _outcomeOf(confirm(simulatedExpiredResetCode, _strong())),
          AuthOutcome.resetCodeExpired,
        );
        expect(
          await _outcomeOf(confirm(simulatedResetCode, 'weak')),
          AuthOutcome.passwordPolicy,
        );
        await confirm(simulatedResetCode, _strong());
      },
    );

    test('a refresh and a sign-out work', () async {
      final rig = await _signedIn(SimulatedScenario.freePlaysLeft);
      final first = await rig.auth.accessToken();
      rig.clock.advance(const Duration(minutes: 4));
      expect(await rig.auth.accessToken(), isNot(first));
      await rig.auth.signOut();
      expect(rig.auth.hasSession, isFalse);
    });
  });

  group('account scenarios', () {
    test('free with plays left', () async {
      final account = await (await _signedIn(SimulatedScenario.freePlaysLeft))
          .api
          .getAccount();
      expect(account.plan, Plan.free);
      expect(account.expiresAt, isNull);
      expect(
        (account.plays.used, account.plays.allowance, account.plays.left),
        (1, 3, 2),
      );
      expect(account.nextResetAt, DateTime.utc(2026, 12, 14));
    });

    test('free with no plays left refuses the start', () async {
      final rig = await _signedIn(SimulatedScenario.freeNoPlays);
      expect((await rig.api.getAccount()).plays.left, 0);
      expect(await _codeOf(rig.beginPlay()), ApiErrorCode.dailyLimit);
    });

    test('pro with 30 days', () async {
      final account = await (await _signedIn(SimulatedScenario.pro30Days)).api
          .getAccount();
      expect(account.plan, Plan.pro);
      expect(account.expiresAt, start.add(const Duration(days: 30)));
      expect(account.plays.allowance, 10);
    });

    test('max at 98 of 100 allows two plays', () async {
      final rig = await _signedIn(SimulatedScenario.maxNearCeiling);
      final account = await rig.api.getAccount();
      expect(
        (account.plan, account.plays.used, account.plays.allowance),
        (Plan.max, 98, 100),
      );
      await rig.beginPlay();
      await rig.beginPlay();
      expect(await _codeOf(rig.beginPlay()), ApiErrorCode.dailyLimit);
    });

    test('history has two pages with every kind of entry', () async {
      final rig = await _signedIn(SimulatedScenario.freePlaysLeft);
      final first = await rig.api.listPlays();
      expect(first.entries, hasLength(20));
      expect(first.next, isNotNull);
      final second = await rig.api.listPlays(next: first.next);
      expect(second.entries, hasLength(5));
      expect(second.next, isNull);
      final statuses = {
        for (final e in [...first.entries, ...second.entries]) e.status,
      };
      expect(statuses, {
        PlayStatus.accepted,
        PlayStatus.rejected,
        PlayStatus.abandoned,
        PlayStatus.expired,
      });
      expect({
        for (final e in first.entries) e.settings.speedPct,
      }, speedPcts.toSet());
      expect(
        second.entries.map((e) => e.settings.speedPct),
        everyElement(100),
        reason: 'the oldest plays were stored without a speed',
      );
      expect(
        await _codeOf(rig.api.listPlays(next: 'bogus')),
        ApiErrorCode.validationError,
      );
    });
  });

  group('resolve', () {
    test('every refusal answers by its example link', () async {
      final rig = await _signedIn(SimulatedScenario.freePlaysLeft);
      for (final entry in simulatedRefusalLinks.entries) {
        final code = await _codeOf(rig.api.resolveSong(entry.value));
        expect(code.wire, entry.key, reason: entry.value);
      }
    });

    test('accepts the same link forms as the app', () async {
      final rig = await _signedIn(SimulatedScenario.freePlaysLeft);
      final id = simulatedSongId(0);
      for (final link in [
        'https://m.youtube.com/watch?v=$id',
        'https://www.youtube.com/shorts/$id',
      ]) {
        expect((await rig.api.resolveSong(link)).videoId, id);
      }
      expect(
        await _codeOf(rig.api.resolveSong('https://youtu.be/$id/')),
        ApiErrorCode.invalidUrl,
      );
    });

    test('both fixture songs resolve, by link and by the long form', () async {
      final rig = await _signedIn(SimulatedScenario.freePlaysLeft);
      final en = await rig.api.resolveSong(simulatedSongLink(0));
      final es = await rig.api.resolveSong(
        'https://www.youtube.com/watch?v=${simulatedSongId(1)}',
      );
      expect((en.language, es.language), ('en', 'es'));
      expect(en.scorableWordCount, greaterThan(0));
      expect(en.lineCount, greaterThan(0));
    });

    test('other links are refused', () async {
      final rig = await _signedIn(SimulatedScenario.freePlaysLeft);
      expect(
        await _codeOf(rig.api.resolveSong('not a link')),
        ApiErrorCode.invalidUrl,
      );
      expect(
        await _codeOf(rig.api.resolveSong('http://youtu.be/abcdefghijk')),
        ApiErrorCode.invalidUrl,
      );
      expect(
        await _codeOf(rig.api.resolveSong('https://youtu.be/zzzzzzzzzzz')),
        ApiErrorCode.videoNotFound,
      );
    });
  });

  group('start and finish', () {
    for (final (scenario, expected) in [
      (SimulatedScenario.startDailyLimit, ApiErrorCode.dailyLimit),
      (SimulatedScenario.startSongNotResolved, ApiErrorCode.songNotResolved),
      (SimulatedScenario.startPlanUnavailable, ApiErrorCode.planUnavailable),
    ]) {
      test('$scenario refuses the start', () async {
        expect(
          await _codeOf((await _signedIn(scenario)).beginPlay()),
          expected,
        );
      });
    }

    test('a normal play starts and finishes with the client result', () async {
      final rig = await _signedIn(SimulatedScenario.freePlaysLeft);
      final started = await rig.beginPlay();
      expect(started.timeline.lines, isNotEmpty);
      expect((await rig.api.getAccount()).plays.left, 1);
      expect(await rig.finish(started.sessionId), resultFromJson(resultJson));
      expect(
        await _codeOf(rig.finish('sim-session-99')),
        ApiErrorCode.sessionNotFound,
      );
      expect(
        await _codeOf(
          rig.api.startSession(videoId: 'zzzzzzzzzzz', settings: _settings),
        ),
        ApiErrorCode.songNotResolved,
      );
    });

    test('finish fails three times, then answers', () async {
      final rig = await _signedIn(SimulatedScenario.finishFailsThree);
      final id = (await rig.beginPlay()).sessionId;
      for (var i = 0; i < 3; i++) {
        expect(await _codeOf(rig.finish(id)), ApiErrorCode.internalError);
      }
      expect(await rig.finish(id), isA<PlayResult>());
    });

    test('finish answers PLAY_REJECTED for a play that was too fast', () async {
      final rig = await _signedIn(SimulatedScenario.finishTooFast);
      final id = (await rig.beginPlay()).sessionId;
      try {
        await rig.finish(id);
        fail('the play should be rejected');
      } on ApiException catch (error) {
        expect(error.code, ApiErrorCode.playRejected);
        expect(error.reason, PlayRejectedReason.implausibleTypingSpeed);
      }
    });

    test(
      'the sign-in expires once during a play and a new sign-in recovers',
      () async {
        final rig = await _signedIn(SimulatedScenario.signInExpires);
        final id = (await rig.beginPlay()).sessionId;
        SignInAgainException? raised;
        try {
          await rig.finish(id);
        } on SignInAgainException catch (error) {
          raised = error;
        }
        expect(raised, isNotNull);
        expect(rig.auth.hasSession, isFalse);

        await rig.signIn();
        final replayed = await raised!.replay!();
        expect(replayed, isA<PlayResult>());
      },
    );
  });

  group('vouchers and deletion', () {
    test('a valid code upgrades the account', () async {
      final rig = await _signedIn(SimulatedScenario.freePlaysLeft);
      final redeemed = await rig.api.redeemVoucher(code: 'ANY-CODE');
      expect(redeemed.plan, Plan.pro);
      expect((await rig.api.getAccount()).plan, Plan.pro);
      expect(
        await _codeOf(rig.api.redeemVoucher(code: '  ')),
        ApiErrorCode.validationError,
      );
    });

    test('invalid code and too many attempts', () async {
      expect(
        await _codeOf(
          (await _signedIn(SimulatedScenario.voucherInvalid)).api
              .redeemVoucher(code: 'X'),
        ),
        ApiErrorCode.voucherInvalid,
      );
      expect(
        await _codeOf(
          (await _signedIn(SimulatedScenario.voucherAttempts)).api
              .redeemVoucher(code: 'X'),
        ),
        ApiErrorCode.voucherAttempts,
      );
    });

    test('a different plan needs confirmation, then switches', () async {
      final rig = await _signedIn(SimulatedScenario.voucherNeedsConfirmation);
      try {
        await rig.api.redeemVoucher(code: 'X');
        fail('a confirmation is required');
      } on ApiException catch (error) {
        expect(error.code, ApiErrorCode.voucherConfirmationRequired);
        final confirmation = error.confirmation!;
        expect(
          (confirmation.currentPlan, confirmation.newPlan),
          (Plan.pro, Plan.max),
        );
        expect(confirmation.currentDaysLeft, inInclusiveRange(11, 12));
        expect(confirmation.voucherDays, 30);
      }
      final redeemed = await rig.api.redeemVoucher(
        code: 'X',
        confirmSwitch: true,
      );
      expect(redeemed.plan, Plan.max);
    });

    test('deletion fails once, then succeeds', () async {
      final rig = await _signedIn(SimulatedScenario.deletionFailsOnce);
      expect(
        await _codeOf(rig.api.deleteAccount()),
        ApiErrorCode.deletionIncomplete,
      );
      await rig.api.deleteAccount();
    });

    test('deletion succeeds at once in other scenarios', () async {
      await (await _signedIn(SimulatedScenario.freePlaysLeft)).api
          .deleteAccount();
    });
  });

  group('server', () {
    test('changing the scenario resets the counters', () async {
      final rig = await _signedIn(SimulatedScenario.finishFailsThree);
      final id = (await rig.beginPlay()).sessionId;
      expect(await _codeOf(rig.finish(id)), ApiErrorCode.internalError);
      rig.server.scenario = SimulatedScenario.finishFailsThree;
      expect(rig.server.scenario, SimulatedScenario.finishFailsThree);
      expect((await rig.api.getAccount()).plays.used, 1);
      final again = (await rig.beginPlay()).sessionId;
      expect(await _codeOf(rig.finish(again)), ApiErrorCode.internalError);
    });

    test('switching from max to free changes the account', () async {
      final rig = await _signedIn(SimulatedScenario.maxNearCeiling);
      expect((await rig.api.getAccount()).plan, Plan.max);
      rig.server.scenario = SimulatedScenario.freePlaysLeft;
      final account = await rig.api.getAccount();
      expect(account.plan, Plan.free);
      expect(account.plays.used, 1);
      expect(account.plays.allowance, 3);
      expect(account.expiresAt, isNull);
    });

    testWidgets('every answer waits for the latency', (tester) async {
      final server = SimulatedServer(
        songs: const [],
        clock: FakeClock(start).call,
        latency: const Duration(seconds: 2),
      );
      var answered = false;
      unawaited(
        server
            .get(
              Uri.parse('https://api.example.test/v1/me'),
              headers: {'Authorization': 'Bearer sim-access-1'},
            )
            .then((_) => answered = true),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(answered, isFalse);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(answered, isTrue);
    });

    test(
      'a request without a simulated token is a 401, and the marker is set',
      () async {
        final rig = await _Rig.create(SimulatedScenario.freePlaysLeft);
        final response = await rig.server.get(
          Uri.parse('https://api.example.test/v1/me'),
        );
        expect(response.statusCode, 401);
        expect(response.headers['x-typeoke-simulated'], simulatedServerMarker);
      },
    );

    test(
      'an unknown route and an unknown Cognito target are refused',
      () async {
        final rig = await _signedIn(SimulatedScenario.freePlaysLeft);
        final token = await rig.auth.accessToken();
        final api = await rig.server.get(
          Uri.parse('https://api.example.test/v1/other'),
          headers: {'Authorization': 'Bearer $token'},
        );
        expect(api.statusCode, 400);
        final cognito = await rig.server.post(
          Uri.parse('https://cognito-idp.us-east-2.amazonaws.com/'),
          headers: {'X-Amz-Target': 'AWSCognitoIdentityProviderService.Other'},
          body: 'not json',
        );
        expect(cognito.statusCode, 400);
      },
    );
  });
}
