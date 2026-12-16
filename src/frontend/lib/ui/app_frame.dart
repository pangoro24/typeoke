import 'package:material_ui/material_ui.dart';

import '../dev/simulated_server.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'app_bar_controls.dart';
import 'device_notice.dart';
import 'theme.dart';

/// The share of the window height the controls strip of a narrow window may
/// take before it scrolls.
const double _stripHeightShare = 0.2;

/// The three destinations of a signed-in player (requirement 14.3).
enum Destination { play, history, account }

/// Window width from which the menu is a side menu with icons and names.
const double sideMenuMinWidth = 840;

/// Window width from which the menu is a rail instead of a bottom bar.
const double railMinWidth = 600;

/// The menu of the signed-in screens: the destination in view and what happens
/// when another is chosen.
class AppMenu {
  const AppMenu({required this.selected, required this.onSelect});

  final Destination selected;
  final ValueChanged<Destination> onSelect;
}

/// The frame of every screen except the game: app bar with the screen title,
/// Language, Reduce motion and (development) the Simulated server chip; the
/// device notice; and, when [menu] is given, the adaptive menu (side menu at
/// 840 px and wider, rail from 600 px, bottom bar under it).
///
/// The Tab order is set with explicit orders: the device notice 0 (by
/// `DeviceNoticeHost`), the menu 1, the app bar controls 2 (in the bar or, on a
/// narrow window, in the strip under it) and the content 3.
class AppFrame extends StatelessWidget {
  const AppFrame({
    required this.title,
    required this.settings,
    required this.pointer,
    required this.child,
    this.menu,
    this.simulatedServer,
    super.key,
  });

  final String title;
  final AppSettings settings;
  final PrimaryPointer pointer;
  final Widget child;

  /// Null on the sign-in screens: signed out there is no menu (14.1).
  final AppMenu? menu;

  /// The simulated server of a development build; null in a release build.
  final SimulatedServer? simulatedServer;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final controlsInBar = width >= sideMenuMinWidth;
    final controls = AppBarControls(
      settings: settings,
      simulatedServer: simulatedServer,
    );
    final menu = this.menu;
    final bottomBar = menu != null && width < railMinWidth;
    final sideBar = menu != null && !bottomBar;
    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(secondary: ReadingOrderTraversalPolicy()),
      child: Scaffold(
        appBar: _OrderedAppBar(
          AppBar(
            title: Semantics(header: true, child: Text(title)),
            actions: controlsInBar
                ? [controls, const SizedBox(width: AppSpacing.md)]
                : null,
          ),
        ),
        bottomNavigationBar: bottomBar
            ? FocusTraversalOrder(
                order: const NumericFocusOrder(1),
                child: _MenuBar(menu: menu),
              )
            : null,
        body: DeviceNoticeHost(
          settings: settings,
          pointer: pointer,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (sideBar)
                FocusTraversalOrder(
                  order: const NumericFocusOrder(1),
                  child: _MenuRail(
                    menu: menu,
                    extended: width >= sideMenuMinWidth,
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!controlsInBar)
                      FocusTraversalOrder(
                        order: const NumericFocusOrder(2),
                        // At large text the strip scrolls inside a share of
                        // the height, so the content keeps room.
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight:
                                MediaQuery.sizeOf(context).height *
                                _stripHeightShare,
                          ),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                              vertical: AppSpacing.sm,
                            ),
                            child: controls,
                          ),
                        ),
                      ),
                    Expanded(
                      child: FocusTraversalOrder(
                        order: const NumericFocusOrder(3),
                        child: child,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The app bar with Tab order 2, after the menu (1) and the device notice (0).
class _OrderedAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _OrderedAppBar(this.bar);

  final AppBar bar;

  @override
  Size get preferredSize => bar.preferredSize;

  @override
  Widget build(BuildContext context) =>
      FocusTraversalOrder(order: const NumericFocusOrder(2), child: bar);
}

({IconData icon, String label}) _describe(
  AppLocalizations l10n,
  Destination destination,
) => switch (destination) {
  Destination.play => (icon: Icons.play_circle, label: l10n.navPlay),
  Destination.history => (icon: Icons.history, label: l10n.navHistory),
  Destination.account => (icon: Icons.account_circle, label: l10n.navAccount),
};

class _MenuRail extends StatelessWidget {
  const _MenuRail({required this.menu, required this.extended});

  final AppMenu menu;

  /// True for the side menu (names beside the icons).
  final bool extended;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return NavigationRail(
      extended: extended,
      labelType: extended
          ? NavigationRailLabelType.none
          : NavigationRailLabelType.all,
      selectedIndex: menu.selected.index,
      onDestinationSelected: (index) =>
          menu.onSelect(Destination.values[index]),
      destinations: [
        for (final destination in Destination.values)
          NavigationRailDestination(
            icon: Icon(_describe(l10n, destination).icon),
            label: Text(_describe(l10n, destination).label),
          ),
      ],
    );
  }
}

class _MenuBar extends StatelessWidget {
  const _MenuBar({required this.menu});

  final AppMenu menu;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return NavigationBar(
      selectedIndex: menu.selected.index,
      onDestinationSelected: (index) =>
          menu.onSelect(Destination.values[index]),
      destinations: [
        for (final destination in Destination.values)
          NavigationDestination(
            icon: Icon(_describe(l10n, destination).icon),
            label: _describe(l10n, destination).label,
          ),
      ],
    );
  }
}
