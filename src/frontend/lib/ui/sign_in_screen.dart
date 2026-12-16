import 'package:flutter/services.dart' show TextInput;
import 'package:material_ui/material_ui.dart';

import '../app/app_session.dart';
import '../auth/credential_forms.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'auth_parts.dart';
import 'theme.dart';

/// Sign in (requirements 2.3, 14.1, 14.2, 14.7; ui-brief "Sign in, new password
/// and reset").
///
/// The simulated server of a development build hands over [exampleEmail]: the
/// email field starts with it and the card shows the hint of the simulated
/// server. A release build never gets one, so neither text is built.
class SignInScreen extends StatefulWidget {
  const SignInScreen({
    required this.session,
    required this.settings,
    required this.onForgotPassword,
    this.exampleEmail,
    super.key,
  });

  /// Key the tests use to find the screen.
  static const Key screenKey = ValueKey<String>('screen-sign-in');

  final AppSession session;
  final AppSettings settings;

  /// Opens Reset password (from "Forgot password?" or when the service asks for
  /// a reset during the sign-in).
  final VoidCallback onForgotPassword;

  /// The email of the simulated server's example account; null in a release
  /// build.
  final String? exampleEmail;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  late final SignInForm _form = SignInForm(widget.session);
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final FocusNode _emailFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();
  SignInNotice? _notice;

  @override
  void initState() {
    super.initState();
    _email.text = widget.exampleEmail ?? '';
    _takeHints();
    widget.session.addListener(_takeHints);
  }

  /// Reads the banner and the email the session holds for this screen, once.
  void _takeHints() {
    final session = widget.session;
    final notice = session.notice;
    final email = session.signInEmail;
    if (notice == null && email == null) return;
    session.clearSignInHints();
    if (email != null) _email.text = email;
    if (!mounted) {
      _notice = notice;
      return;
    }
    setState(() => _notice = notice);
    if (email != null) {
      // The screen may still sit under Reset password: ask for the focus once
      // it is laid out.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _passwordFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_takeHints);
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
    setState(() => _notice = null);
    final result = await _form.submit(_email.text, _password.text);
    if (!mounted) return;
    switch (result) {
      case SignInResult.failed:
        // The typed email stays; the password is cleared (requirement 14.2).
        _password.clear();
        _passwordFocus.requestFocus();
      case SignInResult.resetRequired:
        _password.clear();
        widget.onForgotPassword();
      case SignInResult.signedIn:
        TextInput.finishAutofillContext();
        _password.clear();
      case SignInResult.newPassword:
        _password.clear();
    }
  }

  String _noticeText(AppLocalizations l10n, SignInNotice notice) =>
      switch (notice) {
        SignInNotice.signedOut => l10n.signedOutBanner,
        SignInNotice.accountDeleted => l10n.accountDeletedBanner,
        SignInNotice.passwordChanged => l10n.passwordChangedBanner,
        SignInNotice.expired => l10n.signInExpiredBanner,
        SignInNotice.accountBeingDeleted => l10n.accountBeingDeletedBanner,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final notice = _notice;
    final example = widget.exampleEmail;
    final prefilled = _email.text.isNotEmpty;
    return ListenableBuilder(
      listenable: _form,
      builder: (context, _) {
        final outcome = _form.outcome;
        return AuthCard(
          key: SignInScreen.screenKey,
          title: l10n.signInTitle,
          children: [
            Text(
              l10n.signInInviteOnly,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (notice != null) AuthNotice(text: _noticeText(l10n, notice)),
            if (example != null)
              Text(
                l10n.simulatedHint,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            TextField(
              controller: _email,
              focusNode: _emailFocus,
              autofocus: !prefilled,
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
            PasswordField(
              controller: _password,
              focusNode: _passwordFocus,
              autofocus: prefilled,
              enabled: !_form.busy,
              label: l10n.passwordLabel,
              autofillHint: AutofillHints.password,
              onSubmitted: (_) => _submit(),
            ),
            if (_form.missing)
              AuthProblem(text: l10n.authFieldsRequired)
            else if (outcome != null)
              AuthProblem(text: authOutcomeText(l10n, outcome)),
            Align(
              alignment: Alignment.centerRight,
              child: FocusRing(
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
            ),
            Align(
              alignment: Alignment.centerRight,
              child: FocusRing(
                child: TextButton(
                  onPressed: _form.busy ? null : widget.onForgotPassword,
                  child: Text(l10n.forgotPassword),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
