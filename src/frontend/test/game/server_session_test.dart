import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/api/api_errors.dart';
import 'package:typeoke_frontend/game/finish_submitter.dart';
import 'package:typeoke_frontend/game/game_session.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/game/server_session.dart';
import 'package:typeoke_frontend/game/simulated_player.dart';
import 'package:typeoke_frontend/scoring/models.dart';

import '../api/api_support.dart';
import '../support/account_support.dart';

const _settings = PlaySettings(accentInsensitive: true, caseInsensitive: false);

ServerSession _server(AccountRig rig, DateTime Function() clock) =>
    ServerSession(
      api: rig.env.client,
      session: rig.session,
      clock: clock,
      videoId: 'abcdefghijk',
    );

/// A started play whose result the server refused to read, so it stays held.
Future<ServerSession> _unsent(
  WidgetTester tester,
  AccountRig rig,
  DateTime Function() clock,
) async {
  rig.finish = (_) => errorReply('VALIDATION_ERROR', 400);
  final server = _server(rig, clock);
  await server.open();
  await server.start(_settings);
  server.submitFinish(events: const [], clientResult: samplePlayResult);
  await tester.pump();
  return server;
}

void main() {
  testWidgets('the log is kept until 15 minutes after the song', (
    tester,
  ) async {
    final rig = await AccountRig.create();
    var now = nextReset.subtract(const Duration(hours: 5));
    final server = await _unsent(tester, rig, () => now);
    Future<void> wait(Duration by) async {
      now = now.add(by);
      await tester.pump(by);
    }

    // The song lasts 200 seconds.
    await wait(const Duration(seconds: 200 + 15 * 60 - 1));
    expect(server.finish!.status, FinishStatus.notSaved);
    expect(server.finish!.holdsResult, isTrue);
    await wait(const Duration(seconds: 2));
    expect(server.finish!.status, FinishStatus.sessionEnded);
    expect(server.finish!.holdsResult, isFalse);
    server.dispose();
  });

  testWidgets('the account is not read while a result waits', (tester) async {
    final rig = await AccountRig.create();
    rig.account = () => jsonReply(accountBody(used: 2));
    var now = nextReset.subtract(const Duration(seconds: 10));
    final server = await _unsent(tester, rig, () => now);
    final reads = rig.callsTo('GET', '/v1/me').length;

    now = now.add(const Duration(seconds: 12));
    await tester.pump(const Duration(seconds: 12));

    expect(rig.callsTo('GET', '/v1/me'), hasLength(reads));
    server.dispose();
  });

  test('after the reset time a used up player can start again', () async {
    final rig = await AccountRig.create();
    rig.account = () => jsonReply(accountBody(used: 3));
    var now = nextReset.subtract(const Duration(seconds: 1));
    final server = _server(rig, () => now);
    await server.open();
    expect(server.noPlaysLeft, isTrue);
    expect(await server.start(_settings), isNull);

    now = nextReset.add(const Duration(seconds: 2));
    expect(server.noPlaysLeft, isFalse);
    server.dispose();
  });

  test('without a summary the server decides', () async {
    final rig = await AccountRig.create();
    rig.account = () => errorReply('PLAN_UNAVAILABLE', 503);
    final server = _server(rig, () => nextReset);
    await server.open();

    expect(server.today, isNull);
    expect(server.resetsAt, isNull);
    final started = await server.start(_settings);

    expect(started?.sessionId, 'session-1');
    expect(server.sessionId, 'session-1');
    // One play, one session.
    expect(await server.start(_settings), isNull);
    server.reset();
    expect(server.started, isFalse);
    server.dispose();
  });

  test('a start refused for an ended sign-in signs the player out', () async {
    final rig = await AccountRig.create();
    final server = _server(rig, () => nextReset);
    await server.open();
    rig.env.refuseRefresh = true;
    rig.startSession = (_) => jsonReply({'message': 'Unauthorized'}, 401);

    expect(await server.start(_settings), isNull);

    expect(rig.session.signedIn, isFalse);
    expect(server.refusal, isNull);
    server.dispose();
  });

  test('a song that cannot be checked keeps its reason', () async {
    final rig = await AccountRig.create();
    rig.resolve = () => errorReply('VIDEO_NOT_FOUND', 404);
    final server = _server(rig, () => nextReset);
    await server.open();

    expect(server.songProblem, ApiErrorCode.videoNotFound);
    expect(await server.start(_settings), isNull);
    server.dispose();
  });

  test('a session without its song ignores the player until it begins', () {
    final player = SimulatedPlayer(durationMs: 60000);
    var wall = 0;
    final session = GameSession.awaiting(player: player, nowMs: () => wall);

    player.play();
    session.tick();
    expect(session.phase, SessionPhase.ready);
    expect(session.positionMs, 0);
    expect(session.timeline.lines, isEmpty);
    player.pause();

    session.begin(
      const Timeline([
        Line(10000, 15000, 'one', [Word('one', 11000)]),
      ]),
      _settings,
    );
    expect(session.awaitingTimeline, isFalse);
    expect(session.optionsEditable, isFalse);
    expect(session.setCaseInsensitive(true), isFalse);
    player.play();
    wall += 200;
    session.tick();

    expect(session.phase, SessionPhase.playing);
    expect(session.playSettings, _settings);
    session.dispose();
    player.dispose();
  });

  test('a video still playing when the song arrives starts the play', () {
    final player = SimulatedPlayer(durationMs: 60000)..play();
    final session = GameSession.awaiting(player: player, nowMs: () => 0);

    session.begin(
      const Timeline([
        Line(10000, 15000, 'one', [Word('one', 11000)]),
      ]),
      _settings,
    );
    session.tick();

    expect(player.state, PlayerState.playing);
    expect(session.phase, SessionPhase.playing);
    session.dispose();
    player.dispose();
  });
}
