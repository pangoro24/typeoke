import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:typeoke_frontend/account/account_controller.dart';
import 'package:typeoke_frontend/api/api_errors.dart';
import 'package:typeoke_frontend/api/api_models.dart';
import 'package:typeoke_frontend/app/app_session.dart';

import '../auth/auth_support.dart';
import '../support/account_support.dart';

AccountController _controller(AccountRig rig, {DateTime? now}) =>
    AccountController(
      api: rig.env.client,
      session: rig.session,
      clock: () => now ?? start,
    );

void main() {
  group('the summary', () {
    test('a free plan has no end date and no days', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      expect(controller.summaryState, SummaryState.loading);
      await controller.load();
      expect(controller.summaryState, SummaryState.ready);
      expect(controller.account!.plan, Plan.free);
      expect(controller.daysLeft, isNull);
      expect(controller.account!.plays.used, 1);
      expect(controller.account!.resolutions.left, 7);
    });

    test(
      'days left count a started day and the reset is in local time',
      () async {
        final rig = await AccountRig.create();
        rig.account = () => jsonReply(
          accountBody(plan: 'pro', expiresAt: planEnd, allowance: 10),
        );
        final controller = _controller(rig);
        await controller.load();
        expect(controller.daysLeft, 30);
        expect(controller.resetsAt, nextReset.toLocal());

        final late = _controller(
          rig,
          now: planEnd.subtract(const Duration(hours: 1)),
        );
        await late.load();
        expect(late.daysLeft, 1);

        final over = _controller(
          rig,
          now: planEnd.add(const Duration(days: 1)),
        );
        await over.load();
        expect(over.daysLeft, 0);
      },
    );

    test('the max plan carries its daily ceiling as the allowance', () async {
      final rig = await AccountRig.create();
      rig.account = () => jsonReply(
        accountBody(plan: 'max', expiresAt: planEnd, used: 98, allowance: 100),
      );
      final controller = _controller(rig);
      await controller.load();
      final plays = controller.account!.plays;
      expect((plays.used, plays.allowance, plays.left), (98, 100, 2));
    });

    test('a failure is told by its problem and Retry loads again', () async {
      final rig = await AccountRig.create();
      rig.account = () => errorReply('PLAN_UNAVAILABLE', 503);
      final controller = _controller(rig);
      await controller.load();
      expect(controller.summaryState, SummaryState.failed);
      expect(controller.summaryProblem, AccountProblem.planUnavailable);
      expect(controller.account, isNull);

      rig.account = () => jsonReply(accountBody());
      await controller.load();
      expect(controller.summaryState, SummaryState.ready);
      expect(controller.summaryProblem, isNull);
    });

    test('a silent load keeps the summary, also when it fails', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      await controller.load();
      rig.account = () => errorReply('INTERNAL_ERROR', 500);
      final states = <SummaryState>[];
      controller.addListener(() => states.add(controller.summaryState));
      await controller.load(silent: true);
      expect(states.toSet(), {SummaryState.ready});
      expect(controller.account, isNotNull);
    });

    test('an older answer never replaces a newer one', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      await controller.load();
      var first = true;
      rig.account = () {
        final used = first ? 2 : 3;
        first = false;
        return jsonReply(accountBody(used: used));
      };
      final slow = controller.load(silent: true);
      await controller.load(silent: true);
      await slow;
      expect(controller.account!.plays.used, 3);
    });

    test('every API problem maps to its message group', () {
      AccountProblem of(ApiErrorCode code) => problemOf(ApiException(code));
      expect(of(ApiErrorCode.unreachable), AccountProblem.unreachable);
      expect(of(ApiErrorCode.rateLimited), AccountProblem.rateLimited);
      expect(of(ApiErrorCode.planUnavailable), AccountProblem.planUnavailable);
      expect(of(ApiErrorCode.validationError), AccountProblem.validation);
      expect(of(ApiErrorCode.voucherInvalid), AccountProblem.voucherInvalid);
      expect(of(ApiErrorCode.voucherAttempts), AccountProblem.voucherAttempts);
      expect(
        of(ApiErrorCode.deletionIncomplete),
        AccountProblem.deletionIncomplete,
      );
      expect(of(ApiErrorCode.internalError), AccountProblem.server);
      expect(of(ApiErrorCode.serverError), AccountProblem.server);
    });
  });

  group('redeeming a voucher', () {
    Future<(AccountRig, AccountController)> loaded() async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      await controller.load();
      return (rig, controller);
    }

    test('success shows the new plan and fetches the counters again', () async {
      final (rig, controller) = await loaded();
      rig.account = () => jsonReply(
        accountBody(plan: 'pro', expiresAt: planEnd, used: 1, allowance: 10),
      );
      final result = await controller.redeem('  PRO-1234 ');
      expect(result, RedeemResult.redeemed);
      expect(rig.callsTo('POST', '/v1/me/vouchers').single.body, {
        'code': 'PRO-1234',
      });
      expect(controller.account!.plan, Plan.pro);
      expect(controller.account!.plays.allowance, 10);
      expect(controller.daysLeft, 30);
      expect(controller.lastRedeemed!.plan, Plan.pro);
      expect(controller.redeeming, isFalse);
    });

    test(
      'when the counters cannot be fetched the new plan still shows',
      () async {
        final (rig, controller) = await loaded();
        rig.account = () => errorReply('INTERNAL_ERROR', 500);
        final result = await controller.redeem('PRO-1234');
        expect(result, RedeemResult.redeemed);
        expect(controller.account!.plan, Plan.pro);
        expect(controller.account!.expiresAt, planEnd);
        // One silent retry, then the counters are hidden, not left stale.
        expect(rig.callsTo('GET', '/v1/me'), hasLength(3));
        expect(controller.todayStale, isTrue);
        expect(controller.summaryState, SummaryState.ready);

        rig.account = () => jsonReply(accountBody());
        await controller.load(silent: true);
        expect(controller.todayStale, isFalse);
      },
    );

    test('an invalid code and too many wrong codes are problems', () async {
      final (rig, controller) = await loaded();
      rig.voucher = (_) => errorReply('VOUCHER_INVALID', 400);
      expect(await controller.redeem('nope'), RedeemResult.failed);
      expect(controller.voucherProblem, AccountProblem.voucherInvalid);

      rig.voucher = (_) => errorReply('VOUCHER_ATTEMPTS', 429);
      expect(await controller.redeem('nope'), RedeemResult.failed);
      expect(controller.voucherProblem, AccountProblem.voucherAttempts);

      controller.clearVoucherProblem();
      expect(controller.voucherProblem, isNull);
    });

    test('a second press while a request runs sends nothing', () async {
      final (rig, controller) = await loaded();
      final first = controller.redeem('PRO-1234');
      expect(controller.redeeming, isTrue);
      expect(await controller.redeem('PRO-1234'), RedeemResult.failed);
      await first;
      expect(rig.callsTo('POST', '/v1/me/vouchers'), hasLength(1));
    });

    test('the first counters call failing is retried once, silently', () async {
      final (rig, controller) = await loaded();
      var calls = 0;
      rig.account = () {
        calls++;
        return calls == 1
            ? errorReply('INTERNAL_ERROR', 500)
            : jsonReply(accountBody(plan: 'pro', expiresAt: planEnd));
      };
      expect(await controller.redeem('PRO-1'), RedeemResult.redeemed);
      expect(controller.todayStale, isFalse);
      expect(controller.account!.plan, Plan.pro);
    });

    test('an unanswered redemption refreshes the summary, so a code the '
        'server did take shows', () async {
      final (rig, controller) = await loaded();
      rig.voucher = (_) => throw http.ClientException('timeout');
      rig.account = () => jsonReply(
        accountBody(plan: 'pro', expiresAt: planEnd, allowance: 10),
      );
      expect(await controller.redeem('PRO-1'), RedeemResult.failed);
      expect(controller.account!.plan, Plan.pro);
      expect(controller.voucherProblem, isNull);

      final (other, again) = await loaded();
      other.voucher = (_) => throw http.ClientException('timeout');
      expect(await again.redeem('PRO-1'), RedeemResult.failed);
      expect(again.voucherProblem, AccountProblem.unreachable);
      expect(other.callsTo('GET', '/v1/me'), hasLength(2));
    });

    test('a blank code sends nothing', () async {
      final (rig, controller) = await loaded();
      expect(await controller.redeem('   '), RedeemResult.failed);
      expect(rig.callsTo('POST', '/v1/me/vouchers'), isEmpty);
    });

    group('a switch of plans', () {
      Future<(AccountRig, AccountController)> asked() async {
        final (rig, controller) = await loaded();
        rig.voucher = (call) => call.body['confirmSwitch'] == true
            ? jsonReply({'plan': 'max', 'expiresAt': planEnd.toIso8601String()})
            : jsonReply(confirmationBody(), 409);
        expect(
          await controller.redeem('MAX-1'),
          RedeemResult.needsConfirmation,
        );
        return (rig, controller);
      }

      test('asks first and sends nothing more until confirmed', () async {
        final (rig, controller) = await asked();
        final switchTo = controller.confirmation!;
        expect(switchTo.currentPlan, Plan.pro);
        expect(switchTo.currentDaysLeft, 12);
        expect(switchTo.newPlan, Plan.max);
        expect(switchTo.voucherDays, 30);
        expect(rig.callsTo('POST', '/v1/me/vouchers'), hasLength(1));
        expect(controller.account!.plan, Plan.free);
      });

      test('confirming sends the same code with confirmSwitch', () async {
        final (rig, controller) = await asked();
        rig.account = () => jsonReply(
          accountBody(plan: 'max', expiresAt: planEnd, used: 1, allowance: 100),
        );
        expect(await controller.confirmSwitch(), RedeemResult.redeemed);
        final calls = rig.callsTo('POST', '/v1/me/vouchers');
        expect(calls, hasLength(2));
        expect(calls.last.body, {'code': 'MAX-1', 'confirmSwitch': true});
        expect(controller.account!.plan, Plan.max);
        expect(controller.confirmation, isNull);
      });

      test('cancelling forgets the code and sends nothing', () async {
        final (rig, controller) = await asked();
        controller.cancelSwitch();
        expect(controller.confirmation, isNull);
        expect(await controller.confirmSwitch(), RedeemResult.failed);
        expect(rig.callsTo('POST', '/v1/me/vouchers'), hasLength(1));
      });

      test(
        'a failed confirmation keeps the dialog data to try again',
        () async {
          final (rig, controller) = await asked();
          rig.voucher = (_) => errorReply('INTERNAL_ERROR', 500);
          expect(await controller.confirmSwitch(), RedeemResult.failed);
          expect(controller.voucherProblem, AccountProblem.server);
          expect(controller.confirmation, isNotNull);
          rig.voucher = (_) => jsonReply({
            'plan': 'max',
            'expiresAt': planEnd.toIso8601String(),
          });
          expect(await controller.confirmSwitch(), RedeemResult.redeemed);
        },
      );
    });
  });

  group('deleting the account', () {
    test('a failure offers another try and the retry can finish', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      rig.delete = () => errorReply('DELETION_INCOMPLETE', 500);
      expect(await controller.deleteAccount(), isFalse);
      expect(controller.deleteFailed, isTrue);
      expect(controller.deleting, isFalse);

      rig.delete = () => jsonReply(<String, Object?>{});
      expect(await controller.deleteAccount(), isTrue);
      expect(controller.deleteFailed, isFalse);
      expect(rig.callsTo('DELETE', '/v1/me'), hasLength(2));
    });

    test('a network failure is a failure to try again too', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      rig.env.respond = (_) => throw http.ClientException('connection lost');
      expect(await controller.deleteAccount(), isFalse);
      expect(controller.deleteFailed, isTrue);
      expect(controller.deleteProblem, AccountProblem.unreachable);
      expect(rig.session.status, SessionStatus.signedIn);
    });

    test(
      'rate limiting is told as such, other failures as incomplete',
      () async {
        final rig = await AccountRig.create();
        final controller = _controller(rig);
        rig.delete = () => errorReply('RATE_LIMITED', 429);
        await controller.deleteAccount();
        expect(controller.deleteProblem, AccountProblem.rateLimited);
        rig.delete = () => errorReply('INTERNAL_ERROR', 500);
        await controller.deleteAccount();
        expect(controller.deleteProblem, AccountProblem.deletionIncomplete);
      },
    );

    test('a second press while it runs sends nothing', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      final first = controller.deleteAccount();
      expect(controller.deleting, isTrue);
      expect(await controller.deleteAccount(), isFalse);
      expect(await first, isTrue);
      expect(rig.callsTo('DELETE', '/v1/me'), hasLength(1));
    });
  });

  group('the session', () {
    test('a refused session ends and Sign in shows that it expired', () async {
      final rig = await AccountRig.create();
      rig.env.refuseRefresh = true;
      rig.env.clock.advance(const Duration(minutes: 10));
      final controller = _controller(rig);
      await controller.load();
      expect(rig.session.status, SessionStatus.signedOut);
      expect(rig.session.notice, SignInNotice.expired);
    });

    test('after a failed deletion a refused session says the account is being '
        'deleted', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      rig.delete = () => errorReply('DELETION_INCOMPLETE', 500);
      await controller.deleteAccount();
      rig.env.refuseRefresh = true;
      rig.env.clock.advance(const Duration(minutes: 10));
      await controller.load();
      expect(rig.session.status, SessionStatus.signedOut);
      expect(rig.session.notice, SignInNotice.accountBeingDeleted);
    });

    /// Ends the session by a refused refresh, as an ordinary expiry would.
    Future<SignInNotice?> refusedLater(
      AccountRig rig,
      AccountController controller,
    ) async {
      rig.env.service.beforeAnswer = null;
      rig.env.refuseRefresh = true;
      rig.env.clock.advance(const Duration(minutes: 10));
      await controller.load();
      expect(rig.session.status, SessionStatus.signedOut);
      return rig.session.notice;
    }

    test(
      'after a rate limited deletion a refused session just expired',
      () async {
        final rig = await AccountRig.create();
        final controller = _controller(rig);
        rig.delete = () => errorReply('RATE_LIMITED', 429);
        await controller.deleteAccount();
        expect(await refusedLater(rig, controller), SignInNotice.expired);
      },
    );

    test('after a deletion that was never sent a refused session just '
        'expired', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      rig.env.clock.advance(const Duration(minutes: 10));
      rig.env.service.beforeAnswer = (_) =>
          throw http.ClientException('connection lost');
      expect(await controller.deleteAccount(), isFalse);
      expect(controller.deleteProblem, AccountProblem.unreachable);
      expect(rig.callsTo('DELETE', '/v1/me'), isEmpty);
      expect(await refusedLater(rig, controller), SignInNotice.expired);
    });

    test('after an unanswered deletion a refused session says the account is '
        'being deleted', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      rig.delete = () => throw http.ClientException('connection lost');
      await controller.deleteAccount();
      expect(
        await refusedLater(rig, controller),
        SignInNotice.accountBeingDeleted,
      );
    });

    test('a deletion sent but unanswered counts even when the refresh that '
        'follows cannot be reached', () async {
      final rig = await AccountRig.create();
      final controller = _controller(rig);
      rig.delete = () {
        // The token expires while the request is out (a suspended device).
        rig.env.clock.advance(const Duration(minutes: 10));
        rig.env.service.beforeAnswer = (_) =>
            throw http.ClientException('connection lost');
        throw http.ClientException('connection lost');
      };
      expect(await controller.deleteAccount(), isFalse);
      expect(rig.callsTo('DELETE', '/v1/me'), hasLength(1));
      expect(
        await refusedLater(rig, controller),
        SignInNotice.accountBeingDeleted,
      );
    });

    test(
      'a changed end date alone also shows after an unanswered redeem',
      () async {
        final rig = await AccountRig.create();
        rig.account = () => jsonReply(
          accountBody(plan: 'pro', expiresAt: planEnd, allowance: 10),
        );
        final controller = _controller(rig);
        await controller.load();
        rig.voucher = (_) => throw http.ClientException('timeout');
        rig.account = () => jsonReply(
          accountBody(
            plan: 'pro',
            expiresAt: planEnd.add(const Duration(days: 30)),
            allowance: 10,
          ),
        );
        await controller.redeem('PRO-1');
        expect(controller.voucherProblem, isNull);
      },
    );

    test('a refresh that could not be reached keeps the session', () async {
      final rig = await AccountRig.create();
      rig.env.clock.advance(const Duration(minutes: 10));
      rig.env.service.beforeAnswer = (_) =>
          throw http.ClientException('connection lost');
      final controller = _controller(rig);
      await controller.load();
      expect(controller.summaryState, SummaryState.failed);
      expect(controller.summaryProblem, AccountProblem.unreachable);
      expect(rig.session.status, SessionStatus.signedIn);
    });

    test(
      'a refused session during a redemption or a deletion ends it',
      () async {
        final rig = await AccountRig.create();
        final controller = _controller(rig);
        await controller.load();
        rig.env.refuseRefresh = true;
        rig.env.clock.advance(const Duration(minutes: 10));
        expect(await controller.redeem('PRO-1'), RedeemResult.failed);
        expect(controller.voucherProblem, isNull);
        expect(rig.session.notice, SignInNotice.expired);

        final other = await AccountRig.create();
        final deleting = _controller(other);
        other.env.refuseRefresh = true;
        other.env.clock.advance(const Duration(minutes: 10));
        expect(await deleting.deleteAccount(), isFalse);
        expect(deleting.deleteFailed, isFalse);
        expect(other.session.status, SessionStatus.signedOut);
      },
    );

    test(
      'sign out ends the session with its banner and revokes the token',
      () async {
        final rig = await AccountRig.create();
        final controller = _controller(rig);
        final done = controller.signOut();
        expect(controller.signingOut, isTrue);
        await done;
        expect(controller.signingOut, isFalse);
        expect(rig.session.status, SessionStatus.signedOut);
        expect(rig.session.notice, SignInNotice.signedOut);
        expect(rig.env.service.targets, contains('RevokeToken'));
      },
    );
  });
}
