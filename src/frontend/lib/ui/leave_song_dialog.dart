import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'player_clear_dialog.dart';
import 'theme.dart';

/// Key the tests use to find the dialog.
const Key leaveSongDialogKey = ValueKey<String>('leave-song-dialog');

/// "Leave this song?" during a play (requirement 16.6), or "Leave without
/// saving?" over results whose log is still to be sent ([unsentResult], 16.5).
/// True only when the player chose to leave; Esc and a tap outside stay.
///
/// Nothing may cover the player (ADR 0004): see [PlayerClearDialog].
Future<bool> showLeaveSongDialog(
  BuildContext context, {
  required Rect? Function() player,
  required VoidCallback scrollPlayerAway,
  bool unsentResult = false,
}) async {
  final leave = await showDialog<bool>(
    context: context,
    barrierColor: Colors.transparent,
    builder: (context) {
      final l10n = AppLocalizations.of(context);
      final title = unsentResult ? l10n.leaveUnsentTitle : l10n.leaveTitle;
      return PlayerClearDialog(
        key: leaveSongDialogKey,
        player: player,
        scrollPlayerAway: scrollPlayerAway,
        label: title,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(unsentResult ? l10n.leaveUnsentBody : l10n.leaveBody),
          const SizedBox(height: AppSpacing.lg),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: AppSpacing.sm,
            overflowSpacing: AppSpacing.sm,
            children: [
              FocusRing(
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(l10n.leaveSong),
                ),
              ),
              FocusRing(
                child: FilledButton(
                  autofocus: true,
                  onPressed: () => Navigator.of(context).pop(false),
                  child: Text(unsentResult ? l10n.stay : l10n.keepPlaying),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
  return leave ?? false;
}
