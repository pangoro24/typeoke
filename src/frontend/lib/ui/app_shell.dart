import 'package:material_ui/material_ui.dart';

import '../dev/simulated_server.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'app_frame.dart';
import 'device_notice.dart';

/// Builds the screen of one destination.
typedef DestinationBuilder = Widget Function(
  BuildContext context,
  Destination destination,
);

/// The signed-in shell: the frame with the adaptive menu around the three
/// destinations.
///
/// A destination is built the first time it is shown and then kept, so
/// switching between them keeps each one's scroll position and loaded data and
/// has no transition (ui-brief "Menu", "Motion").
class AppShell extends StatefulWidget {
  const AppShell({
    required this.destination,
    required this.onSelect,
    required this.builder,
    required this.settings,
    required this.pointer,
    this.simulatedServer,
    super.key,
  });

  /// The destination in view.
  final Destination destination;

  /// Called when the player picks a destination in the menu.
  final ValueChanged<Destination> onSelect;

  final DestinationBuilder builder;
  final AppSettings settings;
  final PrimaryPointer pointer;

  /// The simulated server of a development build; null in a release build.
  final SimulatedServer? simulatedServer;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late final Set<Destination> _visited = {widget.destination};

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _visited.add(widget.destination);
  }

  String _title(AppLocalizations l10n) => switch (widget.destination) {
    Destination.play => l10n.navPlay,
    Destination.history => l10n.navHistory,
    Destination.account => l10n.navAccount,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppFrame(
      title: _title(l10n),
      settings: widget.settings,
      pointer: widget.pointer,
      simulatedServer: widget.simulatedServer,
      menu: AppMenu(selected: widget.destination, onSelect: widget.onSelect),
      child: IndexedStack(
        index: widget.destination.index,
        children: [
          for (final destination in Destination.values)
            _visited.contains(destination)
                ? KeyedSubtree(
                    key: ValueKey<Destination>(destination),
                    child: widget.builder(context, destination),
                  )
                : const SizedBox.shrink(),
        ],
      ),
    );
  }
}
