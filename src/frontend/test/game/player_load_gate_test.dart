// Tests of the readiness, load timeout and disposal rules (A29, 12.5).
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/game/player_load_gate.dart';

class _Rig {
  final List<String> calls = [];
  final List<PlayerErrorReason> errors = [];
  final List<PlayerState> states = [];
  late final PlayerLoadGate gate = PlayerLoadGate(
    readTime: () => 4200,
    playCall: () => calls.add('play'),
    pauseCall: () => calls.add('pause'),
    cueCall: () => calls.add('cue'),
    destroyCall: () => calls.add('destroy'),
    readRate: () => 90,
    rateCall: (pct) => calls.add('rate $pct'),
  );

  _Rig() {
    gate.errors.listen(errors.add);
    gate.states.listen(states.add);
  }
}

void main() {
  testWidgets('reports playerNotLoaded after 10 s without ready, only once', (
    tester,
  ) async {
    final rig = _Rig();
    await tester.pump(const Duration(seconds: 9, milliseconds: 999));
    expect(rig.errors, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(rig.errors, [PlayerErrorReason.playerNotLoaded]);
    rig.gate.reportNotLoaded();
    await tester.pump();
    expect(rig.errors, hasLength(1));
  });

  testWidgets('a ready player cancels the timeout and unlocks calls', (
    tester,
  ) async {
    final rig = _Rig();
    expect(rig.gate.currentTimeMs, 0);
    rig.gate.play();
    rig.gate.pause();
    rig.gate.cue();
    rig.gate.setPlaybackRate(75);
    expect(rig.calls, isEmpty);
    expect(rig.gate.playbackRatePct, 100);
    rig.gate.reportReady();
    await tester.pump(const Duration(seconds: 20));
    expect(rig.errors, isEmpty);
    await rig.gate.whenReady;
    rig.gate.reportReady();
    expect(rig.gate.currentTimeMs, 4200);
    rig.gate.play();
    rig.gate.pause();
    rig.gate.setPlaybackRate(75);
    expect(rig.gate.playbackRatePct, 90);
    expect(rig.calls, ['play', 'pause', 'rate 75']);
  });

  testWidgets('maps raw state and error codes', (tester) async {
    final rig = _Rig();
    rig.gate.reportState(1);
    rig.gate.reportError(150);
    await tester.pump();
    expect(rig.gate.state, PlayerState.playing);
    expect(rig.states, [PlayerState.playing]);
    expect(rig.errors, [PlayerErrorReason.notEmbeddable]);
    rig.gate.dispose();
  });

  testWidgets(
    'a script failure is reported at once and late ready is ignored',
    (tester) async {
      final rig = _Rig();
      rig.gate.reportNotLoaded();
      rig.gate.reportReady();
      await tester.pump();
      expect(rig.errors, [PlayerErrorReason.playerNotLoaded]);
      rig.gate.play();
      expect(rig.calls, isEmpty);
    },
  );

  testWidgets('after dispose nothing is emitted, called or thrown', (
    tester,
  ) async {
    final rig = _Rig();
    rig.gate.reportReady();
    rig.gate.dispose();
    rig.gate.dispose();
    expect(rig.gate.disposed, isTrue);
    expect(rig.calls, ['destroy']);
    rig.gate.reportState(1);
    rig.gate.reportError(2);
    rig.gate.reportNotLoaded();
    rig.gate.play();
    await tester.pump(const Duration(seconds: 30));
    expect(rig.states, isEmpty);
    expect(rig.errors, isEmpty);
    expect(rig.calls, ['destroy']);
  });

  testWidgets('dispose before ready cancels the timeout and still destroys', (
    tester,
  ) async {
    final rig = _Rig();
    rig.gate.dispose();
    await tester.pump(const Duration(seconds: 30));
    expect(rig.errors, isEmpty);
    expect(rig.calls, ['destroy']);
  });

  testWidgets('whenReady never completes after a load failure', (tester) async {
    final rig = _Rig();
    var completed = false;
    unawaited(rig.gate.whenReady.then((_) => completed = true));
    rig.gate.reportNotLoaded();
    rig.gate.reportReady();
    await tester.pump(const Duration(seconds: 30));
    expect(completed, isFalse);
  });

  testWidgets('whenReady never completes after dispose before ready', (
    tester,
  ) async {
    final rig = _Rig();
    var completed = false;
    unawaited(rig.gate.whenReady.then((_) => completed = true));
    rig.gate.dispose();
    rig.gate.reportReady();
    await tester.pump(const Duration(seconds: 30));
    expect(completed, isFalse);
  });
}
