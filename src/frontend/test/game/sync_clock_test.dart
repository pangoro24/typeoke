// Tests of the synchronization loop with the simulated player (14.1-14.3, 14.5).
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/game/simulated_player.dart';
import 'package:typeoke_frontend/game/sync_clock.dart';

class _Rig {
  final SimulatedPlayer player = SimulatedPlayer(durationMs: 120000);
  final List<SyncEvent> events = [];
  int wall = 5000;
  late final SyncClock clock = SyncClock(player, () => wall);

  _Rig() {
    clock.events.listen(events.add);
  }

  /// Plays and lets time pass in 100 ms steps, reading the player each step.
  void run(int ms) {
    for (var done = 0; done < ms; done += 100) {
      wall += 100;
      player.advance(100);
      clock.poll();
    }
  }
}

List<String> _describe(List<SyncEvent> events) => [
  for (final e in events)
    switch (e) {
      SyncPaused(:final positionMs) => 'paused $positionMs',
      SyncResumed(:final positionMs) => 'resumed $positionMs',
      SyncSeek(:final fromMs, :final toMs) => 'seek $fromMs>$toMs',
      SyncSpeedRefused(:final positionMs) => 'refused $positionMs',
    },
];

void main() {
  test(
    'steady playback follows the player and interpolates between readings',
    () {
      final rig = _Rig()..player.play();
      expect(_describe(rig.events), ['resumed 0']);
      rig.run(1000);
      expect(rig.clock.positionMs, 1000);
      rig.wall += 40;
      expect(rig.clock.positionMs, 1040);
      rig.wall += 100;
      expect(rig.clock.positionMs, 1140);
      rig.clock.poll();
      expect(rig.clock.positionMs, 1140);
      expect(rig.events, hasLength(1));
    },
  );

  test('a stalled player does not let the playhead run away from it', () {
    final rig = _Rig()..player.play();
    rig.run(500);
    rig.wall += 1000;
    expect(rig.clock.positionMs, 500 + maxInterpolationMs);
    rig.clock.poll();
    expect(rig.clock.positionMs, 500 + maxInterpolationMs);
    expect(rig.events, hasLength(1));
  });

  test('a 2 s gap between reads with a +2 s reading is not a seek', () {
    final rig = _Rig()..player.play();
    rig.run(1000);
    rig.wall += 2000;
    rig.player.advance(2000);
    rig.clock.poll();
    expect(rig.events, hasLength(1));
    expect(rig.clock.positionMs, 3000);
  });

  test('a player that says playing but does not move is never a seek', () {
    final rig = _Rig()..player.play();
    rig.run(1000);
    for (var i = 0; i < 30; i++) {
      rig.wall += 100;
      rig.clock.poll();
    }
    expect(rig.events, hasLength(1));
    expect(rig.clock.positionMs, 1100);
    rig.run(1200);
    expect(rig.clock.positionMs, 2200);
  });

  test('the playhead never goes back when a reading is behind it', () {
    final rig = _Rig()..player.play();
    rig.run(1000);
    rig.wall += 90;
    final ahead = rig.clock.positionMs;
    expect(ahead, 1090);
    rig.wall += 10;
    rig.player.advance(30);
    rig.clock.poll();
    expect(rig.clock.positionMs, greaterThanOrEqualTo(ahead));
    rig.run(200);
    expect(rig.clock.positionMs, 1230);
  });

  test('update reads the player only when the cadence has passed', () {
    final rig = _Rig()..player.play();
    rig.player.advance(500);
    rig.wall += 50;
    expect(rig.clock.update(), 50);
    rig.wall += 50;
    expect(rig.clock.update(), 500);
    expect(rig.events, hasLength(1));
  });

  test('pause freezes the playhead and resume continues from the player', () {
    final rig = _Rig()..player.play();
    rig.run(2000);
    rig.player.pause();
    expect(_describe(rig.events), ['resumed 0', 'paused 2000']);
    expect(rig.clock.running, isFalse);
    rig.wall += 3000;
    expect(rig.clock.positionMs, 2000);
    rig.player.play();
    expect(_describe(rig.events).last, 'resumed 2000');
    rig.run(300);
    expect(rig.clock.positionMs, 2300);
    expect(rig.events, hasLength(3));
  });

  test('buffering is a pause and a resume, reported once each', () {
    final rig = _Rig()..player.play();
    rig.run(1000);
    rig.player.startBuffering();
    rig.wall += 700;
    rig.clock.poll();
    rig.player.pause();
    rig.player.finishBuffering();
    expect(_describe(rig.events), ['resumed 0', 'paused 1000']);
    rig.player.play();
    expect(_describe(rig.events), ['resumed 0', 'paused 1000', 'resumed 1000']);
    expect(rig.clock.positionMs, 1000);
  });

  group('seek detection', () {
    test('a forward jump over 1.5 s is a seek with both positions', () {
      final rig = _Rig()..player.play();
      rig.run(1000);
      rig.wall += 100;
      rig.player.advance(100);
      rig.player.seek(rig.player.currentTimeMs + 1600);
      rig.clock.poll();
      expect(_describe(rig.events).last, 'seek 1100>2700');
      expect(rig.clock.positionMs, 2700);
      rig.run(100);
      expect(rig.clock.positionMs, 2800);
      expect(rig.events, hasLength(2));
    });

    test('a backward jump over 1.5 s is a seek', () {
      final rig = _Rig()..player.play();
      rig.run(10000);
      rig.player.seek(7000);
      rig.wall += 100;
      rig.player.advance(100);
      rig.clock.poll();
      expect(_describe(rig.events).last, 'seek 10100>7100');
      expect(rig.clock.positionMs, 7100);
    });

    test('a jump of 1.4 s, or exactly 1.5 s, is not a seek', () {
      final rig = _Rig()..player.play();
      rig.run(1000);
      rig.player.seek(2400);
      rig.clock.poll();
      expect(rig.events, hasLength(1));
      expect(rig.clock.positionMs, 2400);
      rig.player.seek(3900);
      rig.clock.poll();
      expect(rig.events, hasLength(1));
      rig.player.seek(2300);
      rig.clock.poll();
      expect(_describe(rig.events).last, 'seek 3900>2300');
    });

    test('wall-clock progress is not a jump', () {
      final rig = _Rig()..player.play();
      rig.run(500);
      rig.wall += 1700;
      rig.player.advance(1700);
      rig.clock.poll();
      expect(rig.events, hasLength(1));
      expect(rig.clock.positionMs, 2200);
    });

    test('a seek made while paused is reported when it is read', () {
      final rig = _Rig()..player.play();
      rig.run(2000);
      rig.player.pause();
      rig.player.seek(30000);
      rig.wall += 10;
      rig.clock.poll();
      expect(_describe(rig.events), [
        'resumed 0',
        'paused 2000',
        'seek 2000>30000',
      ]);
      expect(rig.clock.positionMs, 30000);
      rig.player.play();
      expect(_describe(rig.events).last, 'resumed 30000');
    });

    test('a seek that comes with the pause is reported before it', () {
      final rig = _Rig()..player.play();
      rig.run(2000);
      rig.player.seek(9000);
      rig.player.pause();
      expect(_describe(rig.events), [
        'resumed 0',
        'seek 2000>9000',
        'paused 9000',
      ]);
    });
  });

  test('the first playback at any position is not a seek', () {
    final rig = _Rig();
    rig.player.seek(40000);
    rig.player.play();
    expect(_describe(rig.events), ['resumed 40000']);
    expect(rig.clock.positionMs, 40000);
  });

  test('buffering before the first playback is not a pause', () {
    final rig = _Rig();
    rig.player.startBuffering();
    rig.clock.poll();
    rig.player.finishBuffering();
    expect(_describe(rig.events), ['resumed 0']);
  });

  test('the end of the video freezes the playhead without an event', () {
    final rig = _Rig()..player.play();
    rig.player.seek(119900);
    rig.wall += 100;
    rig.clock.poll();
    rig.events.clear();
    rig.wall += 100;
    rig.player.advance(500);
    expect(rig.player.state, PlayerState.ended);
    expect(rig.events, isEmpty);
    rig.wall += 1000;
    expect(rig.clock.positionMs, 120000);
    expect(rig.clock.running, isFalse);
  });

  test('a cued player has the playhead at zero and no events', () {
    final rig = _Rig();
    rig.clock.poll();
    expect(rig.clock.positionMs, 0);
    expect(rig.events, isEmpty);
  });

  for (final pct in [100, 90, 80, 75]) {
    test('at $pct % the playhead follows with no false jump', () {
      final rig = _Rig()..clock.targetSpeedPct = pct;
      rig.player.play();
      rig.run(2000);
      rig.wall += 50;
      expect(rig.clock.positionMs, 20 * pct + pct ~/ 2);
      // Throttled frames: one reading 10 s late.
      rig.wall += 9950;
      rig.player.advance(10000);
      rig.clock.poll();
      expect(rig.events, hasLength(1));
      expect(rig.clock.positionMs, 120 * pct);
      rig.player.seek(120 * pct + 1600);
      rig.clock.poll();
      expect(rig.events.last, isA<SyncSeek>());
    });
  }

  test('a speed that changes is set back, also after a cue', () {
    final rig = _Rig()..clock.targetSpeedPct = 80;
    rig.player.cue();
    rig.player.changeRate(100);
    rig.player.play();
    expect(rig.player.playbackRatePct, 80);
    rig.run(1000);
    rig.player.changeRate(125);
    rig.run(3000);
    expect(rig.player.playbackRatePct, 80);
    expect(rig.events, hasLength(1));
  });

  test('a speed the video refuses is reported once, after 2 s', () {
    final rig = _Rig()..player.refusesRate = true;
    rig.clock.targetSpeedPct = 75;
    rig.player.play();
    rig.run(1900);
    expect(rig.events, hasLength(1));
    rig.run(3000);
    expect(_describe(rig.events), ['resumed 0', 'refused 2000']);
  });

  test('dispose stops the clock from reacting to the player', () {
    final rig = _Rig()..clock.dispose();
    rig.player.play();
    expect(rig.events, isEmpty);
  });
}
