import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../app/build_flags.dart';
import '../api/api_errors.dart';
import '../game/finish_submitter.dart';
import '../game/results_breakdown.dart';
import '../l10n/app_localizations.dart';
import '../scoring/models.dart';
import 'api_error_text.dart';
import 'theme.dart';
import 'tier_popup.dart';

/// Key of the results summary (it takes the place of the side panel).
const Key resultsSummaryKey = ValueKey<String>('results-summary');

/// Key of the line by line list (it takes the place of lyrics and typing area).
const Key resultsBreakdownKey = ValueKey<String>('results-breakdown');

/// Key of the "Play again" button.
const Key playAgainKey = ValueKey<String>('play-again');

/// Key of the "Try saving again" button.
const Key trySavingAgainKey = ValueKey<String>('try-saving-again');

/// Key of the "Export recording" button (development build only).
const Key exportRecordingKey = ValueKey<String>('export-recording');

/// Height of the scrollable line by line list.
const double _breakdownHeight = 260;

/// Distance of one arrow key press in the list.
const double _arrowStep = 48;

String _percent(double fraction, String locale) => (NumberFormat.percentPattern(
  locale,
)..minimumFractionDigits = 1).format(fraction);

/// The actions under the results.
class ResultActions {
  const ResultActions({
    required this.mainFocus,
    required this.reduceMotion,
    required this.onBack,
    this.onPlayAgain,
    this.playAgainHelp,
    this.onExport,
    this.exported = false,
  });

  /// Goes to the main action (ui-brief: initial focus).
  final FocusNode mainFocus;
  final bool reduceMotion;

  /// Null when no play is left: the button is shown disabled.
  final VoidCallback? onPlayAgain;

  /// Under the buttons: what playing again counts, or why it cannot be done.
  final String? playAgainHelp;
  final VoidCallback onBack;

  /// Saves the recording; null when the export is not offered.
  final VoidCallback? onExport;

  /// True after a recording was saved: shows the confirmation.
  final bool exported;
}

/// The results of a game with a server session while there is no server result
/// to show (requirements 16.3 to 16.5, 14.6). The live [local] result appears
/// only when it was not saved, and under that label.
class ResultStatusPanel extends StatelessWidget {
  const ResultStatusPanel({
    required this.status,
    required this.retryNumber,
    required this.rejection,
    required this.local,
    required this.actions,
    required this.onTryAgain,
    super.key,
  });

  final FinishStatus status;
  final int retryNumber;
  final PlayRejectedReason? rejection;
  final PlayResult local;
  final ResultActions actions;
  final VoidCallback onTryAgain;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final integer = NumberFormat.decimalPattern(
      Localizations.localeOf(context).toString(),
    );
    final busy =
        status == FinishStatus.saving || status == FinishStatus.retrying;
    final waiting = busy || status == FinishStatus.signInNeeded;
    final notSaved = status == FinishStatus.notSaved;
    // "Sign in again" says why it waits; the panel does not repeat it.
    final message = switch (status) {
      FinishStatus.saving => l10n.savingResult,
      FinishStatus.retrying => l10n.retryingSave(retryNumber),
      FinishStatus.signInNeeded => null,
      FinishStatus.rejected => rejectionText(l10n, rejection),
      FinishStatus.alreadySaved => l10n.resultAlreadySaved,
      FinishStatus.sessionEnded => l10n.resultSessionEnded,
      // The server result is shown by [ResultsSummary].
      FinishStatus.saved || FinishStatus.notSaved => l10n.resultNotSaved,
    };
    return Column(
      key: resultsSummaryKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _ResultsTitle(),
        const SizedBox(height: AppSpacing.md),
        if (message != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!busy) ...[
                Icon(Icons.error_outline, color: theme.colorScheme.error),
                const SizedBox(width: AppSpacing.sm),
              ] else if (!actions.reduceMotion) ...[
                const SizedBox.square(
                  dimension: AppSpacing.md,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              Expanded(
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  child: Text(message),
                ),
              ),
            ],
          ),
        if (status == FinishStatus.rejected) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(l10n.rejectedStillCounts),
        ],
        if (notSaved) ...[
          const SizedBox(height: AppSpacing.md),
          Text(l10n.notSavedLabel, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _Figure(
                  label: l10n.resultsScore,
                  value: integer.format(local.score),
                  big: true,
                ),
              ),
              Expanded(
                child: _Figure(
                  label: l10n.resultsRank,
                  value: local.rank.wire,
                  big: true,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        _Actions(
          actions: actions,
          playAgain: !waiting && !notSaved,
          onTryAgain: notSaved ? onTryAgain : null,
        ),
      ],
    );
  }
}

