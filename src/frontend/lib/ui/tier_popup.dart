import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../scoring/models.dart';
import 'theme.dart';

/// Colors and shape of one tier (ui-brief "Tier palette"): fixed values, the
/// same in light and dark, each chip carrying its own text color. The tier is
/// always told by the icon and the name as well (requirement 16.2).
class TierStyle {
  const TierStyle({
    required this.fill,
    required this.onFill,
    required this.icon,
  });

  final Color fill;
  final Color onFill;
  final IconData icon;
}

const Color _darkText = Color(0xFF1D1B20);
const Color _lightText = Color(0xFFFFFFFF);

/// The style of [tier].
TierStyle tierStyle(Tier tier) => switch (tier) {
  Tier.perfect => const TierStyle(
    fill: Color(0xFFE8B923),
    onFill: _darkText,
    icon: Icons.star,
  ),
  Tier.great => const TierStyle(
    fill: Color(0xFF5FD4A0),
    onFill: _darkText,
    icon: Icons.done_all,
  ),
  Tier.good => const TierStyle(
    fill: Color(0xFFA9C4EE),
    onFill: _darkText,
    icon: Icons.check,
  ),
  Tier.ok => const TierStyle(
    fill: Color(0xFF4A4F57),
    onFill: _lightText,
    icon: Icons.remove,
  ),
  Tier.early => const TierStyle(
    fill: Color(0xFF8E3AA8),
    onFill: _lightText,
    icon: Icons.schedule,
  ),
  Tier.miss => const TierStyle(
    fill: Color(0xFFA3290A),
    onFill: _lightText,
    icon: Icons.close,
  ),
};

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
    final style = tierStyle(tier);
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
