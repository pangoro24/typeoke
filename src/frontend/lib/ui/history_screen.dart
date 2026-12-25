/// History (requirements 17.1 to 17.4, 9.2; ui-brief "History"): the lifetime
/// total and every play, newest first.
///
/// The state and the calls live in [HistoryController]; this file only shows
/// them.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/api_errors.dart';
import '../api/api_models.dart';
import '../app/app_session.dart';
import '../game/app_settings.dart';
import '../history/history_controller.dart';
import '../l10n/app_localizations.dart';
import 'auth_parts.dart';
import 'speed_name.dart';
import 'theme.dart';

DateTime _systemLocal(DateTime utc) => utc.toLocal();

/// [active] is true while the destination is in view; the first page is fetched
/// again each time it becomes active, so a play just finished shows.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    required this.api,
    required this.session,
    required this.settings,
    required this.onGoToPlay,
    this.active = true,
    this.toLocal,
    super.key,
  });

  /// Key the tests use to find the screen.
  static const Key screenKey = ValueKey<String>('screen-history');

  final ApiClient api;
  final AppSession session;
  final AppSettings settings;

  /// The action of the empty state.
  final VoidCallback onGoToPlay;
  final bool active;

  /// Local time of a UTC time; the system zone when null (tests fix it).
  final DateTime Function(DateTime utc)? toLocal;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late final HistoryController _controller = HistoryController(
    api: widget.api,
    session: widget.session,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_controller.load());
  }

  @override
  void didUpdateWidget(HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) unawaited(_controller.load());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      key: HistoryScreen.screenKey,
      listenable: _controller,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final items = _items(context);
          // The column is centered while the whole width scrolls.
          final side = math.max(
            AppSpacing.lg,
            (box.maxWidth - AppSpacing.listMaxWidth) / 2,
          );
          return ListView.builder(
            padding: EdgeInsets.symmetric(
              horizontal: side,
              vertical: AppSpacing.lg,
            ),
            itemCount: items.length,
            // A keyed item keeps its state, and so the focus, when lines are
            // added or removed above it.
            findChildIndexCallback: (key) {
              final index = items.indexWhere((item) => item.key == key);
              return index < 0 ? null : index;
            },
            itemBuilder: (context, index) => Padding(
              key: items[index].key,
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: items[index],
            ),
          );
        },
      ),
    );
  }

  /// The widgets of the list, top to bottom.
  List<Widget> _items(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final reduceMotion = reducedMotion(context, widget.settings);
    switch (_controller.state) {
      case HistoryState.loading:
        return [
          _inset(
            Semantics(
              liveRegion: true,
              child: ActionLabel(
                text: l10n.loading,
                busyText: l10n.loading,
                busy: true,
                reduceMotion: reduceMotion,
              ),
            ),
          ),
        ];
      case HistoryState.failed:
        return [
          _inset(AuthProblem(text: l10n.historyError)),
          _Action(
            child: FilledButton.tonal(
              autofocus: widget.active,
              onPressed: () => unawaited(_controller.load()),
              child: Text(l10n.retry),
            ),
          ),
        ];
      case HistoryState.ready:
        return [
          _inset(_LifetimeTotal(total: _controller.lifetimeTotal)),
          if (_controller.refreshFailed) ...[
            _inset(AuthProblem(text: l10n.historyError)),
            _Action(
              key: const ValueKey<String>('history-refresh'),
              child: FilledButton.tonal(
                onPressed: () => unawaited(_controller.load()),
                child: ActionLabel(
                  text: l10n.retry,
                  busyText: l10n.loading,
                  busy: _controller.refreshing,
                  reduceMotion: reduceMotion,
                ),
              ),
            ),
          ],
          if (_controller.isEmpty) ...[
            _inset(Text(l10n.historyEmpty)),
            _Action(
              child: FilledButton(
                autofocus: widget.active,
                onPressed: widget.onGoToPlay,
                child: Text(l10n.goToPlay),
              ),
            ),
          ],
          for (final (index, entry) in _controller.entries.indexed)
            _PlayRow(
              key: ValueKey((entry.startedAt, entry.videoId)),
              entry: entry,
              autofocus: widget.active && index == 0,
              toLocal: widget.toLocal ?? _systemLocal,
            ),
          if (_controller.moreFailed)
            _inset(AuthProblem(text: l10n.historyError)),
          if (_controller.hasMore)
            _Action(
              key: const ValueKey<String>('history-more'),
              child: FilledButton.tonal(
                onPressed: () => unawaited(_controller.loadMore()),
                child: ActionLabel(
                  text: _controller.moreFailed ? l10n.retry : l10n.loadMore,
                  busyText: l10n.loading,
                  busy: _controller.loadingMore,
                  reduceMotion: reduceMotion,
                ),
              ),
            ),
        ];
    }
  }
}