class _ResultsTitle extends StatelessWidget {
  const _ResultsTitle();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Text(
        AppLocalizations.of(context).resultsTitle,
        style: Theme.of(context).textTheme.titleLarge,
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.actions,
    this.playAgain = true,
    this.onTryAgain,
  });

  final ResultActions actions;
  final bool playAgain;

  /// Set when "Try saving again" is the main action.
  final VoidCallback? onTryAgain;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final splash = actions.reduceMotion ? NoSplash.splashFactory : null;
    final filled = FilledButton.styleFrom(splashFactory: splash);
    final outlined = OutlinedButton.styleFrom(splashFactory: splash);
    final help = actions.playAgainHelp;
    // With no play left the way back takes the focus of the disabled button.
    final backIsMain = playAgain && actions.onPlayAgain == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            if (onTryAgain != null)
              FocusRing(
                child: FilledButton.icon(
                  key: trySavingAgainKey,
                  focusNode: actions.mainFocus,
                  style: filled,
                  onPressed: onTryAgain,
                  icon: const Icon(Icons.refresh),
                  label: Text(l10n.trySavingAgain),
                ),
              ),
            if (playAgain)
              FocusRing(
                child: FilledButton.icon(
                  key: playAgainKey,
                  focusNode: backIsMain ? null : actions.mainFocus,
                  style: filled,
                  onPressed: actions.onPlayAgain,
                  icon: const Icon(Icons.replay),
                  label: Text(l10n.playAgain),
                ),
              ),
            FocusRing(
              child: OutlinedButton.icon(
                focusNode: backIsMain ? actions.mainFocus : null,
                style: outlined,
                onPressed: actions.onBack,
                icon: const Icon(Icons.arrow_back),
                label: Text(l10n.backToSongs),
              ),
            ),
            if (developmentTexts && actions.onExport != null)
              FocusRing(
                child: OutlinedButton.icon(
                  key: exportRecordingKey,
                  style: outlined,
                  onPressed: actions.onExport,
                  icon: const Icon(Icons.download),
                  label: Text(l10n.exportRecording),
                ),
              ),
          ],
        ),
        if (playAgain && help != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              help,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        if (developmentTexts && actions.exported)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Semantics(liveRegion: true, child: Text(l10n.exportDone)),
          ),
      ],
    );
  }
}

/// The summary of a finished play (requirements 15.1, 15.2, 15.4, 8.1, 18.5):
/// score, rank, accuracy, hit rate, best combo, the two options the play used
/// and, for a play that jumped, that it is not eligible for leaderboards. It
/// sits in the place of the side panel, never over the player.
///
/// [result] is the replay of the recorded play (the server's one in a game with
/// a server session), so [PlayResult.settings] are the options the play used
/// (18.3), whatever the options are now.
class ResultsSummary extends StatelessWidget {
  const ResultsSummary({
    required this.result,
    required this.actions,
    super.key,
  });

  final PlayResult result;
  final ResultActions actions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toString();
    final integer = NumberFormat.decimalPattern(locale);
    final settings = result.settings;
    String state(bool on) => on ? l10n.optionOn : l10n.optionOff;
    return Column(
      key: resultsSummaryKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _ResultsTitle(),
        const SizedBox(height: AppSpacing.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Figure(
                label: l10n.resultsScore,
                value: integer.format(result.score),
                big: true,
              ),
            ),
            Expanded(
              child: _Figure(
                label: l10n.resultsRank,
                value: result.rank.wire,
                big: true,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _Figure(
                label: l10n.resultsAccuracy,
                value: _percent(result.accuracyBp / 10000, locale),
              ),
            ),
            Expanded(
              child: _Figure(
                label: l10n.resultsHitRate,
                value: _percent(result.hitRateBp / 10000, locale),
              ),
            ),
            Expanded(
              child: _Figure(
                label: l10n.resultsBestCombo,
                value: integer.format(result.maxCombo),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Semantics(
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.resultsOptionsUsed, style: theme.textTheme.labelLarge),
              Text(
                l10n.resultsOptionValue(
                  l10n.optionIgnoreAccents,
                  state(settings.accentInsensitive),
                ),
              ),
              Text(
                l10n.resultsOptionValue(
                  l10n.optionIgnoreCase,
                  state(settings.caseInsensitive),
                ),
              ),
            ],
          ),
        ),
        if (result.seeked) ...[
          const SizedBox(height: AppSpacing.md),
          _SeekedStatement(text: l10n.resultsSeeked),
        ],
        const SizedBox(height: AppSpacing.md),
        _Actions(actions: actions),
      ],
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, this.big = false});

  final String label;
  final String value;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            value,
            style: big
                ? theme.textTheme.displaySmall
                : theme.textTheme.headlineSmall,
          ),
        ],
      ),
    );
  }
}

