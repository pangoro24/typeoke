/// A player driven by injected time, for tests and widget tests (no network).
library;

import 'dart:async';

import 'player_clock.dart';

/// A [PlayerClock] whose time moves only when the test calls [advance].
class SimulatedPlayer implements PlayerClock {
  /// Creates a player of [durationMs] in the `cued` state at position 0. It is
  /// ready at once unless [startReady] is false; then [becomeReady] readies it.
  SimulatedPlayer({required this.durationMs, bool startReady = true}) {
    if (startReady) becomeReady();
  }

  /// Length of the simulated video in milliseconds.
  final int durationMs;

  final StreamController<PlayerState> _states = StreamController.broadcast(
    sync: true,
  );
  final StreamController<PlayerErrorReason> _errors =
      StreamController.broadcast(sync: true);
  final Completer<void> _ready = Completer<void>();
  PlayerState _state = PlayerState.cued;
  int _timeMs = 0;
  int _ratePct = 100;

  // Hundredths of a millisecond of video not yet added to the time.
  int _carry = 0;

  /// When true, [setPlaybackRate] is ignored, like a video that refuses it.
  bool refusesRate = false;

  @override
  int get currentTimeMs => _timeMs;

  @override
  PlayerState get state => _state;

  @override
  Stream<PlayerState> get states => _states.stream;

  @override
  Stream<PlayerErrorReason> get errors => _errors.stream;

  @override
  Future<void> get whenReady => _ready.future;

  /// Makes the player ready (a player created with `startReady: false`).
  void becomeReady() {
    if (!_ready.isCompleted) _ready.complete();
  }

  @override
  int get playbackRatePct => _ratePct;

  @override
  void setPlaybackRate(int pct) {
    if (!refusesRate) _ratePct = pct;
  }

  /// Changes the speed without the game asking for it.
  void changeRate(int pct) => _ratePct = pct;

  @override
  void play() {
    if (_state == PlayerState.ended) _timeMs = 0;
    _set(PlayerState.playing);
  }

  @override
  void pause() {
    if (_state == PlayerState.playing || _state == PlayerState.buffering) {
      _set(PlayerState.paused);
    }
  }

  @override
  void cue() {
    _timeMs = 0;
    _ratePct = 100;
    _carry = 0;
    _set(PlayerState.cued);
  }

  /// Lets [ms] of real time pass while the player is playing: the video moves
  /// by [ms] at its speed and ends when the end is reached. Time does not move
  /// in any other state.
  void advance(int ms) {
    if (_state != PlayerState.playing) return;
    final hundredths = ms * _ratePct + _carry;
    _timeMs += hundredths ~/ 100;
    _carry = hundredths % 100;
    if (_timeMs >= durationMs) {
      _timeMs = durationMs;
      _set(PlayerState.ended);
    }
  }

  /// Jumps to [positionMs] (clamped to the video) without changing the state.
  void seek(int positionMs) {
    _timeMs = positionMs.clamp(0, durationMs);
  }

  /// Enters the buffering state; time stays frozen.
  void startBuffering() => _set(PlayerState.buffering);

  /// Leaves buffering and plays again.
  void finishBuffering() {
    if (_state == PlayerState.buffering) _set(PlayerState.playing);
  }

  /// Ends the video at its current position.
  void end() => _set(PlayerState.ended);

  /// Raises a playback error.
  void raiseError(PlayerErrorReason reason) => _errors.add(reason);

  @override
  void dispose() {
    unawaited(_states.close());
    unawaited(_errors.close());
  }

  void _set(PlayerState next) {
    if (next == _state) return;
    _state = next;
    _states.add(next);
  }
}
