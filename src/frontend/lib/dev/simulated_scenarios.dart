/// The scenarios of the simulated server and the example data they use.
///
/// Development builds only (requirement 15.6, assumption A24, threat model
/// F10). Release code never imports this file: the build flag guards every
/// entry point, so the compiler removes it. Nothing here is a real account,
/// address or credential.
library;

import '../fixtures/fixture_loader.dart';

/// What the simulated server answers with. The Simulated server chip of the
/// app bar lists these (task 7.5); a scenario change resets the server's
/// counters.
enum SimulatedScenario {
  /// Free plan, 3 plays a day, 1 used.
  freePlaysLeft,

  /// Free plan with every play used (the start answers `DAILY_LIMIT`).
  freeNoPlays,

  /// Pro plan with 30 days left.
  pro30Days,

  /// Max plan at 98 of its 100 daily plays.
  maxNearCeiling,

  /// The first sign-in answers the temporary-password challenge.
  firstSignIn,

  /// The sign-in answers that a password reset is required.
  passwordReset,

  /// Start session refused with `DAILY_LIMIT`.
  startDailyLimit,

  /// Start session refused with `SONG_NOT_RESOLVED`.
  startSongNotResolved,

  /// Start session refused with `PLAN_UNAVAILABLE`.
  startPlanUnavailable,

  /// Finish fails three times with a server error, then answers.
  finishFailsThree,

  /// Finish answers `PLAY_REJECTED` (typing too fast).
  finishTooFast,

  /// The first finish is refused with a 401 and the refresh is refused until
  /// the next password sign-in: the sign-in expires during a play.
  signInExpires,

  /// Voucher answers `VOUCHER_INVALID`.
  voucherInvalid,

  /// Voucher answers `VOUCHER_ATTEMPTS`.
  voucherAttempts,

  /// Voucher answers `VOUCHER_CONFIRMATION_REQUIRED` until `confirmSwitch`.
  voucherNeedsConfirmation,

  /// Deletion answers `DELETION_INCOMPLETE` once, then succeeds.
  deletionFailsOnce,
}

/// The example account the sign-in hint points to (not a real address). The
/// simulated server accepts any non-empty password for it.
const String simulatedEmail = 'simulated.player@example.com';

/// The reset code the simulated server accepts.
const String simulatedResetCode = '123456';

/// A reset code the simulated server answers as expired.
const String simulatedExpiredResetCode = '000000';

/// Example links for the resolve refusals, by error code. Paste one into the
/// song field of a development build. A link of another site is
/// `INVALID_URL`; the songs of the two fixtures resolve.
const Map<String, String> simulatedRefusalLinks = {
  'INVALID_URL': 'https://example.com/watch?v=SimInvalid01',
  'VIDEO_NOT_FOUND': 'https://youtu.be/SimNotFound',
  'NOT_EMBEDDABLE': 'https://youtu.be/SimEmbed001',
  'TOO_LONG': 'https://youtu.be/SimTooLong1',
  'NO_SYNCED_LYRICS': 'https://youtu.be/SimNoLyric1',
  'UNSUPPORTED_LANGUAGE': 'https://youtu.be/SimLanguage',
  'NOT_A_SONG': 'https://youtu.be/SimNotSong1',
  'SONG_NOT_IDENTIFIED': 'https://youtu.be/SimNoIdent1',
  'UPSTREAM_UNAVAILABLE': 'https://youtu.be/SimUpstream',
  'RESOLVE_LIMIT': 'https://youtu.be/SimResolve1',
};

/// The video id of the nth simulated song (one per fixture, in file order).
String simulatedSongId(int index) =>
    'SimSong${(index + 1).toString().padLeft(4, '0')}';

/// The video the player loads for [id]: a simulated song id is not a YouTube
/// video, so it plays the one of its fixture in [songs]. Any other id is kept.
String playableVideoId(String id, List<Song> songs) {
  for (var i = 0; i < songs.length; i++) {
    if (id == simulatedSongId(i)) return songs[i].videoId;
  }
  return id;
}

/// A link to the nth simulated song.
String simulatedSongLink(int index) =>
    'https://youtu.be/${simulatedSongId(index)}';
