import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/measure/measure_recorder.dart';

ProbeInput _input(
  double now, {
  double reported = 0,
  double game = 0,
  PlayerState state = PlayerState.playing,
  bool paused = false,
}) => ProbeInput(
  nowMs: now,
  reportedMs: reported,
  playerState: state,
  gameMs: game,
  gamePlaying: true,
  gamePaused: paused,
);

void main() {
  test(
    'a jump of the reported time is a seek, resolved when the game follows',
    () {
      final rec = MeasureRecorder();
      rec.onProbe(_input(0, reported: 1000, game: 1000));
      rec.onProbe(_input(20, reported: 1020, game: 1020));
      rec.onProbe(_input(40, reported: 9000, game: 1040));
      rec.onProbe(_input(100, reported: 9060, game: 9060));
      expect(rec.seekMs, [60]);
    },
  );

  test('a pause event is resolved when the game is paused', () {
    final rec = MeasureRecorder();
    rec.onProbe(_input(0, reported: 1000, game: 1000));
    rec.onPlayerState(100, PlayerState.paused, _input(100, paused: false));
    rec.onProbe(
      _input(
        130,
        reported: 1100,
        game: 1100,
        state: PlayerState.paused,
        paused: true,
      ),
    );
    expect(rec.pauseMs, [30]);
  });

  test('a pause after the tab was hidden counts for 1.9 only', () {
    final rec = MeasureRecorder();
    rec.onVisibility(0, true, playingNow: true);
    rec.onPlayerState(120, PlayerState.paused, _input(120));
    expect(rec.hiddenMs, [120]);
    expect(rec.pauseMs, isEmpty);
  });

  test('states right after a seek are left out of 1.7 and a replaced pending '
      'state counts as unresolved', () {
    final rec = MeasureRecorder();
    rec.onProbe(_input(0, reported: 1000, game: 1000));
    rec.onProbe(_input(20, reported: 9000, game: 1000));
    rec.onPlayerState(60, PlayerState.buffering, _input(60, reported: 9000));
    expect(rec.bufferingMs, isEmpty);
    rec.onPlayerState(2000, PlayerState.paused, _input(2000, reported: 9000));
    rec.onPlayerState(2100, PlayerState.playing, _input(2100, reported: 9000));
    expect(rec.pauseUnresolved, 1);
  });
}
