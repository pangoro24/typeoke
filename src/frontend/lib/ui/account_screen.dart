import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../account/account_controller.dart';
import '../api/api_client.dart';
import '../api/api_models.dart';
import '../app/app_session.dart';
import '../auth/auth_controller.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'account_text.dart';
import 'auth_parts.dart';
import 'delete_account_dialog.dart';
import 'switch_plan_dialog.dart';
import 'theme.dart';

/// The longest voucher code the API accepts (`docs/openapi.yaml`).
const int voucherCodeMaxLength = 64;

/// Below this width the voucher field and its button stack.
const double _voucherRowMinWidth = 560;

/// Account (requirements 14.4, 14.5, 14.8, 14.9, 10.1, 10.3, 10.4; ui-brief
/// "Account"): plan, today's usage, voucher code, sign out and delete account.
///
/// [active] is true while the destination is in view; the summary is fetched
/// again each time it becomes active, so the counters are not stale after a
/// play.
class AccountScreen extends StatefulWidget {
  const AccountScreen({
    required this.api,
    required this.session,
    required this.settings,
    required this.clock,
    this.active = true,
    this.toLocal,
    this.autofocusField = true,
    super.key,
  });

  /// Key the tests use to find the screen.
  static const Key screenKey = ValueKey<String>('screen-account');

  final ApiClient api;
  final AppSession session;
  final AppSettings settings;
  final Clock clock;
  final bool active;

  /// Local time of a UTC time; the system zone when null (tests fix it).
  final DateTime Function(DateTime utc)? toLocal;

  /// True to put the keyboard focus in the voucher field when the screen opens;
  /// false on a touch device, where it would open the on-screen keyboard.
  final bool autofocusField;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late final AccountController _controller = AccountController(
    api: widget.api,
    session: widget.session,
    clock: widget.clock,
    toLocal: widget.toLocal ?? (utc) => utc.toLocal(),
  );
  final TextEditingController _code = TextEditingController();
  final FocusNode _codeFocus = FocusNode();
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.load());
  }

  @override
  void didUpdateWidget(AccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      unawaited(_controller.load(silent: true));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  bool get _reduceMotion => reducedMotion(context, widget.settings);

  Future<void> _redeem() async {
    if (_controller.redeeming) return;
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _missing = true);
      _codeFocus.requestFocus();
      return;
    }
    setState(() => _missing = false);
    var result = await _controller.redeem(code);
    if (!mounted) return;
    final switchTo = _controller.confirmation;
    if (result == RedeemResult.needsConfirmation && switchTo != null) {
      final confirmed = await showSwitchPlanDialog(
        context,
        controller: _controller,
        confirmation: switchTo,
        reduceMotion: _reduceMotion,
      );
      if (!mounted) return;
      result = confirmed ? RedeemResult.redeemed : RedeemResult.failed;
    }
    if (result == RedeemResult.redeemed) {
      _code.clear();
      _announceRedeemed();
    }
    _codeFocus.requestFocus();
  }

  void _announceRedeemed() {
    final l10n = AppLocalizations.of(context);
    final done = _controller.lastRedeemed;
    if (done == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          l10n.voucherRedeemed(
            planName(l10n, done.plan),
            _controller.toLocal(done.expiresAt),
          ),
        ),
      ),
      snackBarAnimationStyle: _reduceMotion ? AnimationStyle.noAnimation : null,
    );
  }

  Future<void> _delete() async {
    final deleted = await showDeleteAccountDialog(
      context,
      controller: _controller,
      reduceMotion: _reduceMotion,
    );
    if (deleted) await widget.session.accountDeleted();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      key: AccountScreen.screenKey,
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.listMaxWidth),
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, _) => _content(context),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final account = _controller.account;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_controller.summaryState == SummaryState.loading)
          _Loading(reduceMotion: _reduceMotion)
        else if (_controller.summaryState == SummaryState.failed)
          _LoadFailed(
            text: accountProblemText(
              l10n,
              _controller.summaryProblem ?? AccountProblem.server,
              resetsAt: null,
            ),
            onRetry: () => unawaited(_controller.load()),
          )
        else if (account != null) ...[
          _PlanSection(
            account: account,
            daysLeft: _controller.daysLeft,
            toLocal: _controller.toLocal,
          ),
          if (!_controller.todayStale)
            _TodaySection(account: account, resetsAt: _controller.resetsAt!),
          _voucherSection(context, l10n),
        ],
        _signOutSection(l10n),
        _deleteSection(context, l10n),
      ],
    );
  }

  Widget _voucherSection(BuildContext context, AppLocalizations l10n) {
    // While the switch dialog is open it shows the problem itself.
    final problem = _controller.confirmation == null
        ? _controller.voucherProblem
        : null;
    final busy = _controller.redeeming;
    final field = TextField(
      controller: _code,
      focusNode: _codeFocus,
      autofocus: widget.autofocusField,
      enabled: !busy,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.done,
      inputFormatters: [LengthLimitingTextInputFormatter(voucherCodeMaxLength)],
      onChanged: (_) {
        if (_missing) setState(() => _missing = false);
        _controller.clearVoucherProblem();
      },
      onSubmitted: (_) => unawaited(_redeem()),
      decoration: InputDecoration(
        labelText: l10n.voucherFieldLabel,
        border: const OutlineInputBorder(),
      ),
    );
    final button = FocusRing(
      child: FilledButton(
        onPressed: busy ? null : () => unawaited(_redeem()),
        child: ActionLabel(
          text: l10n.redeemCode,
          busyText: l10n.redeeming,
          busy: busy,
          reduceMotion: _reduceMotion,
        ),
      ),
    );
    return _Section(
      title: l10n.voucherLabel,
      children: [
        LayoutBuilder(
          builder: (context, box) => box.maxWidth >= _voucherRowMinWidth
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: field),
                    const SizedBox(width: AppSpacing.md),
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: button,
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field,
                    const SizedBox(height: AppSpacing.sm),
                    Align(alignment: Alignment.centerRight, child: button),
                  ],
                ),
        ),
        if (_missing)
          AuthProblem(text: l10n.voucherRequired)
        else if (problem != null)
          AuthProblem(
            text: accountProblemText(
              l10n,
              problem,
              resetsAt: _controller.resetsAt,
            ),
          ),
      ],
    );
  }

  Widget _signOutSection(AppLocalizations l10n) => _Section(
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: FocusRing(
          child: OutlinedButton(
            onPressed: _controller.signingOut
                ? null
                : () => unawaited(_controller.signOut()),
            child: Text(l10n.signOut),
          ),
        ),
      ),
    ],
  );

  Widget _deleteSection(BuildContext context, AppLocalizations l10n) {
    final colors = Theme.of(context).colorScheme;
    return _Section(
      title: l10n.deleteAccount,
      children: [
        Text(l10n.deleteSectionText),
        Align(
          alignment: Alignment.centerLeft,
          child: FocusRing(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.error,
                side: BorderSide(color: colors.error),
              ),
              onPressed: () => unawaited(_delete()),
              child: Text(l10n.deleteAccountEllipsis),
            ),
          ),
        ),
      ],
    );
  }
}

