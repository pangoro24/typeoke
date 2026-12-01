import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/game/results_breakdown.dart';
import 'package:typeoke_frontend/scoring/engine.dart';
import 'package:typeoke_frontend/scoring/models.dart';

const Timeline _timeline = Timeline([
  Line(1000, 4000, 'one two', [Word('one', 1500), Word('two', 2500)]),
  Line(5000, 8000, 'three', [Word('three', 6000)]),
]);

const PlaySettings _settings = PlaySettings(
  accentInsensitive: true,
  caseInsensitive: false,
);

PlayResult _play(List<Event> events) {
  final outcome = replay(
    _timeline,
    playSettingsToJson(_settings),
    eventLogToJson(events),
  );
  return (outcome as Accepted<PlayResult>).value;
}

void main() {
  test('every line carries its points, bonus and the text of its words', () {
    final result = _play(const [
      Resume(1000),
      Commit(1500, 0, 'one'),
      Commit(2500, 1, 'two'),
      Commit(6000, 2, 'thre'),
    ]);
    final lines = buildBreakdown(_timeline, result);

    expect(lines, hasLength(2));
    expect([for (final line in lines) line.number], [1, 2]);
    expect(
      [for (final line in lines) line.points],
      [for (final line in result.lines) line.points],
    );
    expect(
      [for (final line in lines) line.bonus],
      [for (final line in result.lines) line.bonus],
    );
    expect([for (final word in lines[0].words) word.text], ['one', 'two']);
    expect([for (final word in lines[1].words) word.text], ['three']);
  });

  test('a word shows its tier, points and accuracy as a fraction', () {
    final result = _play(const [
      Resume(1000),
      Commit(1500, 0, 'one'),
      Commit(2500, 1, 'tw'),
    ]);
    final words = buildBreakdown(_timeline, result)[0].words;
    final expected = result.lines[0].words;

    expect(words[0].tier, expected[0].tier);
    expect(words[0].points, expected[0].points);
    expect(words[0].accuracy, 1.0);
    expect(words[1].accuracy, closeTo(0.5, 0.2));
    expect(
      words[1].accuracy,
      expected[1].accuracy.num / expected[1].accuracy.den,
    );
  });

  test('a word that was never typed is a miss with accuracy zero', () {
    final result = _play(const [Resume(1000), Pause(9000)]);
    final words = [
      for (final line in buildBreakdown(_timeline, result)) ...line.words,
    ];

    expect(words, hasLength(3));
    for (final word in words) {
      expect(word.tier, Tier.miss);
      expect(word.accuracy, 0);
    }
  });

  test('a word whose accuracy has no letters counts as zero, not NaN', () {
    expect(const Accuracy(0, 0).fraction, 0);
    expect(const Accuracy(3, 4).fraction, 0.75);
  });
}
