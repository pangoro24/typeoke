import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../scoring/engine.dart';
import 'theme.dart';

/// Key of the time bar of the current line.
const Key timeBarKey = ValueKey<String>('time-bar');

/// Height of the bar.
const double _barHeight = 12;

/// Narrowest width, at text scale 1, that holds the bar and its words in one
/// row.
const double _oneRowWidth = 360;

/// Room for the words beside the bar, at text scale 1.
const double _wordsWidth = 136;

/// How much wider the ON TIME part is than the extra time part.
const int _onTimeFlex = 3;

/// The time left for the current line: a long part that empties until the line
/// stops being ON TIME and a short striped part that empties until the line
/// closes, labelled "Extra time" while it runs. The seconds left in the running part are
/// real seconds (song time divided by the speed).
///
/// Before the line opens, or with no [positionMs] (the play has not started),
/// the bar is full and says "Wait" with a lock. With [reduceMotion] the bar
/// moves once per second. It is not announced to a screen reader.
class TimeBar extends StatelessWidget {
  const TimeBar({
    required this.line,
    required this.positionMs,
    required this.speedPct,
    required this.lateMarginMs,
    required this.reduceMotion,
    super.key,
  });

  final PlayableLine line;
  final int? positionMs;
  final int speedPct;
  final int lateMarginMs;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final at = positionMs;
    final waiting = at == null || at < line.opensAtMs;
    var onTime = 1.0;
    var extra = 1.0;
    var seconds = 0;
    final late = at != null && at > line.onTimeLimitMs;
    if (!waiting) {
      final end = late ? line.closingMs : line.onTimeLimitMs;
      final window = late ? lateMarginMs : line.onTimeLimitMs - line.startMs;
      final realLeftMs = (end - at).clamp(0, end) * 100 / speedPct;
      seconds = (realLeftMs / 1000).ceil();
      final leftMs = reduceMotion
          ? seconds * 1000 * speedPct / 100
          : (end - at).toDouble();
      final part = window <= 0 ? 0.0 : (leftMs / window).clamp(0.0, 1.0);
      if (late) {
        onTime = 0;
        extra = part;
      } else {
        onTime = part;
      }
    }
    final label = theme.textTheme.labelLarge?.copyWith(
      color: colors.onPrimaryContainer,
    );
    final bar = SizedBox(
      height: _barHeight,
      child: CustomPaint(
        painter: TimeBarPainter(
          onTime: onTime,
          extra: extra,
          fill: colors.primary,
          track: colors.surface,
          outline: colors.outline,
        ),
      ),
    );
    final words = Wrap(
      spacing: AppSpacing.sm,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (late) Text(l10n.timeBarExtra, style: label),
        if (waiting)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock, size: 16, color: colors.onPrimaryContainer),
              const SizedBox(width: AppSpacing.xs),
              Flexible(child: Text(l10n.timeBarWait, style: label)),
            ],
          )
        else
          Text(l10n.timeBarSeconds(seconds), style: label),
      ],
    );
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return ExcludeSemantics(
      key: timeBarKey,
      child: LayoutBuilder(
        builder: (context, constraints) =>
            constraints.maxWidth < _oneRowWidth * scale
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [bar, words],
              )
            : Row(
                children: [
                  Expanded(child: bar),
                  const SizedBox(width: AppSpacing.sm),
                  // A fixed width, so the bar keeps its length when the words
                  // change.
                  SizedBox(
                    width: _wordsWidth * scale,
                    child: Align(
                      alignment: Alignment.centerRight,
                      heightFactor: 1,
                      child: words,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Paints the two parts of the bar; [onTime] and [extra] are the shares still
/// left in each, from 0 to 1.
class TimeBarPainter extends CustomPainter {
  const TimeBarPainter({
    required this.onTime,
    required this.extra,
    required this.fill,
    required this.track,
    required this.outline,
  });

  final double onTime;
  final double extra;
  final Color fill;
  final Color track;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final split = size.width * _onTimeFlex / (_onTimeFlex + 1);
    final whole = Offset.zero & size;
    canvas.drawRect(whole, Paint()..color = track);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, split * onTime, size.height),
      Paint()..color = fill,
    );
    final left = (size.width - split) * extra;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(split, 0, left, size.height));
    final stripe = Paint()
      ..color = fill
      ..strokeWidth = 3;
    for (var x = split - size.height; x < size.width; x += 7) {
      canvas.drawLine(
        Offset(x, size.height),
        Offset(x + size.height, 0),
        stripe,
      );
    }
    canvas.restore();
    final border = Paint()
      ..color = outline
      ..style = PaintingStyle.stroke;
    canvas.drawRect(whole.deflate(0.5), border);
    canvas.drawLine(Offset(split, 0), Offset(split, size.height), border);
  }

  @override
  bool shouldRepaint(TimeBarPainter oldDelegate) =>
      oldDelegate.onTime != onTime ||
      oldDelegate.extra != extra ||
      oldDelegate.fill != fill ||
      oldDelegate.track != track ||
      oldDelegate.outline != outline;
}
