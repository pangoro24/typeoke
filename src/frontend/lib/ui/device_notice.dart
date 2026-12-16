/// The "best on desktop" notice (requirement 16.6, A28).
///
/// It shows above every screen, never over it, while the window is smaller than
/// 1280 x 720 CSS pixels or the primary pointer is coarse, until the player
/// presses "Continue anyway" (in memory only: a reload shows it again).
library;

import 'package:material_ui/material_ui.dart';

import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'theme.dart';

/// Smallest window the game is designed for, in CSS pixels.
const Size desktopMinViewport = Size(1280, 720);

/// The share of the window height the notice may take before it scrolls.
const double _noticeHeightShare = 0.3;

/// The primary pointer of the device, behind an interface so widget tests never
/// touch the browser. The browser implementation lives in
/// `player/browser_pointer.dart` (`package:web`).
abstract interface class PrimaryPointer {
  /// True when the primary pointer is coarse (a finger on a touch screen).
  bool get isCoarse;
}

/// A fine primary pointer (a mouse), the default of tests.
class FinePointer implements PrimaryPointer {
  const FinePointer();

  @override
  bool get isCoarse => false;
}

/// Whether the notice applies to a window of [viewport] with this pointer.
bool deviceNoticeApplies(Size viewport, {required bool coarsePointer}) =>
    coarsePointer ||
    viewport.width < desktopMinViewport.width ||
    viewport.height < desktopMinViewport.height;

/// Lays the notice (when it applies and is not dismissed) above [child], inside
/// the page so the keyboard reaches it (each route is its own focus scope); the
/// notice takes its own height, so the screen below moves down and nothing is
/// drawn over it, the player rectangle included.
class DeviceNoticeHost extends StatelessWidget {
  const DeviceNoticeHost({
    required this.settings,
    required this.pointer,
    required this.child,
    super.key,
  });

  final AppSettings settings;
  final PrimaryPointer pointer;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!settings.deviceNoticeDismissed &&
              deviceNoticeApplies(viewport, coarsePointer: pointer.isCoarse))
            FocusTraversalOrder(
              order: const NumericFocusOrder(0),
              // At large text the notice scrolls inside a share of the height,
              // so the screen below keeps room.
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: viewport.height * _noticeHeightShare,
                ),
                child: SingleChildScrollView(
                  child: _DeviceNotice(
                    onContinue: settings.dismissDeviceNotice,
                  ),
                ),
              ),
            ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _DeviceNotice extends StatelessWidget {
  const _DeviceNotice({required this.onContinue});

  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Semantics(
          liveRegion: true,
          container: true,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline,
                      color: colors.onSecondaryContainer,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(
                      child: Text(
                        l10n.deviceNotice,
                        style: TextStyle(color: colors.onSecondaryContainer),
                      ),
                    ),
                  ],
                ),
              ),
              FocusRing(
                child: FilledButton(
                  onPressed: onContinue,
                  child: Text(l10n.continueAnyway),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
