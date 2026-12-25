@TestOn('vm')
library;

// Tests of the game session with the simulated player (line typing 1.1 to
// 1.10, speed 3.1 to 3.4). The exported plays are written to build/ at the
// repository root for the Python check; tests/test_vectors.py reads them.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/game/game_session.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/game/simulated_player.dart';
import 'package:typeoke_frontend/scoring/engine.dart';
import 'package:typeoke_frontend/scoring/models.dart';

const PlaySettings _bothOn = PlaySettings(
  accentInsensitive: true,
  caseInsensitive: true,
);

/// Lines start at 10000, 20000 and 24025, as the running example of the rule
/// book; line 0 closes at 23000, line 1 at 27025 and the last one at 32025.
const Timeline _timeline = Timeline([
  Line(10000, 16000, 'Hello, bright moon', []),
  Line(20000, 24025, 'Sky up', []),
  Line(24025, 29025, 'La la la', []),
]);

class _Rig {
  _Rig({
    Timeline timeline = _timeline,
    int durationMs = 60000,
    PlaySettings? options,
    bool exportEnabled = true,
  }) : player = SimulatedPlayer(durationMs: durationMs) {
    session = GameSession(
      timeline: timeline,
      player: player,
      nowMs: () => wall,
      options: options,
      exportEnabled: exportEnabled,
    );
  }

  final SimulatedPlayer player;
  late final GameSession session;
  int wall = 1000;

  /// Plays until the player reaches [toMs], ticking every 50 ms.
  void run(int toMs) {
    while (player.currentTimeMs < toMs && player.state == PlayerState.playing) {
      wall += 50;
      player.advance(50);
      session.tick();
    }
  }

  /// A jump made with the player's own controls, read at the next cadence.
  void seekTo(int positionMs) {
    player.seek(positionMs);
    wall += 100;
    session.tick();
  }

  /// Types [text] one character at a time.
  void write(String text) =>
      text.runes.map(String.fromCharCode).forEach(session.type);

  /// Types [text] and presses Enter (nothing left to send when it was right).
  void say(String text) {
    write(text);
    session.enter();
  }

  List<Event> get log => session.engine!.log;

  LineResult? result(int line) => session.engine!.resultOf(line);
}

Song _fixtureSong(String name) {
  final outcome = parseFixture(
    name,
    File('assets/fixtures/$name.json').readAsStringSync(),
  );
  return (outcome as FixtureSong).song;
}

/// Plays a whole song typing every line at its start.
_Rig _playSong(
  Song song, {
  PlaySettings? options,
  String Function(String)? typo,
}) {
  final rig = _Rig(
    timeline: song.timeline,
    durationMs: song.durationS * 1000,
    options: options,
  );
  rig.player.play();
  for (final line in song.timeline.lines) {
    rig.run(line.startMs);
    rig.say(typo == null ? line.text : typo(line.text));
  }
  rig.run(song.durationS * 1000);
  return rig;
}

void _expectEqualsReplay(GameSession session) {
  final engine = session.engine!;
  final replayed = replay(
    session.timeline,
    playSettingsToJson(session.playSettings!),
    eventLogToJson(engine.log),
  );
  expect(session.result, (replayed as Accepted<PlayResult>).value);
  expect(session.result, engine.finish());
}

String _plain(String text) => text
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ú', 'u')
    .replaceAll('ñ', 'n')
    .replaceAll('ü', 'u');

/// The repository root: the closest parent that holds `testdata/scoring`, so
/// the path does not depend on the folder the tests run from.
Directory _repositoryRoot() {
  var dir = Directory.current.absolute;
  while (!Directory('${dir.path}/testdata/scoring').existsSync()) {
    final parent = dir.parent;
    if (parent.path == dir.path) throw StateError('repository root not found');
    dir = parent;
  }
  return dir;
}

void _writeExport(GameSession session, String name) {
  final json = session.exportJson(
    name: name,
    description: 'Exported by the game session test of task 5.4.',
  );
  expect(json, isNotNull);
  final file = File('${_repositoryRoot().path}/build/$name.json');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(json!);
}

