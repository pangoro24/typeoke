/// The per-line breakdown of a finished play (15.2): what the results view lists.
///
/// It only reshapes the [PlayResult] (the replay of the recorded play) and the
/// timeline into text, tier and numbers for each word; it scores nothing.
library;

import '../scoring/models.dart';

/// One word of a line as the breakdown shows it.
class BreakdownWord {
  const BreakdownWord({
    required this.text,
    required this.tier,
    required this.points,
    required this.accuracy,
  });

  final String text;
  final Tier tier;
  final int points;

  /// Share of the word that was typed right, from 0 to 1.
  final double accuracy;
}

/// One line of the lyrics with its points, bonus and scorable words.
class BreakdownLine {
  const BreakdownLine({
    required this.number,
    required this.points,
    required this.bonus,
    required this.words,
  });

  /// Position of the line in the song, starting at 1.
  final int number;
  final int points;
  final int bonus;
  final List<BreakdownWord> words;
}

extension AccuracyFraction on Accuracy {
  /// The accuracy as a number from 0 to 1; zero when it has no letters.
  double get fraction => den == 0 ? 0 : this.num / den;
}

/// The lines of [result] with the text of each word taken from [timeline].
List<BreakdownLine> buildBreakdown(Timeline timeline, PlayResult result) {
  final texts = <int, String>{};
  var index = 0;
  for (final line in timeline.lines) {
    for (final word in line.words) {
      texts[index++] = word.text;
    }
  }
  return [
    for (final line in result.lines)
      BreakdownLine(
        number: line.line + 1,
        points: line.points,
        bonus: line.bonus,
        words: [
          for (final word in line.words)
            BreakdownWord(
              text: texts[word.word] ?? '',
              tier: word.tier,
              points: word.points,
              accuracy: word.accuracy.fraction,
            ),
        ],
      ),
  ];
}
