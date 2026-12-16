/// API error codes and the exception the API client throws.
///
/// The wire codes are the final list of `docs/openapi.yaml` (assumption A6); a
/// test reads that file, so a new code fails until it is added here. The
/// message text of an answer is never kept or shown: screens use the app's own
/// words for each code. Nothing here holds lyric text, typed text or tokens.
library;

import 'api_models.dart';

/// The error codes of the API, plus two outcomes that have no wire code.
enum ApiErrorCode {
  validationError('VALIDATION_ERROR'),
  invalidUrl('INVALID_URL'),
  voucherInvalid('VOUCHER_INVALID'),
  unauthenticated('UNAUTHENTICATED'),
  planRequired('PLAN_REQUIRED'),
  videoNotFound('VIDEO_NOT_FOUND'),
  sessionNotFound('SESSION_NOT_FOUND'),
  songNotResolved('SONG_NOT_RESOLVED'),
  sessionFinished('SESSION_FINISHED'),
  voucherConfirmationRequired('VOUCHER_CONFIRMATION_REQUIRED'),
  sessionExpired('SESSION_EXPIRED'),
  notEmbeddable('NOT_EMBEDDABLE'),
  tooLong('TOO_LONG'),
  noSyncedLyrics('NO_SYNCED_LYRICS'),
  unsupportedLanguage('UNSUPPORTED_LANGUAGE'),
  notASong('NOT_A_SONG'),
  songNotIdentified('SONG_NOT_IDENTIFIED'),
  playRejected('PLAY_REJECTED'),
  dailyLimit('DAILY_LIMIT'),
  resolveLimit('RESOLVE_LIMIT'),
  voucherAttempts('VOUCHER_ATTEMPTS'),
  rateLimited('RATE_LIMITED'),
  deletionIncomplete('DELETION_INCOMPLETE'),
  internalError('INTERNAL_ERROR'),
  upstreamUnavailable('UPSTREAM_UNAVAILABLE'),
  planUnavailable('PLAN_UNAVAILABLE'),

  /// Any other code, an unreadable answer or a 5xx without a known code: the
  /// generic server error of the brief.
  serverError(null),

  /// No answer: network down or timeout.
  unreachable(null);

  const ApiErrorCode(this.wire);

  /// The code as sent by the API; null for the two outcomes without one.
  final String? wire;

  /// The code of a wire value, or null when it is not in the list.
  static ApiErrorCode? fromWire(Object? value) {
    for (final code in values) {
      if (code.wire != null && code.wire == value) return code;
    }
    return null;
  }
}

/// Why a play was not accepted (`reason` of `PLAY_REJECTED`).
enum PlayRejectedReason {
  malformedEventLog('MALFORMED_EVENT_LOG'),
  nonMonotonicTime('NON_MONOTONIC_TIME'),
  inconsistentWordIndex('INCONSISTENT_WORD_INDEX'),
  implausibleTypingSpeed('IMPLAUSIBLE_TYPING_SPEED'),
  implausiblePlayDuration('IMPLAUSIBLE_PLAY_DURATION');

  const PlayRejectedReason(this.wire);

  final String wire;

  static PlayRejectedReason? fromWire(Object? value) {
    for (final reason in values) {
      if (reason.wire == value) return reason;
    }
    return null;
  }
}

/// A failed API call, reduced to its code and the fields the screens need.
class ApiException implements Exception {
  const ApiException(this.code, {this.status, this.reason, this.confirmation});

  final ApiErrorCode code;

  /// The HTTP status, null when there was no answer.
  final int? status;

  /// Set for [ApiErrorCode.playRejected] when the answer names a known reason.
  final PlayRejectedReason? reason;

  /// Set for [ApiErrorCode.voucherConfirmationRequired].
  final VoucherConfirmation? confirmation;

  @override
  String toString() => 'ApiException(${code.name})';
}
