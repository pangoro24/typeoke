/// A dialog of the game screen that never covers the player (ADR 0004).
///
/// It takes the larger free area beside or below the player rectangle, and the
/// caller opens it with a transparent barrier. When the window leaves no such
/// area, the caller's `scrollPlayerAway` moves the page first.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Widest dialog: it fits beside the 640 px player of a 1280 px window.
const double _maxWidth = 560;

/// Least space in which the dialog can be used; its content scrolls.
const Size _minSpace = Size(200, 120);

/// The insets that keep a dialog of a [screen] off the [player], or null when
/// neither side nor the space below it is big enough.
EdgeInsets? _insetsBeside(Size screen, Rect player) {
  const gap = AppSpacing.md;
  final right = Size(
    screen.width - math.max(0, player.right) - 2 * gap,
    screen.height - 2 * gap,
  );
  final below = Size(
    screen.width - 2 * gap,
    screen.height - math.max(0, player.bottom) - 2 * gap,
  );
  bool fits(Size space) =>
      space.width >= _minSpace.width && space.height >= _minSpace.height;
  double area(Size space) => math.min(space.width, _maxWidth) * space.height;
  if (fits(right) && (!fits(below) || area(right) >= area(below))) {
    return EdgeInsets.fromLTRB(screen.width - gap - right.width, gap, gap, gap);
  }
  if (fits(below)) {
    return EdgeInsets.fromLTRB(
      gap,
      screen.height - gap - below.height,
      gap,
      gap,
    );
  }
  return null;
}

/// The body of such a dialog: [children] under each other, scrolling when the
/// free area is small. [player] reads the rectangle of the player.
class PlayerClearDialog extends StatefulWidget {
  const PlayerClearDialog({
    required this.player,
    required this.scrollPlayerAway,
    required this.label,
    required this.children,
    super.key,
  });

  final Rect? Function() player;
  final VoidCallback scrollPlayerAway;

  /// The name of the dialog for a screen reader.
  final String label;
  final List<Widget> children;

  @override
  State<PlayerClearDialog> createState() => _PlayerClearDialogState();
}

class _PlayerClearDialogState extends State<PlayerClearDialog> {
  late Rect? _player = widget.player();

  /// The page lays out before the next frame ends (first build or a resize):
  /// reads the player again and, with no room left, scrolls it away.
  void _follow(Size screen) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      var rect = widget.player();
      if (rect != null && _insetsBeside(screen, rect) == null) {
        widget.scrollPlayerAway();
        rect = widget.player();
      }
      if (rect != _player) setState(() => _player = rect);
    });
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    _follow(screen);
    final rect = _player;
    return Dialog(
      alignment: Alignment.bottomRight,
      insetPadding:
          (rect == null ? null : _insetsBeside(screen, rect)) ??
          const EdgeInsets.all(AppSpacing.md),
      constraints: const BoxConstraints(maxWidth: _maxWidth),
      child: Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: widget.label,
        child: IntrinsicWidth(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: widget.children,
            ),
          ),
        ),
      ),
    );
  }
}
