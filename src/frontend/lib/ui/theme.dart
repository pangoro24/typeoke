/// Theme tokens of the application (ui-brief: palette, tier colors, font,
/// spacing, focus ring, reduced motion).
library;

import 'package:material_ui/material_ui.dart';

import '../game/app_settings.dart';
import '../scoring/models.dart';

/// Brand seed color: every role is derived from it with `ColorScheme.fromSeed`.
const Color kBrandSeed = Color(0xFF6750A4);

/// Bundled font family declared in `pubspec.yaml` (no font is fetched).
const String kFontFamily = 'Roboto';

/// 4-point spacing scale.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;

  /// Maximum width of the lists and forms of the signed-in screens.
  static const double listMaxWidth = 840;
}

/// The focus ring every control shows while it has the keyboard (ui-brief
/// "Keyboard and focus order"): 2 px in `primary`, offset 2 px.
abstract final class AppFocus {
  static const double width = 2;
  static const double offset = 2;

  /// Corner radius of the ring around a control.
  static const double radius = AppSpacing.md;

  /// Corner radius of the ring around a field or a list box.
  static const double boxRadius = AppSpacing.sm;
}

/// Reduced motion is one value: the operating system asks for it (Flutter web
/// maps `prefers-reduced-motion` to `disableAnimations`) or the in-app switch is
/// on (requirement 16.3, A23).
bool reducedMotion(BuildContext context, AppSettings settings) =>
    MediaQuery.disableAnimationsOf(context) || settings.reduceMotion;

/// Overlay of a switch that shows hover and focus but no press ripple, for
/// reduced motion (ui-brief "Motion").
final WidgetStateProperty<Color?> noPressRipple =
    WidgetStateProperty.resolveWith<Color?>(
      (states) =>
          states.contains(WidgetState.pressed) ? const Color(0x00000000) : null,
    );

/// Colors and shape of one tier: fixed values, the same in light and dark, each
/// chip carrying its own text color. The tier is always told by the icon and the
/// name as well (requirement 16.2).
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

/// The tier palette (ui-brief "Tier palette"), a theme extension so it never
/// follows the seed. Fills run over the whole lightness range, so tiers stay
/// apart under protanopia, deuteranopia and tritanopia.
@immutable
class TierPalette extends ThemeExtension<TierPalette> {
  const TierPalette();

  static const Color _darkText = Color(0xFF1D1B20);
  static const Color _lightText = Color(0xFFFFFFFF);

  /// Every tier, in the order of the brief.
  static const Map<Tier, TierStyle> styles = {
    Tier.perfect: TierStyle(
      fill: Color(0xFFE8B923),
      onFill: _darkText,
      icon: Icons.star,
    ),
    Tier.great: TierStyle(
      fill: Color(0xFF5FD4A0),
      onFill: _darkText,
      icon: Icons.done_all,
    ),
    Tier.good: TierStyle(
      fill: Color(0xFFA9C4EE),
      onFill: _darkText,
      icon: Icons.check,
    ),
    Tier.ok: TierStyle(
      fill: Color(0xFF4A4F57),
      onFill: _lightText,
      icon: Icons.remove,
    ),
    Tier.early: TierStyle(
      fill: Color(0xFF8E3AA8),
      onFill: _lightText,
      icon: Icons.schedule,
    ),
    Tier.miss: TierStyle(
      fill: Color(0xFFA3290A),
      onFill: _lightText,
      icon: Icons.close,
    ),
  };

  /// The style of [tier].
  TierStyle styleOf(Tier tier) => styles[tier]!;

  /// The palette of the theme in [context].
  static TierPalette of(BuildContext context) =>
      Theme.of(context).extension<TierPalette>() ?? const TierPalette();

  @override
  TierPalette copyWith() => this;

  @override
  TierPalette lerp(ThemeExtension<TierPalette>? other, double t) => this;
}

/// Light and dark themes, both from the one seed.
abstract final class AppTheme {
  static ThemeData light() => _build(Brightness.light);

  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: kBrandSeed,
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: scheme,
      fontFamily: kFontFamily,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      extensions: const [TierPalette()],
    ).copyWith(
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
      ),
    );
  }
}

/// Draws the `primary` focus ring (see [AppFocus]), around [child] while any
/// control inside it has focus. The space of the ring is always reserved so the
/// layout does not move when the focus changes.
class FocusRing extends StatefulWidget {
  const FocusRing({required this.child, super.key});

  final Widget child;

  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (value) => setState(() => _focused = value),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppFocus.radius),
          border: Border.all(
            color: _focused ? color : const Color(0x00000000),
            width: AppFocus.width,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppFocus.offset),
          child: widget.child,
        ),
      ),
    );
  }
}
