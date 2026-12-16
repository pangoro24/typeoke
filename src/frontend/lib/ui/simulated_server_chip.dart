import 'package:material_ui/material_ui.dart';

import '../dev/simulated_scenarios.dart';
import '../dev/simulated_server.dart';
import '../l10n/app_localizations.dart';
import 'theme.dart';

/// The "Simulated server" indicator of development builds: a chip in
/// `tertiaryContainer` that opens the menu of scenarios the simulated server
/// answers with (ui-brief "Development-only simulated-server mode").
///
/// Only code behind `if (developmentBuild)` creates the server this chip needs,
/// so a release build never shows it.
class SimulatedServerChip extends StatefulWidget {
  const SimulatedServerChip({required this.server, super.key});

  final SimulatedServer server;

  @override
  State<SimulatedServerChip> createState() => _SimulatedServerChipState();
}

class _SimulatedServerChipState extends State<SimulatedServerChip> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final selected = widget.server.scenario;
    return MenuAnchor(
      menuChildren: [
        for (final scenario in SimulatedScenario.values)
          MenuItemButton(
            leadingIcon: Icon(
              scenario == selected ? Icons.check : null,
              size: 20,
            ),
            onPressed: () => setState(() => widget.server.scenario = scenario),
            child: Text(_scenarioLabel(l10n, scenario)),
          ),
      ],
      builder: (context, controller, _) => FocusRing(
        child: ActionChip(
          avatar: Icon(Icons.science, color: colors.onTertiaryContainer),
          label: Text(l10n.simulatedServer),
          labelStyle: TextStyle(color: colors.onTertiaryContainer),
          backgroundColor: colors.tertiaryContainer,
          side: BorderSide.none,
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
        ),
      ),
    );
  }
}

String _scenarioLabel(
  AppLocalizations l10n,
  SimulatedScenario scenario,
) => switch (scenario) {
  SimulatedScenario.freePlaysLeft => l10n.scenarioFreePlaysLeft,
  SimulatedScenario.freeNoPlays => l10n.scenarioFreeNoPlays,
  SimulatedScenario.pro30Days => l10n.scenarioPro30Days,
  SimulatedScenario.maxNearCeiling => l10n.scenarioMaxNearCeiling,
  SimulatedScenario.firstSignIn => l10n.scenarioFirstSignIn,
  SimulatedScenario.passwordReset => l10n.scenarioPasswordReset,
  SimulatedScenario.startDailyLimit => l10n.scenarioStartDailyLimit,
  SimulatedScenario.startSongNotResolved => l10n.scenarioStartSongNotResolved,
  SimulatedScenario.startPlanUnavailable => l10n.scenarioStartPlanUnavailable,
  SimulatedScenario.finishFailsThree => l10n.scenarioFinishFailsThree,
  SimulatedScenario.finishTooFast => l10n.scenarioFinishTooFast,
  SimulatedScenario.signInExpires => l10n.scenarioSignInExpires,
  SimulatedScenario.voucherInvalid => l10n.scenarioVoucherInvalid,
  SimulatedScenario.voucherAttempts => l10n.scenarioVoucherAttempts,
  SimulatedScenario.voucherNeedsConfirmation =>
    l10n.scenarioVoucherNeedsConfirmation,
  SimulatedScenario.deletionFailsOnce => l10n.scenarioDeletionFailsOnce,
};