/// One section of the screen: a header and its content, spaced.
class _Section extends StatelessWidget {
  const _Section({required this.children, this.title});

  /// Null for a section whose only content already says what it is.
  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final heading = title;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (heading != null) ...[
            Semantics(
              header: true,
              child: Text(
                heading,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          for (final child in children) ...[
            child,
            const SizedBox(height: AppSpacing.sm),
          ],
        ],
      ),
    );
  }
}

class _PlanSection extends StatelessWidget {
  const _PlanSection({
    required this.account,
    required this.daysLeft,
    required this.toLocal,
  });

  final Account account;
  final int? daysLeft;
  final DateTime Function(DateTime utc) toLocal;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final end = account.expiresAt;
    final left = daysLeft;
    return _Section(
      title: l10n.planSection,
      children: [
        Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(AppSpacing.sm),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.xs,
                ),
                child: Text(
                  planName(l10n, account.plan),
                  style: TextStyle(color: colors.onSecondaryContainer),
                ),
              ),
            ),
            Text(
              end == null || left == null
                  ? l10n.planNoEnd
                  : l10n.planUntil(toLocal(end), l10n.daysLeft(left)),
            ),
          ],
        ),
      ],
    );
  }
}

class _TodaySection extends StatelessWidget {
  const _TodaySection({required this.account, required this.resetsAt});

  final Account account;
  final DateTime resetsAt;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final plays = account.plays;
    final songs = account.resolutions;
    return _Section(
      title: l10n.todaySection,
      children: [
        Text(l10n.playsUsed(plays.used, plays.allowance, plays.left)),
        Text(l10n.newSongsToday(songs.left, songs.limit)),
        Text(l10n.resetsAt(resetsAt)),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading({required this.reduceMotion});

  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Semantics(
        liveRegion: true,
        child: Row(
          children: [
            if (!reduceMotion) ...[
              const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: AppSpacing.sm),
            ],
            Flexible(child: Text(AppLocalizations.of(context).loading)),
          ],
        ),
      ),
    );
  }
}

class _LoadFailed extends StatelessWidget {
  const _LoadFailed({required this.text, required this.onRetry});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AuthProblem(text: text),
          const SizedBox(height: AppSpacing.sm),
          FocusRing(
            child: FilledButton.tonal(
              onPressed: onRetry,
              child: Text(AppLocalizations.of(context).retry),
            ),
          ),
        ],
      ),
    );
  }
}
