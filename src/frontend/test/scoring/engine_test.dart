// Tests of the incremental engine, the replay checks and the caller errors (sections
// 11 to 15 of docs/scoring.md). The scored values are covered by the golden vectors.
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/engine.dart';
import 'package:typeoke_frontend/scoring/models.dart';

const PlaySettings bothOn = PlaySettings(
  accentInsensitive: true,
  caseInsensitive: true,
);

Line line(int start, String text) => Line(start, start + 5000, text, const []);

/// The running timeline, with a line that has nothing to type in the middle.
Timeline running() => Timeline([
  line(10000, 'Hello, bright moon'),
  line(15000, '—'),
  line(20000, 'Sky up'),
]);

Rejection inconsistent(int index) =>
    Rejection(RejectionReason.inconsistentWordIndex, index);

void main() {
  test('limits come from the starts of the playable lines', () {
    final engine = ScoringEngine(running(), bothOn);
    expect(
      [
        for (final l in engine.playableLines)
          (l.index, l.length, l.opensAtMs, l.onTimeLimitMs, l.closingMs),
      ],
      [(0, 15, 8500, 20000, 23000), (2, 5, 18500, 25000, 28000)],
    );
  });

  test('reads follow the play, and the log replays to the same result', () {
    final engine = ScoringEngine(running(), bothOn);
    expect(engine.currentLine?.index, 0);
    expect(engine.isLocked(8499), isTrue);
    expect(engine.isLocked(8500), isFalse);
    expect(engine.phaseOf(0), LinePhase.current);
    expect(engine.phaseOf(1), LinePhase.notPlayable);
    expect(engine.phaseOf(2), LinePhase.upcoming);
    expect(() => engine.phaseOf(3), throwsRangeError);

    expect(engine.sendLine(8499, 0, 'x'), inconsistent(0));
    expect(engine.sendLine(11000, 2, 'sky up'), inconsistent(0));
    expect(engine.log, isEmpty);
    expect(engine.sendLine(11000, 0, 'hello bright moon'), isNull);
    expect(engine.resultOf(0)?.points, 150);
    expect((engine.score, engine.combo, engine.maxCombo), (200, 1, 1));
    expect(engine.accuracyBp, 10000);
    expect(engine.phaseOf(0), LinePhase.resolved);
    expect(
      engine.pause(10999),
      const Rejection(RejectionReason.nonMonotonicTime, 1),
    );
    expect(engine.pause(12000), isNull);
    expect(engine.resume(12000), isNull);

    engine.advanceTo(28000);
    expect(engine.resultOf(2), isNull, reason: 'open at the closing time');
    expect(engine.seek(5000, 28001), isNull);
    expect(engine.resultOf(2)?.timing, Timing.miss);
    expect((engine.currentLine, engine.combo, engine.seeked), (null, 0, true));
    expect(engine.isLocked(28001), isTrue);

    final result = engine.finish();
    expect(result, engine.finish());
    expect(
      replay(running(), playSettingsToJson(bothOn), eventLogToJson(engine.log)),
      Accepted<PlayResult>(result),
    );
    final applied = ScoringEngine(running(), bothOn);
    for (final event in engine.log) {
      expect(applied.apply(event), isNull);
    }
    expect(applied.finish(), result);
  });

  test('settings and a log that is not an array have no index', () {
    expect(
      replay(running(), null, const <Object?>[]),
      const Rejected<PlayResult>(
        Rejection(RejectionReason.malformedPlaySettings, null),
      ),
    );
    expect(
      replay(running(), playSettingsToJson(bothOn), const <String, Object?>{}),
      const Rejected<PlayResult>(
        Rejection(RejectionReason.malformedEventLog, null),
      ),
    );
  });

  test('a line over 10000 code points is a caller error', () {
    expect(
      () => ScoringEngine(Timeline([line(0, 'a' * 10000)]), bothOn),
      returnsNormally,
    );
    expect(
      () => ScoringEngine(Timeline([line(0, 'a\u0301' * 5001)]), bothOn),
      throwsArgumentError,
    );
  });
}
