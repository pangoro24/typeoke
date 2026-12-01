import 'package:flutter/widgets.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/game/simulated_player.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';
import 'package:typeoke_frontend/scoring/models.dart';

const Timeline _timeline = Timeline([
  Line(0, 2000, 'one two', [Word('one', 0), Word('two', 1000)]),
]);

/// Two valid songs and one invalid file, as the list shows them.
const List<FixtureOutcome> mixedFixtures = [
  FixtureSong(
    'assets/fixtures/en-practice.json',
    Song(
      title: 'Typing Practice Walk',
      language: 'en',
      durationS: 60,
      videoId: 'aaaaaaaaaaa',
      timeline: _timeline,
    ),
  ),
  FixtureSong(
    'assets/fixtures/es-practice.json',
    Song(
      title: 'Practica de Escritura en el Parque',
      language: 'es',
      durationS: 60,
      videoId: 'bbbbbbbbbbb',
      timeline: _timeline,
    ),
  ),
  FixtureFailure(
    'assets/fixtures/broken-song.json',
    FixtureProblem.missingField,
    'lines',
  ),
];

/// A player factory for widget tests: a simulated player and an empty view.
/// [onCreate] sees every song a screen asked a player for.
PlayerFactory simulatedPlayers([void Function(Song song)? onCreate]) => (song) {
  onCreate?.call(song);
  return PlayerHandle(
    clock: SimulatedPlayer(durationMs: song.durationS * 1000),
    view: const SizedBox.expand(),
  );
};