/// Lines up content with the rows and buttons, which keep room for a focus
/// ring.
Widget _inset(Widget child) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: AppFocus.offset),
  child: child,
);

/// A button at the start of its line, with the focus ring.
class _Action extends StatelessWidget {
  const _Action({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: FocusRing(child: child),
  );
}

class _LifetimeTotal extends StatelessWidget {
  const _LifetimeTotal({required this.total});

  final int total;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Card(
        margin: EdgeInsets.zero,
        elevation: 0,
        color: theme.colorScheme.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Wrap(
            spacing: AppSpacing.md,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(l10n.lifetimeTotal, style: theme.textTheme.titleMedium),
              Text(
                NumberFormat.decimalPattern(l10n.localeName).format(total),
                style: theme.textTheme.headlineSmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One play. It takes the keyboard focus, so the list can be walked and
/// scrolled without a pointer, and reads as one item.
class _PlayRow extends StatelessWidget {
  const _PlayRow({
    required this.entry,
    required this.autofocus,
    required this.toLocal,
    super.key,
  });

  final PlayHistoryEntry entry;
  final bool autofocus;
  final DateTime Function(DateTime utc) toLocal;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final started = DateFormat.yMMMd(l10n.localeName).add_jm();
    return MergeSemantics(
      child: FocusRing(
        child: Focus(
          autofocus: autofocus,
          child: Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            color: theme.colorScheme.surfaceContainer,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: AppSpacing.md,
                    children: [
                      Wrap(
                        spacing: AppSpacing.sm,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(entry.title, style: theme.textTheme.titleMedium),
                          Text(
                            entry.artist,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      Text(started.format(toLocal(entry.startedAt))),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  ?_outcome(context),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The result of an accepted play, or why it has none. Null for a status this
  /// version of the app does not know.
  Widget? _outcome(BuildContext context) => switch (entry.status) {
    PlayStatus.accepted => _result(context),
    PlayStatus.rejected => _Mark(
      icon: Icons.block,
      text: _notCounted(AppLocalizations.of(context)),
    ),
    PlayStatus.abandoned => _Mark(
      icon: Icons.logout,
      text: AppLocalizations.of(context).statusAbandoned,
    ),
    PlayStatus.expired => _Mark(
      icon: Icons.timer_off,
      text: AppLocalizations.of(context).statusExpired,
    ),
    PlayStatus.unknown => null,
  };

  String _notCounted(AppLocalizations l10n) {
    final reason = switch (PlayRejectedReason.fromWire(entry.rejectionReason)) {
      PlayRejectedReason.malformedEventLog ||
      PlayRejectedReason.nonMonotonicTime ||
      PlayRejectedReason.inconsistentWordIndex => l10n.reasonDamaged,
      PlayRejectedReason.implausibleTypingSpeed => l10n.reasonTooFast,
      PlayRejectedReason.implausiblePlayDuration => l10n.reasonTooShort,
      null => null,
    };
    return reason == null
        ? l10n.recentNotCounted
        : l10n.statusNotCounted(reason);
  }

  Widget _result(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = l10n.localeName;
    final score = entry.score;
    final rank = entry.rank;
    final accuracy = entry.accuracyBp;
    final percent = NumberFormat.percentPattern(locale)
      ..minimumFractionDigits = 1;
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (score != null)
          Text(
            NumberFormat.decimalPattern(locale).format(score),
            style: theme.textTheme.titleMedium,
          ),
        if (rank != null) Text([l10n.resultsRank, rank.wire].join(' ')),
        if (accuracy != null) Text(percent.format(accuracy / 10000)),
        Text(
          entry.settings.accentInsensitive
              ? l10n.accentsIgnored
              : l10n.accentsCounted,
        ),
        Text(
          entry.settings.caseInsensitive ? l10n.caseIgnored : l10n.caseCounted,
        ),
        Text(l10n.historySpeed(speedName(entry.settings.speedPct))),
        if (entry.seeked ?? false)
          _Mark(icon: Icons.fast_forward, text: l10n.jumped),
      ],
    );
  }
}

/// A status told by an icon and words, never by color alone.
class _Mark extends StatelessWidget {
  const _Mark({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon),
      const SizedBox(width: AppSpacing.xs),
      Flexible(child: Text(text)),
    ],
  );
}
