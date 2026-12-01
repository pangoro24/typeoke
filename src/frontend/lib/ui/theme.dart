/// Theme tokens of the application (ui-brief: palette, font, spacing, focus ring).
///
/// Task 5.5 creates the parts the song list needs; task 5.10 adds the tier
/// colors and the contrast test to this file.
library;

import 'package:material_ui/material_ui.dart';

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

  /// Maximum width of the song list.
  static const double listMaxWidth = 840;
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
    ).copyWith(
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
      ),
    );
  }
}

/// Draws the 2 px `primary` focus ring, offset 2 px, around [child] while any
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
          borderRadius: BorderRadius.circular(AppSpacing.md),
          border: Border.all(
            color: _focused ? color : const Color(0x00000000),
            width: 2,
          ),
        ),
        child: Padding(padding: const EdgeInsets.all(2), child: widget.child),
      ),
    );
  }
}
