import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../scoring/models.dart';
import 'theme.dart';

/// The localized name of [timing] (the names stay in capitals in both
/// languages).
String resultName(AppLocalizations l10n, Timing timing) => switch (timing) {
  Timing.onTime => l10n.resultOnTime,
  Timing.late => l10n.resultLate,
  Timing.miss => l10n.resultMiss,
};

/// A filled pill with a 1 px outline border, the result icon and its name.
class ResultChip extends StatelessWidget {
  const ResultChip({required this.timing, this.large = false, super.key});

  final Timing timing;

  /// The bigger chip of the popup.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = resultStyles[timing]!;
    final text = large
        ? theme.textTheme.titleMedium
        : theme.textTheme.labelSmall;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.fill,
        borderRadius: BorderRadius.circular(AppSpacing.md),
        border: Border.all(color: theme.colorScheme.outline),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: large ? AppSpacing.sm + AppSpacing.xs : AppSpacing.xs + 2,
          vertical: large ? AppSpacing.xs + 2 : 1,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(style.icon, color: style.onFill, size: large ? 20 : 12),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Text(
                resultName(AppLocalizations.of(context), timing),
                style: text?.copyWith(
                  color: style.onFill,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How long a popup stays in total (A27).
const Duration resultPopupDuration = Duration(milliseconds: 800);

/// Length of the fade in and of the fade out of the popup.
const Duration resultPopupFade = Duration(milliseconds: 150);

/// Smallest width and height of the popup slot (it grows with the text scale),
/// at the right end of the lyrics panel.
const Size resultPopupSlot = Size(184, 76);

/// The popup slot: it keeps its size when empty, and shows the result and the
/// points of the last resolved line while [result] is not null. [visible] false
/// starts the fade out (with reduced motion the popup simply disappears). The
/// popup is not announced to a screen reader.
class ResultPopup extends StatelessWidget {
  const ResultPopup({
    required this.result,
    required this.visible,
    required this.reduceMotion,
    super.key,
  });

  final LineResult? result;
  final bool visible;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final current = result;
    Widget? popup;
    if (current != null) {
      final locale = Localizations.localeOf(context).toString();
      final gained = NumberFormat.decimalPattern(locale)
          .format(current.points + current.bonus);
      final plain = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          ResultChip(timing: current.timing, large: true),
          Text(
            AppLocalizations.of(context).popupPoints(gained),
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ],
      );
      popup = reduceMotion
          ? (visible ? plain : null)
          : TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: visible ? 1 : 0),
              duration: resultPopupFade,
              builder: (context, value, child) => Opacity(
                opacity: value,
                child: Transform.scale(scale: 0.8 + 0.2 * value, child: child),
              ),
              child: plain,
            );
    }
    return ExcludeSemantics(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: resultPopupSlot.width,
          maxWidth: resultPopupSlot.width,
          minHeight: resultPopupSlot.height,
        ),
        child: Align(
          alignment: Alignment.centerRight,
          heightFactor: 1,
          child: popup ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}
