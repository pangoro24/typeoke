import 'package:material_ui/material_ui.dart';

import '../dev/simulated_server.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'simulated_server_chip.dart';
import 'theme.dart';

/// The controls every screen but the game carries in its app bar: Language,
/// Reduce motion and, in a development build with the simulated server, its
/// chip (ui-brief "Menu").
///
/// The controls wrap onto a second line when the window is narrow.
class AppBarControls extends StatelessWidget {
  const AppBarControls({
    required this.settings,
    this.simulatedServer,
    super.key,
  });

  final AppSettings settings;

  /// The simulated server of a development build; null in a release build,
  /// which has no chip.
  final SimulatedServer? simulatedServer;

  @override
  Widget build(BuildContext context) {
    final server = simulatedServer;
    return Wrap(
      spacing: AppSpacing.lg,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        LanguageSwitch(
          settings: settings,
          reduceMotion: reducedMotion(context, settings),
        ),
        ReduceMotionSwitch(
          settings: settings,
          locked: MediaQuery.disableAnimationsOf(context),
          reduceMotion: reducedMotion(context, settings),
        ),
        if (server != null) SimulatedServerChip(server: server),
      ],
    );
  }
}

/// The English / Español switch.
class LanguageSwitch extends StatelessWidget {
  const LanguageSwitch({
    required this.settings,
    required this.reduceMotion,
    super.key,
  });

  final AppSettings settings;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      container: true,
      label: l10n.languageLabel,
      // A Wrap, so the label and the switch stack when the window is narrow and
      // the text is large.
      child: Wrap(
        spacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ExcludeSemantics(child: Text(l10n.languageLabel)),
          FocusRing(
            child: SegmentedButton<AppLanguage>(
              style: reduceMotion
                  ? const ButtonStyle(splashFactory: NoSplash.splashFactory)
                  : null,
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: AppLanguage.en,
                  label: Text(l10n.languageEnglish),
                ),
                ButtonSegment(
                  value: AppLanguage.es,
                  label: Text(l10n.languageSpanish),
                ),
              ],
              selected: {settings.language},
              onSelectionChanged: (selection) =>
                  settings.language = selection.single,
            ),
          ),
        ],
      ),
    );
  }
}

/// The in-app reduced-motion switch, locked on when the system asks for it.
class ReduceMotionSwitch extends StatelessWidget {
  const ReduceMotionSwitch({
    required this.settings,
    required this.locked,
    required this.reduceMotion,
    super.key,
  });

  final AppSettings settings;
  final bool locked;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MergeSemantics(
      child: Wrap(
        spacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(l10n.reduceMotion),
          FocusRing(
            child: Switch(
              value: locked || settings.reduceMotion,
              overlayColor: reduceMotion ? noPressRipple : null,
              onChanged: locked
                  ? null
                  : (value) => settings.reduceMotion = value,
            ),
          ),
        ],
      ),
    );
  }
}
