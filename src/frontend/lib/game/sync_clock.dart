/// The game playhead: the player's time read on a fixed cadence and interpolated.
///
/// The game time comes only from the player's current time (requirement 14.1).
/// [SyncClock.update] reads the player about every [syncPollInterval]; between
/// two readings the playhead advances with the injected wall clock, but only
/// from the last reading and by at most [maxInterpolationMs], so a stalled
/// player never lets the playhead run away. The playhead never decreases
/// except through a detected seek (decision D21 of `docs/scoring.md`), because
/// the scoring engine and the replay need non-decreasing times.
///
/// Pause and buffering freeze the playhead and are reported as [SyncPaused];
/// the next playback is reported as [SyncResumed] at the player's time
/// (14.2, 14.3). A seek is a reading that differs from the wall-clock progress
/// by more than [seekThresholdMs], forward or backward, and is reported as
/// [SyncSeek] with the old and the new position (14.5). The first playback is
/// reported as a [SyncResumed] too and is never a seek: the clock has no
/// earlier position to compare with.
library;

import 'dart:async';
import 'dart:math' as math;

import 'player_clock.dart';

/// How often the player's time is read (requirement 14.1).
const Duration syncPollInterval = Duration(milliseconds: 100);

/// A jump of the playhead above this many milliseconds, compared with the
/// wall-clock progress, is a seek (requirement 14.5).
const int seekThresholdMs = 1500;

/// Longest wall-clock interpolation after a reading, in milliseconds.
const int maxInterpolationMs = 300;

/// Something the clock detected about the playhead.
sealed class SyncEvent {
  const SyncEvent(this.positionMs);

  /// The playhead after the change, in milliseconds.
  final int positionMs;
}

/// Playback stopped (paused or buffering); the playhead is frozen at
/// [positionMs].
final class SyncPaused extends SyncEvent {
  const SyncPaused(super.positionMs);
}

/// Playback started or resumed at [positionMs].
final class SyncResumed extends SyncEvent {
  const SyncResumed(super.positionMs);
}

/// The playhead jumped from [fromMs] to [toMs] (also [positionMs]).
final class SyncSeek extends SyncEvent {
  const SyncSeek(this.fromMs, int toMs) : super(toMs);

  /// The playhead before the jump, as the wall clock expected it.
  final int fromMs;

  /// The playhead after the jump.
  int get toMs => positionMs;
}

/// Reads a [PlayerClock] and keeps the game playhead.
class SyncClock {
  /// Watches [player]; [nowMs] is a monotonic wall clock in milliseconds
  /// (injected so tests are deterministic). A state change of the player
  /// triggers an immediate reading.
  SyncClock(this._player, this._nowMs) {
    _subscription = _player.states.listen((_) => poll());
  }

  final PlayerClock _player;
  final int Function() _nowMs;
  final StreamController<SyncEvent> _events = StreamController.broadcast(
    sync: true,
  );
  late final StreamSubscription<PlayerState> _subscription;

  bool _started = false;
  bool _running = false;
  bool _pauseReported = false;
  int _anchorMs = 0;
  int _anchorWallMs = 0;
  int _floorMs = 0;
  int? _lastPollWallMs;

  /// Every pause, resume and seek, in order.
  Stream<SyncEvent> get events => _events.stream;

  /// True while the player is playing (the playhead moves).
  bool get running => _running;

  /// The playhead in milliseconds: the last reading plus the wall-clock time
  /// since it (at most [maxInterpolationMs]), never below an earlier value.
  int get positionMs {
    if (!_running) return _floorMs;
    final elapsed = math.min(_nowMs() - _anchorWallMs, maxInterpolationMs);
    return math.max(_floorMs, _anchorMs + elapsed);
  }

  /// Reads the player when [syncPollInterval] has passed since the last
  /// reading, then returns [positionMs]. Call it on every frame.
  int update() {
    final last = _lastPollWallMs;
    if (last == null || _nowMs() - last >= syncPollInterval.inMilliseconds) {
      poll();
    }
    return positionMs;
  }

  /// Reads the player now and reports what changed.
  void poll() {
    final now = _nowMs();
    _lastPollWallMs = now;
    final reading = _player.currentTimeMs;
    final playing = _player.state == PlayerState.playing;
    if (!_started) {
      if (playing) {
        _started = true;
        _begin(reading, now);
        _events.add(SyncResumed(reading));
      }
      return;
    }
    _floorMs = positionMs;
    _checkSeek(reading, now);
    if (_running && playing) {
      _anchorMs = reading;
      _anchorWallMs = now;
    } else if (_running) {
      _freeze(reading);
    } else if (playing) {
      _begin(math.max(_floorMs, reading), now);
      if (_pauseReported) {
        _pauseReported = false;
        _events.add(SyncResumed(_floorMs));
      }
    }
  }

  /// Stops listening and closes [events].
  void dispose() {
    unawaited(_subscription.cancel());
    unawaited(_events.close());
  }

  void _begin(int positionMs, int now) {
    _running = true;
    _anchorMs = positionMs;
    _anchorWallMs = now;
    _floorMs = positionMs;
  }

  void _freeze(int reading) {
    _running = false;
    _floorMs = math.max(_floorMs, reading);
    final state = _player.state;
    if (state == PlayerState.paused || state == PlayerState.buffering) {
      _pauseReported = true;
      _events.add(SyncPaused(_floorMs));
    }
  }

  /// A seek is a reading that differs from where the wall clock says the
  /// playhead should be. The expected position uses the whole wall-clock time
  /// since the last reading, not the [maxInterpolationMs] cap of the displayed
  /// playhead: when frames are throttled (a background tab) and the reading is
  /// late, a normal player that moved as much as the wall clock is no seek.
  /// A player that reports `playing` but does not move is no seek either until
  /// the lag exceeds [seekThresholdMs], because every reading re-anchors.
  void _checkSeek(int reading, int now) {
    final expected = _running ? _anchorMs + (now - _anchorWallMs) : _floorMs;
    if ((reading - expected).abs() <= seekThresholdMs) return;
    final from = math.max(_floorMs, expected);
    _anchorMs = reading;
    _anchorWallMs = now;
    _floorMs = reading;
    _events.add(SyncSeek(from, reading));
  }
}
