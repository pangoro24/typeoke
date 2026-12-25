/// Theme tokens of the application (ui-brief: palette, result colors, font,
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

/// The look of one line result: the fill of its chip, the text and icon color
/// on it and the icon. The result is always told by the icon and the name too.
class ResultStyle {
  const ResultStyle({
    required this.fill,
    required this.onFill,
    required this.icon,
  });

  final Color fill;
  final Color onFill;
  final IconData icon;
}

/// The fill of a wrong or forgotten letter, and of a MISS. Fixed: these colors
/// never follow the seed.
const Color wrongLetterFill = Color(0xFFA3290A);

/// The text on [wrongLetterFill].
const Color wrongLetterText = Color(0xFFFFFFFF);

/// The three results. Fills far apart in lightness, so they stay apart under
/// the three forms of color blindness.
const Map<Timing, ResultStyle> resultStyles = {
  Timing.onTime: ResultStyle(
    fill: Color(0xFF5FD4A0),
    onFill: Color(0xFF1D1B20),
    icon: Icons.check,
  ),
  Timing.late: ResultStyle(
    fill: Color(0xFFA9C4EE),
    onFill: Color(0xFF1D1B20),
    icon: Icons.schedule,
  ),
  Timing.miss: ResultStyle(
    fill: wrongLetterFill,
    onFill: wrongLetterText,
    icon: Icons.close,
  ),
};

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