void main() {
  group('a full play', () {
    test('of the English fixture, typed exactly, equals the replay', () {
      final rig = _playSong(_fixtureSong('en-practice'));
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.session.result!.hitLines, rig.session.result!.scorableLines);
      _expectEqualsReplay(rig.session);
      _writeExport(rig.session, 'play-export-en-practice');
    });

    test('of the Spanish fixture with the accent option off', () {
      final song = _fixtureSong('es-practice');
      const off = PlaySettings(accentInsensitive: false, caseInsensitive: true);
      final strict = _playSong(song, options: off, typo: _plain);
      final lenient = _playSong(song, typo: _plain);
      expect(strict.session.result!.settings, off);
      expect(
        strict.session.result!.score,
        lessThan(lenient.session.result!.score),
      );
      _expectEqualsReplay(strict.session);
      _writeExport(strict.session, 'play-export-es-practice-accent-off');
    });

    test('of the English fixture at 0.75x with the case option off', () {
      final song = _fixtureSong('en-practice');
      const off = PlaySettings(
        accentInsensitive: true,
        caseInsensitive: false,
        speedPct: 75,
      );
      final rig = _playSong(song, options: off, typo: (t) => t.toLowerCase());
      expect(rig.session.result!.settings, off);
      expect(rig.session.result!.seeked, isFalse);
      _expectEqualsReplay(rig.session);
      _writeExport(rig.session, 'play-export-en-practice-case-off');
    });

    test('ends after the closing time of the last line', () {
      final rig = _Rig()..player.play();
      rig.run(32000);
      expect(rig.session.phase, SessionPhase.playing);
      rig.run(32100);
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.session.result!.hitLines, 0);
      expect(rig.session.type('a'), isFalse);
    });
  });

  group('typing a line', () {
    test('1.1 spaces are typed and Backspace corrects any unsent part', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.write('hello brx');
      expect(rig.session.backspace(), isTrue);
      expect(rig.session.typedText, 'hello br');
      expect(rig.log, isEmpty);
    });

    test('1.2 and 1.6 a correct line is sent by itself, then the next', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.write('HELLO bright moon');
      expect(rig.log, [const LineEvent(11000, 0, 'HELLO bright moon')]);
      expect(rig.session.typedText, '');
      expect(rig.session.lastLineResult!.timing, Timing.onTime);
      expect(rig.session.engine!.currentLine!.index, 1);
    });

    test('1.2 a text corrected with Backspace is sent too', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.write('hello bright moox');
      expect(rig.log, isEmpty);
      rig.session.backspace();
      rig.write('n');
      expect(rig.log, [const LineEvent(11000, 0, 'hello bright moon')]);
    });

    test('1.3 and 1.8 Enter sends errors; leading punctuation is ignored', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.say('hello moon');
      expect(rig.result(0)!.accuracy, const Accuracy(9, 15));
      rig.write(' ., ');
      expect(rig.session.typedText, '');
    });

    test('1.4 Enter with nothing typed does nothing', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      expect(rig.session.enter(), isNull);
      expect(rig.log, isEmpty);
    });

    test('1.5 at the closing time the unsent text is sent with that time', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.write('hello bright');
      // One late frame passes the closing time of all three lines.
      rig.player.advance(29000);
      rig.wall += 29000;
      rig.session.tick();
      expect(rig.log, [const LineEvent(23000, 0, 'hello bright')]);
      expect(rig.result(0)!.timing, Timing.late);
      expect(rig.result(1)!.timing, Timing.miss);
      expect(rig.session.phase, SessionPhase.ended);
      _expectEqualsReplay(rig.session);
    });

    test('1.5 a key after the closing time belongs to the next line', () {
      final rig = _Rig()..player.play();
      rig.run(22950);
      rig.write('hello');
      rig.wall += 80;
      rig.write('s');
      expect(rig.log, [const LineEvent(23000, 0, 'hello')]);
      expect(rig.session.typedText, 's');
    });

    test('1.5 a closing noticed by a pause records the closing time', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.write('hello');
      // No frame between the last tick and the pause after the closing time.
      rig.player.advance(12500);
      rig.wall += 12500;
      rig.player.pause();
      rig.session.tick();
      expect(rig.log.first, const LineEvent(23000, 0, 'hello'));
      expect(rig.log.last, isA<Pause>());
    });

    test('1.5 a closing noticed by a jump records the closing time', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.write('hello');
      rig.player.advance(12500);
      rig.wall += 12500;
      rig.seekTo(30000);
      expect(rig.log.first, const LineEvent(23000, 0, 'hello'));
      expect(rig.log.last, isA<Seek>());
    });

    for (final (option, options, line, typed) in const [
      (
        'letter case',
        PlaySettings(accentInsensitive: true, caseInsensitive: false),
        'Hello there',
        'hello there',
      ),
      (
        'accents',
        PlaySettings(accentInsensitive: false, caseInsensitive: true),
        'Qué tal',
        'Que tal',
      ),
    ]) {
      test('1.2 with $option not ignored a text that differs only there is '
          'not sent by itself', () {
        final rig = _Rig(
          timeline: Timeline([Line(10000, 16000, line, const [])]),
          options: options,
        )..player.play();
        rig.run(11000);
        rig.write(typed);
        expect(rig.log, isEmpty);
        expect(rig.session.typedText, typed);
        rig.session.enter();
        expect(rig.log, [LineEvent(11000, 0, typed)]);
      });
    }

    test('1.7 an early right text ignores what is typed on top of it', () {
      final rig = _Rig()..player.play();
      rig.run(5000);
      rig.write('hello bright moon and more');
      expect(rig.session.typedText, 'hello bright moon');
      expect(rig.session.backspace(), isTrue);
      rig.write('n');
      rig.run(9000);
      expect(rig.log, [const LineEvent(8500, 0, 'hello bright moon')]);
    });

    test('1.7 a right text typed early is sent when the line opens', () {
      final rig = _Rig()..player.play();
      rig.run(5000);
      rig.write('hello bright moon');
      expect(rig.log, isEmpty);
      rig.run(8500);
      expect(rig.log, [const LineEvent(8500, 0, 'hello bright moon')]);
    });

    test('1.7 a key after the opening does not stop the early send', () {
      final rig = _Rig()..player.play();
      rig.run(8450);
      rig.write('hello bright moon');
      rig.wall += 80;
      rig.write('s');
      expect(rig.log, hasLength(1));
      expect(rig.session.typedText, 's');
    });

    test('1.7 an early text with errors waits for a new Enter', () {
      final rig = _Rig()..player.play();
      rig.run(5000);
      rig.say('helo');
      rig.run(9000);
      expect(rig.log, isEmpty);
      expect(rig.session.typedText, 'helo');
      expect(rig.session.enter(), isNotNull);
    });

    test('1.9 while paused the text stays and is sent on resume', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.player.pause();
      rig.write('hello bright moon');
      expect(rig.session.enter(), isNull);
      rig.wall += 60000;
      rig.session.tick();
      expect(rig.session.typedText, 'hello bright moon');
      expect(rig.log, [const Pause(11000)]);
      rig.player.play();
      expect(rig.log.last, const LineEvent(11000, 0, 'hello bright moon'));
    });

    test('1.10 a jump discards the text and misses the lines left behind', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.write('hello');
      rig.seekTo(27100);
      expect(rig.session.typedText, '');
      expect(rig.log.single, isA<Seek>());
      expect(rig.result(0)!.timing, Timing.miss);
      expect(rig.result(1)!.timing, Timing.miss);
      expect(rig.session.engine!.currentLine!.index, 2);
      rig.run(40000);
      expect(rig.session.result!.seeked, isTrue);
      _expectEqualsReplay(rig.session);
      _writeExport(rig.session, 'play-export-synthetic-seeks');
    });

    test('A11 the unsent text is sent when the video ends', () {
      final rig = _Rig(durationMs: 14000)..player.play();
      rig.run(11000);
      rig.write('hello');
      rig.run(14000);
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.log.single, const LineEvent(14000, 0, 'hello'));
      _expectEqualsReplay(rig.session);
    });

    test('A11 the text of a line still locked is dropped at the end', () {
      final rig = _Rig(durationMs: 7000)..player.play();
      rig.write('hello');
      rig.run(7000);
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.session.result!.hitLines, 0);
    });
  });

  group('options and speed', () {
    test('3.1 they start at both on and 1x and change before the start', () {
      final rig = _Rig();
      expect(rig.session.options, _bothOn);
      expect(rig.session.setAccentInsensitive(false), isTrue);
      expect(rig.session.setCaseInsensitive(false), isTrue);
      expect(rig.session.setSpeed(80), isTrue);
      expect(rig.session.setSpeed(50), isFalse);
      expect(rig.player.playbackRatePct, 80);
      expect(
        rig.session.options,
        const PlaySettings(
          accentInsensitive: false,
          caseInsensitive: false,
          speedPct: 80,
        ),
      );
    });

    test('3.2 the speed is fixed while the play runs', () {
      final rig = _Rig()..session.setSpeed(90);
      rig.player.play();
      expect(rig.session.playSettings!.speedPct, 90);
      expect(rig.session.setSpeed(100), isFalse);
      rig.run(40000);
      expect(rig.session.result!.settings.speedPct, 90);
      expect(rig.session.setSpeed(100), isTrue);
    });

    test('3.4 a video that refuses the speed stops the play', () {
      final rig = _Rig()..player.refusesRate = true;
      rig.session.setSpeed(75);
      rig.player.play();
      rig.run(1900);
      expect(rig.session.speedRefused, isFalse);
      rig.run(2200);
      expect(rig.session.speedRefused, isTrue);
      expect(rig.session.phase, SessionPhase.discarded);
      expect(rig.session.result, isNull);
    });
  });

  group('a wrong speed for a short while', () {
    for (final (name, stop) in <(String, void Function(SimulatedPlayer))>[
      ('pausing', (player) => player.pause()),
      ('buffering', (player) => player.startBuffering()),
    ]) {
      test('3.4 $name inside the grace time does not discard the play', () {
        final rig = _Rig()..player.refusesRate = true;
        rig.session.setSpeed(75);
        rig.player.play();
        rig.run(1500);
        stop(rig.player);
        rig.wall += 100;
        rig.session.tick();
        rig.wall += 60000;
        rig.session.tick();
        rig.player.play();
        rig.run(2500);
        expect(rig.session.speedRefused, isFalse);
        expect(rig.session.phase, SessionPhase.playing);
      });
    }
  });

  group('leaving and export', () {
    test('leaving before the end discards the play with no result', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.write('hello');
      rig.session.dispose();
      expect(rig.session.phase, SessionPhase.discarded);
      expect(rig.session.result, isNull);
      expect(rig.session.engine, isNull);
      expect(rig.session.exportJson(), isNull);
    });

    test('the export is a golden vector of the played timeline', () {
      final rig = _Rig()..player.play();
      expect(rig.session.exportJson(), isNull);
      rig.run(11000);
      rig.say('hello');
      rig.run(40000);
      final vector = jsonDecode(
        rig.session.exportJson(name: 'x-play')!,
      ) as Map<String, Object?>;
      expect(vector['name'], 'x-play');
      expect(vector['overrides'], isEmpty);
      expect(vector['events'], [
        {'type': 'line', 't': 11000, 'line': 0, 'text': 'hello'},
      ]);
      expect(vector['timeline'], timelineToJson(_timeline));
    });

    test('the export is absent when it is not enabled', () {
      final rig = _Rig(exportEnabled: false)..player.play();
      rig.run(40000);
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.session.canExport, isFalse);
      expect(rig.session.exportJson(), isNull);
    });
  });
}