/// The statement of a play that jumped in the video: an icon and a sentence,
/// announced to a screen reader (the same look as the notices of the game).
class _SeekedStatement extends StatelessWidget {
  const _SeekedStatement({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(AppSpacing.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm + AppSpacing.xs),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, color: colors.onSecondaryContainer),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  text,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: colors.onSecondaryContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The line by line list of a finished play (15.2): points, bonus and, for
/// every scorable word, its tier and accuracy. It scrolls inside its own box;
/// when it has the keyboard focus the arrow keys and Page Up and Page Down
/// scroll it (ui-brief: keyboard path).
class ResultsBreakdown extends StatefulWidget {
  const ResultsBreakdown({required this.lines, super.key});

  final List<BreakdownLine> lines;

  @override
  State<ResultsBreakdown> createState() => _ResultsBreakdownState();
}

class _ResultsBreakdownState extends State<ResultsBreakdown> {
  final ScrollController _scroll = ScrollController();
  final FocusNode _focus = FocusNode(debugLabel: 'breakdown');
  bool _focused = false;

  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _scrollBy(double delta) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    _scroll.jumpTo(
      (position.pixels + delta).clamp(0, position.maxScrollExtent),
    );
  }

  double get _page => _scroll.hasClients
      ? math.max(_arrowStep, _scroll.position.viewportDimension - _arrowStep)
      : _arrowStep;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    return Column(
      key: resultsBreakdownKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.resultsBreakdown,
            style: theme.textTheme.titleMedium,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                _scrollBy(_arrowStep),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                _scrollBy(-_arrowStep),
            const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                _scrollBy(_page),
            const SingleActivator(LogicalKeyboardKey.pageUp): () =>
                _scrollBy(-_page),
          },
          child: Focus(
            focusNode: _focus,
            onFocusChange: (value) => setState(() => _focused = value),
            child: Semantics(
              container: true,
              label: l10n.resultsBreakdown,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppSpacing.sm),
                  border: Border.all(
                    color: _focused ? color : theme.colorScheme.outlineVariant,
                    width: _focused ? AppFocus.width : 1,
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: _breakdownHeight,
                  child: Scrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final line in widget.lines)
                            _LineBlock(line: line),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LineBlock extends StatelessWidget {
  const _LineBlock({required this.line});

  final BreakdownLine line;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toString();
    final integer = NumberFormat.decimalPattern(locale);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MergeSemantics(
            child: Wrap(
              spacing: AppSpacing.md,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l10n.resultsLine(integer.format(line.number)),
                  style: theme.textTheme.titleSmall,
                ),
                Text(l10n.resultsLinePoints(integer.format(line.points))),
                if (line.bonus > 0)
                  Text(l10n.resultsLineBonus(integer.format(line.bonus))),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            children: [
              for (final word in line.words)
                _WordCell(word: word, locale: locale),
            ],
          ),
        ],
      ),
    );
  }
}

class _WordCell extends StatelessWidget {
  const _WordCell({required this.word, required this.locale});

  final BreakdownWord word;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    return MergeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            word.text,
            style: word.tier == Tier.miss
                ? style?.copyWith(decoration: TextDecoration.lineThrough)
                : style,
          ),
          const SizedBox(width: AppSpacing.xs),
          TierChip(tier: word.tier),
          const SizedBox(width: AppSpacing.xs),
          Text(_percent(word.accuracy, locale), style: style),
        ],
      ),
    );
  }
}
