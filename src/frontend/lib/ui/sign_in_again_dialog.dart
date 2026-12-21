import 'package:flutter/services.dart' show TextInput;
import 'package:material_ui/material_ui.dart';

import '../app/app_session.dart';
import '../auth/credential_forms.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'auth_parts.dart';
import 'player_clear_dialog.dart';
import 'theme.dart';

/// Key the tests use to find the dialog.
const Key signInAgainDialogKey = ValueKey<String>('sign-in-again-dialog');

/// How the player left "Sign in again"; null (Esc, Back, a tap outside) is
/// like Cancel.
enum SignInAgainChoice {
  signedIn,
  signOut,

  /// The service asks for a password reset: it needs the Sign in screen.
  resetRequired,
}

/// "Sign in again" over the current screen (requirement 14.6): the sign-in
/// expired while a result waits to be sent. It cannot be closed while the
/// sign-in runs, and it never covers the player (see [PlayerClearDialog]).
Future<SignInAgainChoice?> showSignInAgainDialog(
  BuildContext context, {
  required AppSession session,
  required AppSettings settings,
  required Rect? Function() player,
  required VoidCallback scrollPlayerAway,
}) => showDialog<SignInAgainChoice>(
  context: context,
  barrierColor: Colors.transparent,
  builder: (_) => _SignInAgainDialog(
    session: session,
    settings: settings,
    player: player,
    scrollPlayerAway: scrollPlayerAway,
  ),
);

class _SignInAgainDialog extends StatefulWidget {
  const _SignInAgainDialog({
    required this.session,
    required this.settings,
    required this.player,
    required this.scrollPlayerAway,
  });

  final AppSession session;
  final AppSettings settings;
  final Rect? Function() player;
  final VoidCallback scrollPlayerAway;

  @override
  State<_SignInAgainDialog> createState() => _SignInAgainDialogState();
}

class _SignInAgainDialogState extends State<_SignInAgainDialog> {
  late final SignInForm _form = SignInForm(widget.session);
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final FocusNode _emailFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();

  @override
  void dispose() {
    _form.dispose();
    _email.dispose();
    _password.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_form.busy) return;
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      _form.markMissing();
      return (_email.text.trim().isEmpty ? _emailFocus : _passwordFocus)
          .requestFocus();
    }
    final result = await _form.submit(_email.text, _password.text);
    if (!mounted) return;
    _password.clear();
    switch (result) {
      case SignInResult.failed:
        _passwordFocus.requestFocus();
      case SignInResult.signedIn:
        TextInput.finishAutofillContext();
        Navigator.of(context).pop(SignInAgainChoice.signedIn);
      case SignInResult.resetRequired:
        Navigator.of(context).pop(SignInAgainChoice.resetRequired);
      case SignInResult.newPassword:
        // The router takes the player to the new-password step.
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _form,
      builder: (context, _) {
        final outcome = _form.outcome;
        final problem = _form.missing
            ? l10n.authFieldsRequired
            : outcome == null
            ? null
            : authOutcomeText(l10n, outcome);
        return PopScope(
          canPop: !_form.busy,
          child: PlayerClearDialog(
            key: signInAgainDialogKey,
            player: widget.player,
            scrollPlayerAway: widget.scrollPlayerAway,
            label: l10n.sessionExpiredTitle,
            children: [
              AutofillGroup(
                // Leaving without a success must not offer to save anything.
                onDisposeAction: AutofillContextAction.cancel,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: authCardMaxWidth),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          l10n.sessionExpiredTitle,
                          style: theme.textTheme.headlineSmall,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text(l10n.signInAgainBody),
                      const SizedBox(height: AppSpacing.md),
                      TextField(
                        controller: _email,
                        focusNode: _emailFocus,
                        autofocus: true,
                        enabled: !_form.busy,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        autofillHints: const [
                          AutofillHints.username,
                          AutofillHints.email,
                        ],
                        autocorrect: false,
                        enableSuggestions: false,
                        onSubmitted: (_) => _passwordFocus.requestFocus(),
                        decoration: InputDecoration(
                          labelText: l10n.emailLabel,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      PasswordField(
                        controller: _password,
                        focusNode: _passwordFocus,
                        enabled: !_form.busy,
                        label: l10n.passwordLabel,
                        autofillHint: AutofillHints.password,
                        onSubmitted: (_) => _submit(),
                      ),
                      if (problem != null) ...[
                        const SizedBox(height: AppSpacing.sm),
                        AuthProblem(text: problem),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: AppSpacing.sm,
                overflowSpacing: AppSpacing.sm,
                children: [
                  FocusRing(
                    child: TextButton(
                      onPressed: _form.busy
                          ? null
                          : () =>
                                Navigator.of(context)
                                    .pop(SignInAgainChoice.signOut),
                      child: Text(l10n.signOut),
                    ),
                  ),
                  FocusRing(
                    child: FilledButton(
                      onPressed: _form.busy ? null : _submit,
                      child: ActionLabel(
                        text: l10n.signInAction,
                        busyText: l10n.signingIn,
                        busy: _form.busy,
                        reduceMotion: reducedMotion(context, widget.settings),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
