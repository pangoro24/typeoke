/// The readiness, load timeout and disposal rules of a browser player.
///
/// `player/youtube_player.dart` holds only the interop and forwards the raw API
/// events and calls to this class, so the rules are tested without a browser
/// (A29, requirement 12.5). Raw IFrame API codes are mapped with the functions of
/// `player_clock.dart`.
library;

import 'dart:async';

import 'player_clock.dart';

/// A [PlayerClock] over raw player calls, with the load timeout of A29.
class PlayerLoadGate implements PlayerClock {
  /// Starts the load timeout at once. [readTime] returns the player position in
  /// milliseconds; [playCall], [pauseCall], [cueCall] and [destroyCall]
  /// forward to the player (the destroy call must tolerate a player that was
  /// never created); [readRate] and [rateCall] read and set the speed as a
  /// percentage.
  PlayerLoadGate({
    required this.readTime,
    required this.playCall,
    required this.pauseCall,
    required this.cueCall,
    required this.destroyCall,
    required this.readRate,
    required this.rateCall,
  }) {
    _timeout = Timer(playerLoadTimeout, reportNotLoaded);
  }

  /// Returns the player position in milliseconds.
  final int Function() readTime;

  /// Forwards to the player's play.
  final void Function() playCall;

  /// Forwards to the player's pause.
  final void Function() pauseCall;

  /// Forwards to the player's cue of the same video at 0.
  final void Function() cueCall;

  /// Forwards to the player's destroy.
  final void Function() destroyCall;

  /// Returns the speed of the player as a percentage.
  final int Function() readRate;

  /// Forwards to the player's set speed, as a percentage.
  final void Function(int pct) rateCall;
  final StreamController<PlayerState> _states = StreamController.broadcast();
  final StreamController<PlayerErrorReason> _errors =
      StreamController.broadcast();
  final Completer<void> _readyCompleter = Completer<void>();
  late final Timer _timeout;
  bool _ready = false;
  bool _failed = false;
  bool _disposed = false;
  PlayerState _state = PlayerState.unstarted;

  /// True once [dispose] ran; callers must not create the player after that.
  bool get disposed => _disposed;

  /// The player fired `onReady`.
  void reportReady() {
    if (_disposed || _failed) return;
    _ready = true;
    _timeout.cancel();
    if (!_readyCompleter.isCompleted) _readyCompleter.complete();
  }

  /// The player fired `onStateChange` with the raw [code].
  void reportState(int code) {
    if (_disposed) return;
    _state = playerStateFromYoutube(code);
    _states.add(_state);
  }

  /// The player fired `onError` with the raw [code].
  void reportError(int code) {
    if (_disposed) return;
    _errors.add(playerErrorFromYoutube(code));
  }

  /// The official script failed to load, or the timeout expired. Reported once;
  /// ignored when the player is already ready.
  void reportNotLoaded() {
    _timeout.cancel();
    if (_disposed || _ready || _failed) return;
    _failed = true;
    _errors.add(PlayerErrorReason.playerNotLoaded);
  }

  @override
  int get currentTimeMs => _ready ? readTime() : 0;

  @override
  PlayerState get state => _state;

  @override
  Stream<PlayerState> get states => _states.stream;

  @override
  Stream<PlayerErrorReason> get errors => _errors.stream;

  @override
  Future<void> get whenReady => _readyCompleter.future;

  @override
  int get playbackRatePct => _ready && !_disposed ? readRate() : 100;

  @override
  void setPlaybackRate(int pct) {
    if (_ready && !_disposed) rateCall(pct);
  }

  @override
  void play() {
    if (_ready && !_disposed) playCall();
  }

  @override
  void pause() {
    if (_ready && !_disposed) pauseCall();
  }

  @override
  void cue() {
    if (_ready && !_disposed) cueCall();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timeout.cancel();
    destroyCall();
    unawaited(_states.close());
    unawaited(_errors.close());
  }
}
