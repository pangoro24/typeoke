import 'package:flutter/services.dart' show TextInput;
import 'package:material_ui/material_ui.dart';

import '../app/app_session.dart';
import '../auth/credential_forms.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'auth_parts.dart';
import 'theme.dart';

/// Reset password, two steps on one page: the email (step 1), then the emailed
/// code and the new password (step 2). Requirements 2.3 and 2.4; ui-brief "Sign
/// in, new password and reset".
///
/// Step 2 says the same thing whether or not the account exists. The step and
/// the code live in memory only: a reload starts at step 1. Back from step 2
/// returns to step 1; from step 1 it leaves for Sign in.
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({
    required this.session,
    required this.settings,
    required this.onBackToSignIn,
    required this.onDone,
    super.key,
  });

  /// Key the tests use to find the screen.
  static const Key screenKey = ValueKey<String>('screen-reset-password');

  final AppSession session;
  final AppSettings settings;

  /// Leaves for Sign in without changing anything.
  final VoidCallback onBackToSignIn;

  /// Leaves for Sign in after the password was changed.
  final VoidCallback onDone;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  late final ResetForm _form = ResetForm(
    widget.session,
    start: widget.session.takeResetStart(),
  );
  final TextEditingController _email = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  final FocusNode _codeFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();
  final FocusNode _confirmFocus = FocusNode();

  @override
  void dispose() {
    _form.dispose();
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    _codeFocus.dispose();
    _passwordFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    if (_form.busy) return;
    final address = _form.step == 1 ? _email.text : _form.email;
    await _form.sendCode(address);
  }

  Future<void> _save() async {
    if (_form.busy) return;
    final done = await _form.confirm(_code.text, _password.text, _confirm.text);
    if (!mounted) return;
    if (done) {
      TextInput.finishAutofillContext();
      widget.onDone();
    } else if (_form.missing) {
      _codeFocus.requestFocus();
    } else {
      _password.clear();
      _confirm.clear();
      _passwordFocus.requestFocus();
    }
  }

  void _backFromStepTwo() {
    _form.backToEmail();
    _code.clear();
    _password.clear();
    _confirm.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: _form,
      builder: (context, _) {
        final outcome = _form.outcome;
        final problem = _form.missing
            ? l10n.authFieldsRequired
            : _form.mismatch
            ? l10n.authPasswordsDoNotMatch
            : outcome == null
            ? null
            : authOutcomeText(l10n, outcome);
        final stepTwo = _form.step == 2;
        // Back from step 2 returns to step 1 (the browser Back button too).
        return PopScope(
          canPop: !stepTwo,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && stepTwo) _backFromStepTwo();
          },
          child: AuthCard(
            key: ResetPasswordScreen.screenKey,
            title: l10n.resetTitle,
            children: stepTwo
                ? _stepTwo(context, l10n, problem)
                : _stepOne(context, l10n, problem),
          ),
        );
      },
    );
  }

  List<Widget> _stepOne(
    BuildContext context,
    AppLocalizations l10n,
    String? problem,
  ) => [
    TextField(
      controller: _email,
      autofocus: true,
      enabled: !_form.busy,
      keyboardType: TextInputType.emailAddress,
      textInputAction: TextInputAction.done,
      autofillHints: const [AutofillHints.email],
      autocorrect: false,
      enableSuggestions: false,
      onSubmitted: (_) => _sendCode(),
      decoration: InputDecoration(
        labelText: l10n.emailLabel,
        border: const OutlineInputBorder(),
      ),
    ),
    if (problem != null) AuthProblem(text: problem),
    Align(
      alignment: Alignment.centerRight,
      child: FocusRing(
        child: FilledButton(
          onPressed: _form.busy ? null : _sendCode,
          child: ActionLabel(
            text: l10n.sendCode,
            busyText: l10n.sendingCode,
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
          onPressed: _form.busy ? null : widget.onBackToSignIn,
          child: Text(l10n.backToSignIn),
        ),
      ),
    ),
  ];

  List<Widget> _stepTwo(
    BuildContext context,
    AppLocalizations l10n,
    String? problem,
  ) => [
    AuthNotice(
      text: _form.requiredByService
          ? l10n.authResetRequired
          : l10n.codeSent(_form.email),
    ),
    if (_form.newCodeSent) AuthNotice(text: l10n.newCodeSent),
    TextField(
      controller: _code,
      focusNode: _codeFocus,
      autofocus: true,
      enabled: !_form.busy,
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.next,
      autofillHints: const [AutofillHints.oneTimeCode],
      autocorrect: false,
      enableSuggestions: false,
      onSubmitted: (_) => _passwordFocus.requestFocus(),
      decoration: InputDecoration(
        labelText: l10n.codeLabel,
        border: const OutlineInputBorder(),
      ),
    ),
    PasswordField(
      controller: _password,
      focusNode: _passwordFocus,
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
      onSubmitted: (_) => _save(),
    ),
    if (problem != null) AuthProblem(text: problem),
    Align(
      alignment: Alignment.centerRight,
      child: FocusRing(
        child: FilledButton(
          onPressed: _form.busy ? null : _save,
          child: ActionLabel(
            text: l10n.saveNewPassword,
            busyText: l10n.savingPassword,
            busy: _form.busy,
            reduceMotion: reducedMotion(context, widget.settings),
          ),
        ),
      ),
    ),
    Wrap(
      alignment: WrapAlignment.end,
      spacing: AppSpacing.sm,
      children: [
        FocusRing(
          child: TextButton(
            onPressed: _form.busy ? null : _sendCode,
            child: Text(l10n.sendNewCode),
          ),
        ),
        FocusRing(
          child: TextButton(
            onPressed: _form.busy ? null : _backFromStepTwo,
            child: Text(l10n.backAction),
          ),
        ),
      ],
    ),
  ];
}
