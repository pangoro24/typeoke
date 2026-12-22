import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:typeoke_frontend/api/api_errors.dart';
import 'package:typeoke_frontend/game/finish_submitter.dart';
import 'package:typeoke_frontend/scoring/models.dart';

import '../api/api_support.dart';
import '../support/account_support.dart';

const List<Event> _events = [Pause(100)];

/// A submitter on a scripted API, with the answers served in order; the last
/// one repeats.
class _Rig {
  _Rig._(this.env, this.submitter);

  static Future<_Rig> create(List<http.Response Function()> answers) async {
    final env = await ApiEnv.create();
    var next = 0;
    env.respond = (_) async {
      final answer = answers[next < answers.length ? next : answers.length - 1];
      next++;
      return answer();
    };
    final submitter = FinishSubmitter(
      api: env.client,
      clock: env.clock.call,
      sessionId: 'session-1',
      deadline: env.clock.now.add(const Duration(minutes: 18)),
      events: _events,
      clientResult: samplePlayResult,
    );
    addTearDown(submitter.dispose);
    return _Rig._(env, submitter);
  }

  final ApiEnv env;
  final FinishSubmitter submitter;

  int get sent => env.calls.length;

  /// Moves the clock and the timers together.
  Future<void> wait(WidgetTester tester, Duration by) async {
    env.clock.advance(by);
    await tester.pump(by);
    await tester.pump();
  }

  Future<void> start(WidgetTester tester) async {
    submitter.start();
    await tester.pump();
  }
}

http.Response _ok() => jsonReply(resultJson);
http.Response _broken() => errorReply('INTERNAL_ERROR', 500);
http.Response _offline() => throw http.ClientException('down');
http.Response _unauthorized() => jsonReply({'message': 'Unauthorized'}, 401);

const _second = Duration(seconds: 1);

