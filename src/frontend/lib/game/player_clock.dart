/// The player as the game logic sees it: a clock with a state and two streams.
///
/// The game never talks to the YouTube player directly. `SimulatedPlayer` stands
/// in for it in tests; `player/youtube_player.dart` is the browser
/// implementation. The mapping from the IFrame Player API codes to these types
/// lives here so that it is tested (requirements 11.7, 12.5, A29).
library;

import 'dart:async';

/// State of the player (the `YT.PlayerState` values the game cares about).
enum PlayerState { unstarted, cued, playing, paused, buffering, ended }

/// Why the video cannot be played (A29, requirement 12.5).
enum PlayerErrorReason {
  invalidVideoId,
  videoNotFound,
  notEmbeddable,
  playbackError,
  playerNotLoaded,
}

/// Seconds after the game screen opens when the player must be ready (A29).
const Duration playerLoadTimeout = Duration(seconds: 10);

/// What the game logic needs from a player.
abstract interface class PlayerClock {
  /// Current playback position in milliseconds as the player reports it.
  int get currentTimeMs;

  /// Current state of the player.
  PlayerState get state;

  /// Every state change, in order.
  Stream<PlayerState> get states;

  /// Every error that stops playback.
  Stream<PlayerErrorReason> get errors;

  /// Completes when the player can take calls (the game screen enables Start
  /// then). It never completes when the player fails to load or is disposed
  /// first, so callers must not await it without a guard such as a `mounted`
  /// check or a timeout.
  Future<void> get whenReady;

  /// Playback speed the player reports, as a percentage of normal speed.
  int get playbackRatePct;

  /// Asks for a playback speed; read [playbackRatePct] to know if it was taken,
  /// because the list of rates a video offers does not say so. The player may
  /// go back to normal speed when a video is cued or starts.
  void setPlaybackRate(int pct);

  /// Starts or resumes playback.
  void play();

  /// Pauses playback.
  void pause();

  /// Cues the same video again at position 0 without reloading the player
  /// (the results view uses it for "Play again", A24).
  void cue();

  /// Releases the streams and the underlying player.
  void dispose();
}

/// Maps a `YT.PlayerState` value (-1, 0, 1, 2, 3, 5) to a [PlayerState].
PlayerState playerStateFromYoutube(int code) => switch (code) {
  0 => PlayerState.ended,
  1 => PlayerState.playing,
  2 => PlayerState.paused,
  3 => PlayerState.buffering,
  5 => PlayerState.cued,
  _ => PlayerState.unstarted,
};

/// Maps an IFrame Player API error code to a reason: 2 invalid parameter, 5
/// HTML5 player error, 100 not found or private, 101 and 150 not embeddable.
PlayerErrorReason playerErrorFromYoutube(int code) => switch (code) {
  2 => PlayerErrorReason.invalidVideoId,
  100 => PlayerErrorReason.videoNotFound,
  101 || 150 => PlayerErrorReason.notEmbeddable,
  _ => PlayerErrorReason.playbackError,
};
