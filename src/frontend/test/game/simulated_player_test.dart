// Tests of the player interface mapping and the simulated player (11.7, 12.5, A29).
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/game/simulated_player.dart';

void main() {
  group('mapping of IFrame API codes', () {
    test('states', () {
      expect(playerStateFromYoutube(-1), PlayerState.unstarted);
      expect(playerStateFromYoutube(0), PlayerState.ended);
      expect(playerStateFromYoutube(1), PlayerState.playing);
      expect(playerStateFromYoutube(2), PlayerState.paused);
      expect(playerStateFromYoutube(3), PlayerState.buffering);
      expect(playerStateFromYoutube(5), PlayerState.cued);
      expect(playerStateFromYoutube(99), PlayerState.unstarted);
    });

    test('errors', () {
      expect(playerErrorFromYoutube(2), PlayerErrorReason.invalidVideoId);
      expect(playerErrorFromYoutube(5), PlayerErrorReason.playbackError);
      expect(playerErrorFromYoutube(100), PlayerErrorReason.videoNotFound);
      expect(playerErrorFromYoutube(101), PlayerErrorReason.notEmbeddable);
      expect(playerErrorFromYoutube(150), PlayerErrorReason.notEmbeddable);
      expect(playerErrorFromYoutube(7), PlayerErrorReason.playbackError);
    });

    test('the load timeout is 10 seconds', () {
      expect(playerLoadTimeout, const Duration(seconds: 10));
    });
  });

  group('SimulatedPlayer', () {
    late SimulatedPlayer player;
    late List<PlayerState> states;

    setUp(() {
      player = SimulatedPlayer(durationMs: 10000);
      states = [];
      player.states.listen(states.add);
    });

    test('starts cued at position 0 and does not move before play', () {
      expect(player.state, PlayerState.cued);
      player.advance(500);
      expect(player.currentTimeMs, 0);
    });

    test('advances only while playing', () {
      player.play();
      player.advance(1200);
      expect(player.currentTimeMs, 1200);
      player.pause();
      player.advance(1000);
      expect(player.currentTimeMs, 1200);
      player.play();
      player.advance(300);
      expect(player.currentTimeMs, 1500);
      expect(states, [
        PlayerState.playing,
        PlayerState.paused,
        PlayerState.playing,
      ]);
    });

    test('buffering freezes time and resumes', () {
      player.play();
      player.advance(100);
      player.startBuffering();
      player.advance(900);
      expect(player.currentTimeMs, 100);
      expect(player.state, PlayerState.buffering);
      player.finishBuffering();
      player.advance(50);
      expect(player.currentTimeMs, 150);
      player.pause();
      player.finishBuffering();
      expect(player.state, PlayerState.paused);
    });

    test('seek jumps in both directions and clamps', () {
      player.play();
      player.advance(2000);
      player.seek(8000);
      expect(player.currentTimeMs, 8000);
      player.seek(500);
      expect(player.currentTimeMs, 500);
      player.seek(-5);
      expect(player.currentTimeMs, 0);
      player.seek(99999);
      expect(player.currentTimeMs, 10000);
      expect(player.state, PlayerState.playing);
    });

    test('ends at the duration and replays from the start', () {
      player.play();
      player.advance(12000);
      expect(player.currentTimeMs, 10000);
      expect(player.state, PlayerState.ended);
      player.play();
      expect(player.currentTimeMs, 0);
      expect(player.state, PlayerState.playing);
      player.end();
      expect(player.state, PlayerState.ended);
    });

    test('raises errors on the error stream', () async {
      final errors = <PlayerErrorReason>[];
      player.errors.listen(errors.add);
      player.raiseError(PlayerErrorReason.notEmbeddable);
      expect(errors, [PlayerErrorReason.notEmbeddable]);
    });

    test('cue returns to the start in the cued state, also after the end', () {
      final player = SimulatedPlayer(durationMs: 1000)..play();
      player.advance(1000);
      expect(player.state, PlayerState.ended);
      final seen = <PlayerState>[];
      player.states.listen(seen.add);
      player.cue();
      expect(player.state, PlayerState.cued);
      expect(player.currentTimeMs, 0);
      expect(seen, [PlayerState.cued]);
    });

    test('pause is ignored when not playing', () {
      player.pause();
      expect(player.state, PlayerState.cued);
      expect(states, isEmpty);
    });
  });
}
