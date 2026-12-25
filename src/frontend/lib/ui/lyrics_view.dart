import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../game/game_session.dart';
import '../l10n/app_localizations.dart';
import '../scoring/alignment.dart';
import '../scoring/engine.dart';
import '../scoring/models.dart';
import '../scoring/text.dart';
import 'result_popup.dart';
import 'theme.dart';
import 'time_bar.dart';

/// Key of the lyric line [index] (a test finds the lanes by it).
Key lyricLineKey(int index) => ValueKey<String>('lyric-line-$index');

/// The four lyric lanes: the previous line faded with its result, the current
/// line highlighted as a whole with a mark on each letter and its time bar, and
/// the next two lines (requirements 4.1 to 4.3 of line typing). Lines with
/// nothing to type are not shown; a lane with no line keeps its height so the
/// layout does not jump.
///
/// The view reads the session; the parent rebuilds it when the session
/// notifies, and [time] moves the bar.
class LyricsView extends StatelessWidget {
  const LyricsView({
    required this.timeline,
    required this.session,
    required this.time,
    required this.popup,
    required this.reduceMotion,
    super.key,
  });

  final Timeline timeline;
  final GameSession session;

  /// The game playhead, updated on every frame of the game.
  final ValueListenable<int> time;

  /// True when the lanes change at once instead of sliding up.
  final bool reduceMotion;

  /// The popup slot, laid out at the right end of the panel.
  final Widget popup;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final engine = session.engine;
    // Before the start the lanes show what the play will open with.
    final lines =
        engine?.playableLines ??
        (timeline.lines.isEmpty
            ? const <PlayableLine>[]
            : ScoringEngine(
                timeline,
                session.options,
                session.config,
              ).playableLines);
    final currentIndex = engine?.currentLine?.index;
    final current = engine == null
        ? 0
        : currentIndex == null
        ? lines.length
        : lines.indexWhere((line) => line.index == currentIndex);
    PlayableLine? at(int position) =>
        position >= 0 && position < lines.length ? lines[position] : null;
    final near = theme.textTheme.titleMedium?.copyWith(color: colors.onSurface);
    final far = theme.textTheme.titleMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Semantics(
      container: true,
      label: l10n.lyricsLabel,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(AppSpacing.md),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _LaneSlide(
                  line: current,
                  reduceMotion: reduceMotion,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Lane(
                        line: at(current - 1),
                        style: far,
                        result: engine?.results.lastOrNull,
                      ),
                      _currentLane(context, at(current)),
                      _Lane(line: at(current + 1), style: near),
                      _Lane(line: at(current + 2), style: far),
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

  Widget _currentLane(BuildContext context, PlayableLine? line) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.headlineSmall;
    final scaler = MediaQuery.textScalerOf(context);
    double height(TextStyle? text) =>
        scaler.scale(text?.fontSize ?? 16) * (text?.height ?? 1.5);
    // The height of the box of a one-line line with its time bar, so nothing
    // below moves when the song arrives or after the last line was sent.
    final reserved =
        height(style) +
        height(theme.textTheme.labelLarge) +
        3 * AppSpacing.xs +
        4;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: reserved),
        child: line == null
            ? const SizedBox.shrink()
            : DecoratedBox(
                key: lyricLineKey(line.index),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(AppSpacing.sm),
                  border: Border.all(color: colors.primary, width: 2),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _MarkedLine(
                        text: line.text,
                        typed: session.typedText,
                        settings: session.playSettings ?? session.options,
                        style: style,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      // The bar repaints on every frame, the lyrics do not.
                      RepaintBoundary(
                        child: ValueListenableBuilder<int>(
                          valueListenable: time,
                          builder: (context, positionMs, _) => TimeBar(
                            line: line,
                            positionMs: session.engine == null
                                ? null
                                : positionMs,
                            speedPct: session.options.speedPct,
                            lateMarginMs: session.config.lateMarginMs,
                            reduceMotion: reduceMotion,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// A lane of a line that is not the current one; [result] is shown beside the
/// previous line.
class _Lane extends StatelessWidget {
  const _Lane({required this.line, required this.style, this.result});

  final PlayableLine? line;
  final TextStyle? style;
  final LineResult? result;

  @override
  Widget build(BuildContext context) {
    final line = this.line;
    final scaler = MediaQuery.textScalerOf(context);
    final height = scaler.scale(style?.fontSize ?? 16) * (style?.height ?? 1.5);
    final result = this.result;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height),
        child: line == null
            ? const SizedBox.shrink()
            : Wrap(
                key: lyricLineKey(line.index),
                spacing: AppSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(line.text, style: style),
                  if (result != null) ResultChip(timing: result.timing),
                ],
              ),
      ),
    );
  }
}

/// The current line with a mark on each letter: not typed yet (regular),
/// right (bold), wrong or left out (a filled block, underlined). Spaces and
/// punctuation are never marked. A screen reader hears the line when it
/// changes, never the marks.
class _MarkedLine extends StatelessWidget {
  const _MarkedLine({
    required this.text,
    required this.typed,
    required this.settings,
    required this.style,
  });

  final String text;
  final String typed;
  final PlaySettings settings;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      label: '${l10n.currentLineLabel}: $text',
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(children: _spans(Theme.of(context).colorScheme)),
        style: style,
      ),
    );
  }

  /// One span per run of letters with the same mark.
  List<TextSpan> _spans(ColorScheme colors) {
    final runes = text.runes.toList();
    final marks = songLength(text) == 0
        ? List<LetterState?>.filled(runes.length, null)
        : markLetters(text, typed, settings);
    final spans = <TextSpan>[];
    var start = 0;
    for (var i = 1; i <= runes.length; i++) {
      if (i < runes.length && marks[i] == marks[start]) continue;
      spans.add(
        TextSpan(
          text: String.fromCharCodes(runes, start, i),
          style: letterStyle(marks[start], colors),
        ),
      );
      start = i;
    }
    return spans;
  }
}

/// The look of a letter in the state [mark] (null for one that never counts).
TextStyle letterStyle(LetterState? mark, ColorScheme colors) => switch (mark) {
  null || LetterState.notTyped => TextStyle(
    color: colors.onSurfaceVariant,
    fontWeight: FontWeight.w400,
  ),
  LetterState.matches => TextStyle(
    color: colors.onPrimaryContainer,
    fontWeight: FontWeight.w700,
  ),
  LetterState.wrong => TextStyle(
    color: wrongLetterText,
    backgroundColor: wrongLetterFill,
    decoration: TextDecoration.underline,
    decorationColor: wrongLetterText,
    decorationThickness: 2,
  ),
};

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
