import 'package:material_ui/material_ui.dart';

import '../account/account_controller.dart';
import '../l10n/app_localizations.dart';
import 'account_text.dart';
import 'auth_parts.dart';
import 'theme.dart';

/// Opens the delete account dialog (requirements 10.1, 10.3, 10.4). True when
/// the server deleted the account; the caller then ends the session.
///
/// The dialog cannot be closed while the deletion runs.
Future<bool> showDeleteAccountDialog(
  BuildContext context, {
  required AccountController controller,
  required bool reduceMotion,
}) async {
  final done = await showDialog<bool>(
    context: context,
    builder: (_) =>
        DeleteAccountDialog(controller: controller, reduceMotion: reduceMotion),
  );
  return done ?? false;
}

/// Whether [typed] is the confirmation [word]: spaces around it and letter case
/// are ignored (question 3 of the brief).
bool isDeleteWord(String typed, String word) =>
    typed.trim().toLowerCase() == word.toLowerCase();

/// "Delete your account?": what is lost, the typed word, and the states of the
/// deletion (ui-brief "Account").
class DeleteAccountDialog extends StatefulWidget {
  const DeleteAccountDialog({
    required this.controller,
    required this.reduceMotion,
    super.key,
  });

  /// Key the tests use to find the dialog.
  static const Key dialogKey = ValueKey<String>('delete-account-dialog');

  final AccountController controller;
  final bool reduceMotion;

  @override
  State<DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<DeleteAccountDialog> {
  final TextEditingController _word = TextEditingController();
  final FocusNode _wordFocus = FocusNode();
  bool _mismatch = false;

  @override
  void dispose() {
    _word.dispose();
    _wordFocus.dispose();
    super.dispose();
  }

  Future<void> _delete(String expected) async {
    final controller = widget.controller;
    if (controller.deleting) return;
    if (!isDeleteWord(_word.text, expected)) {
      setState(() => _mismatch = true);
      _wordFocus.requestFocus();
      return;
    }
    setState(() => _mismatch = false);
    final deleted = await controller.deleteAccount();
    if (deleted && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final word = l10n.deleteWord;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final deleting = widget.controller.deleting;
        final failed = widget.controller.deleteFailed;
        return PopScope(
          canPop: !deleting,
          child: AlertDialog(
            key: DeleteAccountDialog.dialogKey,
            scrollable: true,
            title: Semantics(header: true, child: Text(l10n.deleteTitle)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final loss in [
                  l10n.deleteLossPlan,
                  l10n.deleteLossHistory,
                  l10n.deleteLossTotal,
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            Icons.remove,
                            size: 16,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(child: Text(loss)),
                      ],
                    ),
                  ),
                const SizedBox(height: AppSpacing.sm),
                Text(l10n.deleteCannotUndo, style: theme.textTheme.titleSmall),
                const SizedBox(height: AppSpacing.md),
                TextField(
                  controller: _word,
                  focusNode: _wordFocus,
                  enabled: !deleting,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) {
                    if (_mismatch) setState(() => _mismatch = false);
                  },
                  onSubmitted: (_) => _delete(word),
                  decoration: InputDecoration(
                    labelText: l10n.deleteTypeWord,
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_mismatch) ...[
                  const SizedBox(height: AppSpacing.sm),
                  AuthProblem(text: l10n.deleteWordMismatch),
                ],
                if (deleting) ...[
                  const SizedBox(height: AppSpacing.sm),
                  AuthNotice(text: l10n.deleting),
                ] else if (failed) ...[
                  const SizedBox(height: AppSpacing.sm),
                  AuthProblem(
                    text: accountProblemText(
                      l10n,
                      widget.controller.deleteProblem ??
                          AccountProblem.deletionIncomplete,
                      resetsAt: null,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  AuthNotice(text: l10n.deleteWaitNote),
                ],
              ],
            ),
            actions: [
              FocusRing(
                child: TextButton(
                  autofocus: true,
                  onPressed: deleting
                      ? null
                      : () => Navigator.of(context).pop(false),
                  child: Text(l10n.cancel),
                ),
              ),
              FocusRing(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.error,
                    foregroundColor: colors.onError,
                  ),
                  onPressed: deleting ? null : () => _delete(word),
                  child: ActionLabel(
                    text: failed ? l10n.tryAgain : l10n.deleteAccount,
                    busyText: l10n.deleteAccount,
                    busy: deleting,
                    reduceMotion: widget.reduceMotion,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
