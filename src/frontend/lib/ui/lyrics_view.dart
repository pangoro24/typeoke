import 'package:material_ui/material_ui.dart';

import '../game/game_session.dart';
import '../l10n/app_localizations.dart';
import '../scoring/engine.dart';
import '../scoring/models.dart';
import 'dashed_border.dart';
import 'theme.dart';
import 'tier_popup.dart';

/// Key of the lyric line [index] (a test finds the lanes by it).
Key lyricLineKey(int index) => ValueKey<String>('lyric-line-$index');

/// Key of the word with global index [index].
Key lyricWordKey(int index) => ValueKey<String>('lyric-word-$index');

/// Padding and outline of the current-word box, above and below the text.
const double _currentWordChrome = 2 * AppSpacing.xs + 2 * 2;

/// Height reserved under the current word for the typed letters.
const double _typedRowHeight = 24;

/// The four lyric lanes: the previous line faded, the current line and the next
/// two lines (requirement 12.4). Every word shows its state (13.4, 16.2):
/// pending (plain), current (boxed, bold, with a caret and the typed letters),
/// locked (dashed box and a lock), hit (followed by the tier chip) and miss
/// (struck through, followed by the MISS chip). A line more than the lead-in
/// away from its start is marked "Not yet" with a lock (13.7). Lines are plain
/// text; a lane with no line keeps its height so the layout does not jump.
///
/// The view reads the session and its playhead; the parent rebuilds it when the
/// session notifies or when the time moves a word to or from locked.
class LyricsView extends StatelessWidget {
  const LyricsView({
    required this.timeline,
    required this.session,
    required this.popup,
    required this.reduceMotion,
    super.key,
  });

  final Timeline timeline;
  final GameSession session;

  /// True when the lanes change at once instead of sliding up (16.3).
  final bool reduceMotion;

  /// The popup slot, laid out at the right end of the panel.
  final Widget popup;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final engine = session.engine;
    final currentLine = _currentLine(engine);
    final firstWords = <int>[];
    var count = 0;
    for (final line in timeline.lines) {
      firstWords.add(count);
      count += line.words.length;
    }
    final styles = <TextStyle?>[
      theme.textTheme.titleMedium?.copyWith(color: colors.onSurfaceVariant),
      theme.textTheme.headlineSmall?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w500,
      ),
      theme.textTheme.titleMedium?.copyWith(color: colors.onSurface),
      theme.textTheme.titleMedium?.copyWith(color: colors.onSurfaceVariant),
    ];
    return Semantics(
      container: true,
      label: l10n.lyricsLabel,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(AppSpacing.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _LaneSlide(
                  line: currentLine,
                  reduceMotion: reduceMotion,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var lane = 0; lane < styles.length; lane++)
                        _lane(
                          context,
                          index: currentLine - 1 + lane,
                          lane: lane,
                          style: styles[lane],
                          firstWords: firstWords,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              popup,
            ],
          ),
        ),
      ),
    );
  }

  int _currentLine(ScoringEngine? engine) {
    if (engine == null) return 0;
    return engine.currentWord?.line ??
        (timeline.lines.isEmpty ? 0 : timeline.lines.length - 1);
  }

  Widget _lane(
    BuildContext context, {
    required int index,
    required int lane,
    required TextStyle? style,
    required List<int> firstWords,
  }) {
    final valid = index >= 0 && index < timeline.lines.length;
    final scaler = MediaQuery.textScalerOf(context);
    final lineHeight =
        scaler.scale(style?.fontSize ?? 16) * (style?.height ?? 1.5);
    // The current word is a box (padding and outline) with the typed letters
    // under it; the lane keeps that height before the box appears.
    final reserved = lane == 1
        ? lineHeight + _currentWordChrome + scaler.scale(_typedRowHeight)
        : lineHeight;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: reserved),
        child: valid
            ? _LineView(
                key: lyricLineKey(index),
                line: timeline.lines[index],
                lineIndex: index,
                firstWord: firstWords[index],
                session: session,
                style: style,
                faded: lane == 0,
              )
            : const SizedBox(width: double.infinity),
      ),
    );
  }
}

/// How long the lanes take to slide up when the current line changes.
const Duration lyricSlideDuration = Duration(milliseconds: 250);

/// Distance the lanes travel while they slide into place.
const double _slideDistance = AppSpacing.md;

/// Slides the lanes up into place over 250 ms when the current line [line]
/// changes (ui-brief "Motion"; the brief gives no distance, 16 px stays inside
/// the panel padding). With [reduceMotion] no controller is created or run and
/// the lanes change at once (requirement 16.3).
class _LaneSlide extends StatefulWidget {
  const _LaneSlide({
    required this.line,
    required this.reduceMotion,
    required this.child,
  });

  final int line;
  final bool reduceMotion;
  final Widget child;

  @override
  State<_LaneSlide> createState() => _LaneSlideState();
}

