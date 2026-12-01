import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../scoring/models.dart';
import 'theme.dart';

/// The localized name of [tier] (the names stay in capitals in both languages).
String tierName(AppLocalizations l10n, Tier tier) => switch (tier) {
  Tier.perfect => l10n.tierPerfect,
  Tier.great => l10n.tierGreat,
  Tier.good => l10n.tierGood,
  Tier.ok => l10n.tierOk,
  Tier.early => l10n.tierEarly,
  Tier.miss => l10n.tierMiss,
};

/// A filled pill with a 1 px outline border, the tier icon and the tier name.
class TierChip extends StatelessWidget {
  const TierChip({required this.tier, this.large = false, super.key});

  final Tier tier;

  /// The bigger chip of the popup.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = TierPalette.of(context).styleOf(tier);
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
            Text(
              tierName(AppLocalizations.of(context), tier),
              style: text?.copyWith(
                color: style.onFill,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How long a popup stays in total (A27).
const Duration tierPopupDuration = Duration(milliseconds: 800);

/// Length of the fade in and of the fade out of the popup.
const Duration tierPopupFade = Duration(milliseconds: 150);

/// Smallest width and height of the popup slot (it grows with the text scale), at the right end of the lyrics panel.
const Size tierPopupSlot = Size(184, 44);

/// The popup slot: it keeps its size when empty, and shows the tier of the last
/// resolved word while [tier] is not null. [visible] false starts the fade out
/// (with reduced motion the popup simply disappears, requirement 16.3). The
/// popup is not announced to a screen reader (one per word is too noisy).
class TierPopup extends StatelessWidget {
  const TierPopup({
    required this.tier,
    required this.visible,
    required this.reduceMotion,
    super.key,
  });

  final Tier? tier;
  final bool visible;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final current = tier;
    Widget? chip;
    if (current != null) {
      final plain = TierChip(tier: current, large: true);
      chip = reduceMotion
          ? (visible ? plain : null)
          : TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: visible ? 1 : 0),
              duration: tierPopupFade,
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
          minWidth: tierPopupSlot.width,
          minHeight: tierPopupSlot.height,
        ),
        child: Align(
          alignment: Alignment.centerRight,
          child: chip ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}
