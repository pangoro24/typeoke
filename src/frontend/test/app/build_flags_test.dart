import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/app/build_flags.dart';
import 'package:typeoke_frontend/game/game_session.dart';
import 'package:typeoke_frontend/game/simulated_player.dart';
import 'package:typeoke_frontend/scoring/models.dart';

const _timeline = Timeline([
  Line(1000, 3000, 'a b', [Word('a', 1500), Word('b', 2000)]),
]);

GameSession _session({bool? exportEnabled}) => exportEnabled == null
    ? GameSession(
        timeline: _timeline,
        player: SimulatedPlayer(durationMs: 60000),
        nowMs: () => 0,
      )
    : GameSession(
        timeline: _timeline,
        player: SimulatedPlayer(durationMs: 60000),
        nowMs: () => 0,
        exportEnabled: exportEnabled,
      );

void main() {
  test('the flag is the TYPEOKE_DEV define and false when it is absent', () {
    expect(developmentBuild, const bool.fromEnvironment('TYPEOKE_DEV'));
  });

  test('a session exports only when the flag is on', () {
    expect(_session().exportEnabled, developmentBuild);
    expect(_session(exportEnabled: false).exportEnabled, isFalse);
    expect(_session(exportEnabled: true).exportEnabled, isTrue);
  });

  test('a release session cannot export a play', () {
    final session = _session(exportEnabled: false);
    expect(session.canExport, isFalse);
    expect(session.exportJson(), isNull);
  });
}
