/// The message of an API error on Play and in the game (ui-brief "Error codes
/// and messages"). No code or server text is ever shown.
library;

import '../api/api_errors.dart';
import '../api/api_models.dart';
import '../l10n/app_localizations.dart';
import 'account_text.dart';

/// Why a play was not scored ([reason] is null when the server named none the
/// app knows).
String rejectionText(AppLocalizations l10n, PlayRejectedReason? reason) =>
    switch (reason) {
      PlayRejectedReason.malformedEventLog ||
      PlayRejectedReason.nonMonotonicTime ||
      PlayRejectedReason.inconsistentWordIndex => l10n.rejectedDamaged,
      PlayRejectedReason.implausibleTypingSpeed => l10n.rejectedTooFast,
      PlayRejectedReason.implausiblePlayDuration => l10n.rejectedTooShort,
      null => l10n.rejectedOther,
    };

/// The words for [code]. [account] and [resetsAt] (local time) feed the two
/// daily limit messages; without them the plain alternative is used.
String apiErrorText(
  AppLocalizations l10n,
  ApiErrorCode code, {
  Account? account,
  DateTime? resetsAt,
}) => switch (code) {
  ApiErrorCode.unreachable => l10n.apiUnreachable,
  ApiErrorCode.validationError => l10n.apiValidation,
  ApiErrorCode.invalidUrl => l10n.errorInvalidUrl,
  ApiErrorCode.videoNotFound => l10n.playVideoNotFound,
  ApiErrorCode.notEmbeddable => l10n.playNotEmbeddable,
  ApiErrorCode.tooLong => l10n.playTooLong,
  ApiErrorCode.noSyncedLyrics => l10n.playNoSyncedLyrics,
  ApiErrorCode.notASong => l10n.playNotASong,
  ApiErrorCode.songNotIdentified => l10n.playSongNotIdentified,
  ApiErrorCode.unsupportedLanguage => l10n.playUnsupportedLanguage,
  ApiErrorCode.upstreamUnavailable => l10n.playUpstreamUnavailable,
  ApiErrorCode.rateLimited => l10n.apiRateLimited,
  ApiErrorCode.planUnavailable => l10n.apiPlanUnavailable,
  ApiErrorCode.planRequired => l10n.apiPlanRequired,
  ApiErrorCode.songNotResolved => l10n.songNotResolved,
  ApiErrorCode.resolveLimit when account != null && resetsAt != null =>
    l10n.playResolveLimit(account.resolutions.limit, resetsAt),
  ApiErrorCode.resolveLimit => l10n.playResolveLimitNoSummary,
  ApiErrorCode.dailyLimit when account != null && resetsAt != null =>
    l10n.playsUsedUp(
      account.plays.allowance,
      planName(l10n, account.plan),
      resetsAt,
    ),
  ApiErrorCode.dailyLimit => l10n.playsUsedUpNoDetails,
  _ => l10n.apiServerError,
};
