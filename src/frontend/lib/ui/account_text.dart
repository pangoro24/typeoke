/// The words of the Account area: plan names and the message of each problem
/// (ui-brief "Error codes and messages").
library;

import '../account/account_controller.dart';
import '../api/api_models.dart';
import '../l10n/app_localizations.dart';

/// The name of [plan]; Free, Pro and Max stay in English in both languages.
String planName(AppLocalizations l10n, Plan plan) => switch (plan) {
  Plan.free => l10n.planFree,
  Plan.pro => l10n.planPro,
  Plan.max => l10n.planMax,
};

/// The message of [problem]. [resetsAt] is the next reset in local time, used by
/// the wrong-codes message.
String accountProblemText(
  AppLocalizations l10n,
  AccountProblem problem, {
  required DateTime? resetsAt,
}) => switch (problem) {
  AccountProblem.unreachable => l10n.apiUnreachable,
  AccountProblem.rateLimited => l10n.apiRateLimited,
  AccountProblem.planUnavailable => l10n.apiPlanUnavailable,
  AccountProblem.validation => l10n.apiValidation,
  AccountProblem.voucherInvalid => l10n.voucherInvalid,
  AccountProblem.voucherAttempts =>
    resetsAt == null ? l10n.apiServerError : l10n.voucherAttempts(resetsAt),
  AccountProblem.deletionIncomplete => l10n.deleteFailed,
  AccountProblem.server => l10n.apiServerError,
};