void main() {
  testWidgets('sends the log with the live result and keeps the server one', (
    tester,
  ) async {
    final rig = await _Rig.create([_ok]);
    await rig.start(tester);

    expect(rig.submitter.status, FinishStatus.saved);
    expect(rig.submitter.result, samplePlayResult);
    expect(rig.submitter.holdsResult, isFalse);
    final call = rig.env.calls.single;
    expect(call.request.url.path, '/v1/sessions/session-1/finish');
    expect(call.body['events'], eventLogToJson(_events));
    expect(call.body['clientResult'], resultToJson(samplePlayResult));
  });

  testWidgets('retries three times after 2, 4 and 8 seconds, then gives up', (
    tester,
  ) async {
    final rig = await _Rig.create([_broken, _offline, _broken]);
    await rig.start(tester);

    for (final (retry, delay) in [(1, 2), (2, 4), (3, 8)]) {
      expect(rig.submitter.status, FinishStatus.retrying);
      expect(rig.submitter.retryNumber, retry);
      await rig.wait(tester, Duration(seconds: delay) - _second);
      expect(rig.sent, retry);
      await rig.wait(tester, _second);
      expect(rig.sent, retry + 1);
    }

    expect(rig.submitter.status, FinishStatus.notSaved);
    expect(rig.submitter.holdsResult, isTrue);
    await rig.wait(tester, const Duration(minutes: 1));
    expect(rig.sent, 4);
  });

  testWidgets('a retry that works saves the play', (tester) async {
    final rig = await _Rig.create([_offline, _ok]);
    await rig.start(tester);
    await rig.wait(tester, const Duration(seconds: 2));

    expect(rig.submitter.status, FinishStatus.saved);
    expect(rig.sent, 2);
  });

  for (final (name, reply) in [
    ('a RATE_LIMITED answer', () => errorReply('RATE_LIMITED', 429)),
    ('a gateway 429', () => http.Response('', 429)),
    ('an unreadable 200', () => http.Response('not json', 200)),
  ]) {
    testWidgets('$name is retried', (tester) async {
      final rig = await _Rig.create([reply, _ok]);
      await rig.start(tester);
      expect(rig.submitter.status, FinishStatus.retrying);

      await rig.wait(tester, const Duration(seconds: 2));

      expect(rig.submitter.status, FinishStatus.saved);
      expect(rig.sent, 2);
    });
  }

  testWidgets('a refresh with no answer retries without asking to sign in', (
    tester,
  ) async {
    final rig = await _Rig.create([_unauthorized, _ok]);
    rig.env.loseRefresh = true;
    await rig.start(tester);
    expect(rig.submitter.status, FinishStatus.retrying);

    rig.env.loseRefresh = false;
    await rig.wait(tester, const Duration(seconds: 2));

    expect(rig.submitter.status, FinishStatus.saved);
  });

  testWidgets('the log is kept for Try saving again until the deadline', (
    tester,
  ) async {
    final rig = await _Rig.create([() => errorReply('VALIDATION_ERROR', 400)]);
    await rig.start(tester);
    // Asking again cannot fix a refused body: no automatic retry.
    expect(rig.submitter.status, FinishStatus.notSaved);
    await rig.wait(tester, const Duration(minutes: 17));
    expect(rig.sent, 1);

    rig.submitter.tryAgain();
    await tester.pump();
    expect(rig.sent, 2);
    expect(rig.env.calls.last.body, rig.env.calls.first.body);
    expect(rig.submitter.holdsResult, isTrue);

    await rig.wait(tester, const Duration(minutes: 1));
    expect(rig.submitter.status, FinishStatus.sessionEnded);
    expect(rig.submitter.holdsResult, isFalse);
    rig.submitter.tryAgain();
    await tester.pump();
    expect(rig.sent, 2);
  });

  for (final (code, status, expected) in [
    ('SESSION_NOT_FOUND', 404, FinishStatus.sessionEnded),
    ('SESSION_EXPIRED', 410, FinishStatus.sessionEnded),
    ('SESSION_FINISHED', 409, FinishStatus.alreadySaved),
  ]) {
    testWidgets('$code ends the sending', (tester) async {
      final rig = await _Rig.create([() => errorReply(code, status)]);
      await rig.start(tester);

      expect(rig.submitter.status, expected);
      expect(rig.submitter.holdsResult, isFalse);
      expect(rig.sent, 1);
    });
  }

  testWidgets('PLAY_REJECTED keeps the reason', (tester) async {
    final rig = await _Rig.create([
      () => jsonReply({
        'code': 'PLAY_REJECTED',
        'message': 'generic text',
        'reason': 'IMPLAUSIBLE_PLAY_DURATION',
      }, 422),
    ]);
    await rig.start(tester);

    expect(rig.submitter.status, FinishStatus.rejected);
    expect(
      rig.submitter.rejectionReason,
      PlayRejectedReason.implausiblePlayDuration,
    );
  });

  testWidgets('an expired sign-in waits, then the same log is sent once', (
    tester,
  ) async {
    final rig = await _Rig.create([_unauthorized, _ok]);
    rig.env.refuseRefresh = true;
    await rig.start(tester);
    expect(rig.submitter.status, FinishStatus.signInNeeded);
    expect(rig.submitter.holdsResult, isTrue);

    await rig.env.controller.signIn('a@b.test', 'pw');
    rig.submitter.signedIn();
    rig.submitter.signedIn();
    await tester.pump();

    expect(rig.submitter.status, FinishStatus.saved);
    expect(rig.sent, 2);
    expect(rig.env.calls.last.body, rig.env.calls.first.body);
  });

  testWidgets('a closed Sign in again leaves the play to be saved later', (
    tester,
  ) async {
    final rig = await _Rig.create([_unauthorized]);
    rig.env.refuseRefresh = true;
    await rig.start(tester);

    rig.submitter.signInDismissed();
    expect(rig.submitter.status, FinishStatus.notSaved);

    rig.submitter.tryAgain();
    await tester.pump();
    expect(rig.submitter.status, FinishStatus.signInNeeded);
  });

  testWidgets('signing in after the deadline finds the session ended', (
    tester,
  ) async {
    final rig = await _Rig.create([_unauthorized, _ok]);
    rig.env.refuseRefresh = true;
    await rig.start(tester);

    await rig.wait(tester, const Duration(minutes: 19));
    expect(rig.submitter.status, FinishStatus.signInNeeded);
    expect(rig.submitter.holdsResult, isFalse);
    await rig.env.controller.signIn('a@b.test', 'pw');
    rig.submitter.signedIn();
    await tester.pump();

    expect(rig.submitter.status, FinishStatus.sessionEnded);
    expect(rig.sent, 1);
  });
}
