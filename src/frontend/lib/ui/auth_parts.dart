/// The pieces the sign-in, new password and reset screens share: the 400 px
/// card, the announced messages, the password field and the busy label (ui-brief
/// "Sign in, new password and reset").
library;

import 'package:material_ui/material_ui.dart';

import '../auth/auth_errors.dart';
import '../l10n/app_localizations.dart';
import 'theme.dart';

/// Width of the card of the sign-in screens.
const double authCardMaxWidth = 400;

/// One column, centered and scrollable, with the card capped at
/// [authCardMaxWidth]; the form grows and scrolls at large text sizes.
class AuthCard extends StatelessWidget {
  const AuthCard({required this.title, required this.children, super.key});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: authCardMaxWidth),
          child: Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppSpacing.md),
              side: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: AutofillGroup(
                // Leaving without a success must not offer to save anything.
                onDisposeAction: AutofillContextAction.cancel,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    for (final child in children) ...[
                      const SizedBox(height: AppSpacing.md),
                      child,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A problem told in `error` above the button, announced once when it appears.
class AuthProblem extends StatelessWidget {
  const AuthProblem({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.error;
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, color: color),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(text, style: TextStyle(color: color)),
          ),
        ],
      ),
    );
  }
}

/// A neutral notice (a banner) in `secondaryContainer`, announced once.
class AuthNotice extends StatelessWidget {
  const AuthNotice({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(AppSpacing.sm),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Icon(Icons.info_outline, color: colors.onSecondaryContainer),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(color: colors.onSecondaryContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The text of the message for a sign-in service outcome (ui-brief "Sign-in
/// service answers").
String authOutcomeText(AppLocalizations l10n, AuthOutcome outcome) =>
    switch (outcome) {
      AuthOutcome.wrongCredentials => l10n.authWrongCredentials,
      AuthOutcome.tooManyAttempts => l10n.authTooManyAttempts,
      AuthOutcome.unreachable => l10n.authUnreachable,
      AuthOutcome.passwordPolicy => l10n.authPasswordPolicy,
      AuthOutcome.temporaryPasswordExpired => l10n.authTemporaryPasswordExpired,
      AuthOutcome.stepTookTooLong => l10n.authStepTookTooLong,
      AuthOutcome.wrongResetCode => l10n.authWrongResetCode,
      AuthOutcome.resetCodeExpired => l10n.authResetCodeExpired,
      AuthOutcome.passwordResetRequired => l10n.authResetRequired,
      AuthOutcome.serverError => l10n.authServerError,
    };

/// A password field, hidden by default, with the show and hide button.
class PasswordField extends StatefulWidget {
  const PasswordField({
    required this.controller,
    required this.label,
    required this.autofillHint,
    required this.onSubmitted,
    this.focusNode,
    this.autofocus = false,
    this.helperText,
    this.textInputAction = TextInputAction.done,
    this.enabled = true,
    super.key,
  });

  final TextEditingController controller;
  final String label;
  final String autofillHint;
  final ValueChanged<String> onSubmitted;
  final FocusNode? focusNode;
  final bool autofocus;

  /// Always visible under the field (the password policy).
  final String? helperText;
  final TextInputAction textInputAction;
  final bool enabled;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return TextField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      enabled: widget.enabled,
      obscureText: _hidden,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: [widget.autofillHint],
      textInputAction: widget.textInputAction,
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        labelText: widget.label,
        helperText: widget.helperText,
        helperMaxLines: 4,
        border: const OutlineInputBorder(),
        suffixIcon: IconButton(
          tooltip: _hidden ? l10n.showPassword : l10n.hidePassword,
          icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
          onPressed: () => setState(() => _hidden = !_hidden),
        ),
      ),
    );
  }
}

/// The label of a main action: its text, with a small progress mark before it
/// while [busy] unless motion is reduced (ui-brief "Motion").
class ActionLabel extends StatelessWidget {
  const ActionLabel({
    required this.text,
    required this.busyText,
    required this.busy,
    required this.reduceMotion,
    super.key,
  });

  final String text;
  final String busyText;
  final bool busy;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    if (!busy) return Text(text);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!reduceMotion) ...[
          const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppSpacing.sm),
        ],
        Flexible(child: Text(busyText)),
      ],
    );
  }
}
