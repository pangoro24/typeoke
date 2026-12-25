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
  test('every line carries its number, text and result', () {
    final result = _play(const [
      Resume(1000),
      LineEvent(2000, 0, 'one two'),
      LineEvent(6000, 1, 'thre'),
    ]);
    final lines = buildBreakdown(_timeline, result);

    expect([for (final line in lines) line.number], [1, 2]);
    expect([for (final line in lines) line.text], ['one two', 'three']);
    for (final (index, line) in lines.indexed) {
      final expected = result.lines[index];
      expect(
        (line.timing, line.points, line.bonus),
        (expected.timing, expected.points, expected.bonus),
      );
    }
    expect(lines[0].accuracy, 1.0);
    expect(lines[1].accuracy, closeTo(0.8, 0.01));
  });

  test('a line that was never sent is a miss with accuracy zero', () {
    final result = _play(const [Resume(1000), Pause(20000)]);
    final lines = buildBreakdown(_timeline, result);

    expect(lines, hasLength(2));
    for (final line in lines) {
      expect((line.timing, line.accuracy), (Timing.miss, 0));
    }
  });
}
