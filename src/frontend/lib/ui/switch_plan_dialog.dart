import 'package:material_ui/material_ui.dart';

import '../account/account_controller.dart';
import '../api/api_models.dart';
import '../l10n/app_localizations.dart';
import 'account_text.dart';
import 'auth_parts.dart';
import 'theme.dart';

/// Opens the switch plan dialog (requirement 14.8). True when the player
/// confirmed and the voucher was redeemed; false when they cancelled.
///
/// The dialog cannot be closed while the redemption runs. Only its main action
/// sends the code again, with the confirmation.
Future<bool> showSwitchPlanDialog(
  BuildContext context, {
  required AccountController controller,
  required VoucherConfirmation confirmation,
  required bool reduceMotion,
}) async {
  final done = await showDialog<bool>(
    context: context,
    builder: (_) => SwitchPlanDialog(
      controller: controller,
      confirmation: confirmation,
      reduceMotion: reduceMotion,
    ),
  );
  if (done != true) controller.cancelSwitch();
  return done ?? false;
}

/// "Switch to {new plan}?": names the current plan, its days left, the new plan
/// and the voucher's days (ui-brief "Account").
class SwitchPlanDialog extends StatelessWidget {
  const SwitchPlanDialog({
    required this.controller,
    required this.confirmation,
    required this.reduceMotion,
    super.key,
  });

  /// Key the tests use to find the dialog.
  static const Key dialogKey = ValueKey<String>('switch-plan-dialog');

  final AccountController controller;

  /// What the server said about the switch; kept for the whole dialog.
  final VoucherConfirmation confirmation;
  final bool reduceMotion;

  Future<void> _switch(BuildContext context) async {
    final result = await controller.confirmSwitch();
    if (result == RedeemResult.redeemed && context.mounted) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final switchTo = confirmation;
        final busy = controller.redeeming;
        final current = planName(l10n, switchTo.currentPlan);
        final next = planName(l10n, switchTo.newPlan);
        final problem = controller.voucherProblem;
        return PopScope(
          canPop: !busy,
          child: AlertDialog(
            key: dialogKey,
            scrollable: true,
            title: Semantics(
              header: true,
              child: Text(l10n.switchPlanTitle(next)),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.switchPlanBody(
                    current,
                    controller.toLocal(switchTo.currentExpiresAt),
                    // The server's own whole days, rounded down (requirement
                    // 7.8); the summary rounds up, so the two can differ by one.
                    l10n.daysLeft(switchTo.currentDaysLeft),
                  ),
                  style: TextStyle(color: colors.onSurface),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  l10n.switchPlanConsequence(
                    next,
                    l10n.dayCount(switchTo.voucherDays),
                    current,
                    switchTo.currentDaysLeft,
                  ),
                  style: TextStyle(color: colors.onSurface),
                ),
                if (problem != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  AuthProblem(
                    text: accountProblemText(
                      l10n,
                      problem,
                      resetsAt: controller.resetsAt,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              FocusRing(
                child: TextButton(
                  autofocus: true,
                  onPressed: busy
                      ? null
                      : () => Navigator.of(context).pop(false),
                  child: Text(l10n.cancel),
                ),
              ),
              FocusRing(
                child: FilledButton(
                  onPressed: busy ? null : () => _switch(context),
                  child: ActionLabel(
                    text: l10n.switchPlanAction(next),
                    busyText: l10n.redeeming,
                    busy: busy,
                    reduceMotion: reduceMotion,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
