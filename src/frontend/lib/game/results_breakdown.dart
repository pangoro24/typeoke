/// The per-line breakdown of a finished play (requirement 4.5 of line typing):
/// what the results view lists.
///
/// It only joins the [PlayResult] (the replay of the recorded play) with the
/// line texts of the timeline; it scores nothing.
library;

import '../scoring/models.dart';

/// One line of the lyrics with its result.
class BreakdownLine {
  const BreakdownLine({
    required this.number,
    required this.text,
    required this.timing,
    required this.accuracy,
    required this.points,
    required this.bonus,
  });

  /// Position of the line in the song, starting at 1.
  final int number;
  final String text;
  final Timing timing;

  /// Share of the line that was typed right, from 0 to 1.
  final double accuracy;
  final int points;
  final int bonus;
}

/// The lines of [result] with their texts taken from [timeline].
List<BreakdownLine> buildBreakdown(Timeline timeline, PlayResult result) => [
  for (final line in result.lines)
    BreakdownLine(
      number: line.line + 1,
      text: line.line < timeline.lines.length
          ? timeline.lines[line.line].text
          : '',
      timing: line.timing,
      accuracy: line.accuracy.den == 0
          ? 0
          : line.accuracy.num / line.accuracy.den,
      points: line.points,
      bonus: line.bonus,
    ),
];