class _LaneSlideState extends State<_LaneSlide>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didUpdateWidget(_LaneSlide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reduceMotion) {
      _controller?.stop();
    } else if (oldWidget.line != widget.line) {
      (_controller ??= AnimationController(
        vsync: this,
        duration: lyricSlideDuration,
      )).forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (widget.reduceMotion || controller == null) return widget.child;
    return AnimatedBuilder(
      animation: controller,
      child: widget.child,
      builder: (context, child) => Transform.translate(
        offset: Offset(
          0,
          _slideDistance * (1 - Curves.easeOut.transform(controller.value)),
        ),
        child: child,
      ),
    );
  }
}

class _LineView extends StatelessWidget {
  const _LineView({
    required this.line,
    required this.lineIndex,
    required this.firstWord,
    required this.session,
    required this.style,
    required this.faded,
    super.key,
  });

  final Line line;
  final int lineIndex;
  final int firstWord;
  final GameSession session;
  final TextStyle? style;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final engine = session.engine;
    final notYet = _notYet(engine);
    final pending = style?.copyWith(color: colors.onSurfaceVariant);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.start,
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      children: [
        if (notYet)
          _NotYetMark(label: l10n.lineNotYet, color: colors.onSurfaceVariant),
        for (final (offset, word) in line.words.indexed)
          _WordView(
            key: lyricWordKey(firstWord + offset),
            text: word.text,
            index: firstWord + offset,
            session: session,
            style: style,
            pendingStyle: pending,
            faded: faded,
          ),
      ],
    );
  }

  bool _notYet(ScoringEngine? engine) {
    if (engine == null || session.phase != SessionPhase.playing) return false;
    if (lineIndex == engine.currentWord?.line) return false;
    final lead = session.config.leadInMs;
    if (line.startMs - lead <= session.positionMs) return false;
    final end = firstWord + line.words.length;
    for (var i = firstWord; i < end; i++) {
      if (engine.phaseOf(i) == WordPhase.upcoming) return true;
    }
    return false;
  }
}

class _NotYetMark extends StatelessWidget {
  const _NotYetMark({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme.labelLarge;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.lock_outline, size: 16, color: color),
        const SizedBox(width: AppSpacing.xs),
        Text(label, style: text?.copyWith(color: color)),
      ],
    );
  }
}

class _WordView extends StatelessWidget {
  const _WordView({
    required this.text,
    required this.index,
    required this.session,
    required this.style,
    required this.pendingStyle,
    required this.faded,
    super.key,
  });

  final String text;
  final int index;
  final GameSession session;
  final TextStyle? style;
  final TextStyle? pendingStyle;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final engine = session.engine;
    if (engine == null) return Text(text, style: pendingStyle);
    return switch (engine.phaseOf(index)) {
      WordPhase.notScorable ||
      WordPhase.upcoming => Text(text, style: pendingStyle),
      WordPhase.current => _CurrentWord(
        text: text,
        style: style,
        typed: session.typedText,
        locked: engine.isLocked(session.positionMs),
      ),
      WordPhase.resolved => _ResolvedWord(
        text: text,
        style: faded ? pendingStyle : style,
        tier: engine.resultOf(index)?.tier ?? Tier.miss,
      ),
    };
  }
}

class _ResolvedWord extends StatelessWidget {
  const _ResolvedWord({
    required this.text,
    required this.style,
    required this.tier,
  });

  final String text;
  final TextStyle? style;
  final Tier tier;

  @override
  Widget build(BuildContext context) {
    final struck = tier == Tier.miss;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          text,
          style: struck
              ? style?.copyWith(decoration: TextDecoration.lineThrough)
              : style,
        ),
        const SizedBox(width: AppSpacing.xs),
        TierChip(tier: tier),
      ],
    );
  }
}

class _CurrentWord extends StatelessWidget {
  const _CurrentWord({
    required this.text,
    required this.style,
    required this.typed,
    required this.locked,
  });

  final String text;
  final TextStyle? style;
  final String typed;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final foreground = locked
        ? colors.onSurfaceVariant
        : colors.onPrimaryContainer;
    final word = Text(
      text,
      style: style?.copyWith(color: foreground, fontWeight: FontWeight.w700),
    );
    final box = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (locked)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock, size: 16, color: foreground),
                const SizedBox(width: AppSpacing.xs),
                Flexible(child: word),
              ],
            )
          else
            word,
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(_typedRowHeight),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    typed,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(color: foreground),
                  ),
                ),
                Container(
                  width: 2,
                  height: MediaQuery.textScalerOf(context).scale(16),
                  color: foreground,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Semantics(
      container: true,
      label: '${locked ? l10n.wordLockedLabel : l10n.wordCurrentLabel}: $text',
      excludeSemantics: true,
      child: locked
          ? CustomPaint(
              foregroundPainter: DashedBorderPainter(
                color: colors.onSurfaceVariant,
                radius: AppSpacing.sm,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(AppSpacing.sm),
                ),
                child: box,
              ),
            )
          : DecoratedBox(
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(AppSpacing.sm),
                border: Border.all(color: colors.primary, width: 2),
              ),
              child: box,
            ),
    );
  }
}
