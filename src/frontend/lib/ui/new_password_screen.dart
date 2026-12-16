import 'package:flutter/services.dart' show TextInput;
import 'package:material_ui/material_ui.dart';

import '../app/app_session.dart';
import '../auth/credential_forms.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'auth_parts.dart';
import 'theme.dart';

/// Choose your password: the step after a first sign-in with a temporary
/// password (requirement 2.3; ui-brief "Sign in, new password and reset").
///
/// The temporary step lives in memory only: a reload starts over at Sign in.
class NewPasswordScreen extends StatefulWidget {
  const NewPasswordScreen({
    required this.session,
    required this.settings,
    required this.onBack,
    super.key,
  });

  /// Key the tests use to find the screen.
  static const Key screenKey = ValueKey<String>('screen-new-password');

  final AppSession session;
  final AppSettings settings;

  /// Goes back to Sign in, discarding the step.
  final VoidCallback onBack;

  @override
  State<NewPasswordScreen> createState() => _NewPasswordScreenState();
}

class _NewPasswordScreenState extends State<NewPasswordScreen> {
  late final NewPasswordForm _form = NewPasswordForm(widget.session);
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  final FocusNode _passwordFocus = FocusNode();
  final FocusNode _confirmFocus = FocusNode();

  @override
  void dispose() {
    _form.dispose();
    _password.dispose();
    _confirm.dispose();
    _passwordFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_form.busy) return;
    final saved = await _form.submit(_password.text, _confirm.text);
    if (!mounted) return;
    if (saved) return TextInput.finishAutofillContext();
    _password.clear();
    _confirm.clear();
    _passwordFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: _form,
      builder: (context, _) {
        final outcome = _form.outcome;
        final problem = _form.mismatch
            ? l10n.authPasswordsDoNotMatch
            : outcome == null
            ? null
            : authOutcomeText(l10n, outcome);
        return AuthCard(
          key: NewPasswordScreen.screenKey,
          title: l10n.newPasswordTitle,
          children: [
            Text(
              l10n.newPasswordIntro,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            PasswordField(
              controller: _password,
              focusNode: _passwordFocus,
              autofocus: true,
              enabled: !_form.busy,
              label: l10n.newPasswordLabel,
              helperText: l10n.authPasswordPolicy,
              autofillHint: AutofillHints.newPassword,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _confirmFocus.requestFocus(),
            ),
            PasswordField(
              controller: _confirm,
              focusNode: _confirmFocus,
              enabled: !_form.busy,
              label: l10n.confirmPasswordLabel,
              autofillHint: AutofillHints.newPassword,
              onSubmitted: (_) => _submit(),
            ),
            if (problem != null) AuthProblem(text: problem),
            Align(
              alignment: Alignment.centerRight,
              child: FocusRing(
                child: FilledButton(
                  onPressed: _form.busy ? null : _submit,
                  child: ActionLabel(
                    text: l10n.savePasswordAndSignIn,
                    busyText: l10n.savingPassword,
                    busy: _form.busy,
                    reduceMotion: reducedMotion(context, widget.settings),
                  ),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FocusRing(
                child: TextButton(
                  onPressed: _form.busy ? null : widget.onBack,
                  child: Text(l10n.backToSignIn),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
