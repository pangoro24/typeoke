@TestOn('vm')
library;

// Tests of the game session with the simulated player (requirements 13, 14,
// 15 and 18). The exported plays are written to build/ at the repository root
// for the Python check (task 5.4); tests/test_vectors.py reads them.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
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

/// Line 0 starts at 10000 with three words, line 1 at 20000 with two.
const Timeline _timeline = Timeline([
  Line(10000, 15000, 'Hello, bright moon', [
    Word('Hello,', 11000),
    Word('bright', 12000),
    Word('moon', 13000),
  ]),
  Line(20000, 25000, 'sky up', [Word('sky', 21000), Word('up', 22000)]),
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

  WordResult? say(String text) {
    text.runes.map(String.fromCharCode).forEach(session.type);
    return session.commit();
  }
}

List<(String, int)> _scorableWords(Timeline timeline) => [
  for (final line in timeline.lines)
    for (final word in line.words)
      if (word.expectedMs != null) (word.text, word.expectedMs!),
];

Song _fixtureSong(String name) {
  final outcome = parseFixture(
    name,
    File('assets/fixtures/$name.json').readAsStringSync(),
  );
  return (outcome as FixtureSong).song;
}

/// Plays a whole song typing every scorable word at its expected time.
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
  for (final (text, at) in _scorableWords(song.timeline)) {
    rig.run(at);
    rig.say(typo == null ? text : typo(text));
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
    test('of the synthetic song equals the replay of its log', () {
      final rig = _Rig()..player.play();
      expect(rig.session.phase, SessionPhase.playing);
      rig.run(11000);
      expect(rig.say('hello')?.tier, Tier.perfect);
      rig.run(12100);
      expect(rig.say('bright')?.tier, Tier.perfect);
      rig.run(13000);
      expect(rig.say('moon'), isNotNull);
      rig.run(21000);
      expect(rig.say('sky'), isNotNull);
      rig.run(40000);
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.session.result!.score, greaterThan(0));
      expect(rig.session.result!.seeked, isFalse);
      _expectEqualsReplay(rig.session);
    });

    test('of the English fixture, typed exactly, equals the replay', () {
      final rig = _playSong(_fixtureSong('en-practice'));
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.session.result!.hitWords, rig.session.result!.scorableWords);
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
      _expectEqualsReplay(lenient.session);
      _writeExport(strict.session, 'play-export-es-practice-accent-off');
    });

    test('of the English fixture with the case option off', () {
      final song = _fixtureSong('en-practice');
      const off = PlaySettings(accentInsensitive: true, caseInsensitive: false);
      final rig = _playSong(song, options: off, typo: (w) => w.toLowerCase());
      final both = _playSong(song, typo: (w) => w.toLowerCase());
      expect(rig.session.result!.settings, off);
      expect(rig.session.result!.score, lessThan(both.session.result!.score));
      _expectEqualsReplay(rig.session);
      _writeExport(rig.session, 'play-export-en-practice-case-off');
    });

    test('ends when the video ends before the last line expired', () {
      final rig = _Rig(durationMs: 14000)..player.play();
      rig.run(11000);
      rig.say('hello');
      rig.run(14000);
      expect(rig.player.state, PlayerState.ended);
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.session.result!.hitWords, 1);
      _expectEqualsReplay(rig.session);
    });

    test('ends when the playhead passes the last line by the miss window', () {
      final rig = _Rig()..player.play();
      rig.run(28500);
      expect(rig.session.phase, SessionPhase.playing);
      rig.run(28600);
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.session.result!.hitWords, 0);
    });
  });

  group('typing and commits', () {
    test('Backspace never alters a committed word', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      final first = rig.say('hello');
      expect(rig.session.backspace(), isFalse);
      rig.session.type('b');
      expect(rig.session.backspace(), isTrue);
      expect(rig.session.engine!.resultOf(0), first);
      expect(rig.session.typedText, '');
    });

    test('nothing is typed before the play starts or after it ends', () {
      final rig = _Rig();
      expect(rig.session.type('a'), isFalse);
      expect(rig.session.backspace(), isFalse);
      expect(rig.session.typedText, '');
      rig.player.play();
      rig.run(11000);
      expect(rig.session.type('a'), isTrue);
      rig.run(60000);
      expect(rig.session.phase, SessionPhase.ended);
      expect(rig.session.type('a'), isFalse);
      expect(rig.session.backspace(), isFalse);
    });

    test('Space with nothing typed records no event', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      expect(rig.session.commit(), isNull);
      expect(rig.session.engine!.log, isEmpty);
    });

    test('a paste and the characters beyond 64 are ignored', () {
      final rig = _Rig()..player.play();
      expect(rig.session.type('hello'), isFalse);
      for (var i = 0; i < 70; i++) {
        rig.session.type('x');
      }
      expect(rig.session.typedText.length, 64);
    });

    test('a commit goes to the first word that has not expired', () {
      final rig = _Rig()..player.play();
      rig.run(19000);
      expect(rig.session.engine!.currentWord!.index, 3);
      expect(rig.say('sky')!.word, 3);
      expect(rig.session.engine!.phaseOf(0), WordPhase.resolved);
    });

    test('a locked word keeps the typed text (A30)', () {
      final rig = _Rig()..player.play();
      rig.run(5000);
      rig.session.type('h');
      expect(rig.session.commit(), isNull);
      expect(rig.session.typedText, 'h');
      rig.run(8500);
      expect(rig.session.commit(), isNotNull);
      expect(rig.session.typedText, '');
    });

    test('nothing is committed before the play starts', () {
      final rig = _Rig();
      expect(rig.session.type('h'), isFalse);
      expect(rig.session.commit(), isNull);
      expect(rig.session.typedText, '');
      expect(rig.session.engine, isNull);
    });
  });

  group('pause, buffering and expiry', () {
    test('pause blocks commits and keeps the text; resume allows them', () {
      final rig = _Rig()..player.play();
      rig.run(11500);
      rig.player.pause();
      expect(rig.session.paused, isTrue);
      rig.session.type('h');
      expect(rig.session.commit(), isNull);
      expect(rig.session.typedText, 'h');
      rig.wall += 20000;
      rig.session.tick();
      expect(rig.session.engine!.currentWord!.index, 0);
      rig.player.play();
      expect(rig.session.paused, isFalse);
      expect(rig.session.commit(), isNotNull);
      expect(rig.session.engine!.log.map((e) => e.runtimeType).toList(), [
        Pause,
        Resume,
        Commit,
      ]);
    });

    test('buffering is recorded as a pause and a resume', () {
      final rig = _Rig()..player.play();
      rig.run(2000);
      rig.player.startBuffering();
      expect(rig.session.paused, isTrue);
      rig.player.finishBuffering();
      expect(rig.session.engine!.log, [const Pause(2000), const Resume(2000)]);
    });

    test('without typing every word expires as a MISS and the combo is 0', () {
      final rig = _Rig()..player.play();
      rig.run(17000);
      final engine = rig.session.engine!;
      for (var i = 0; i < 3; i++) {
        expect(engine.resultOf(i)!.tier, Tier.miss);
      }
      expect(engine.currentWord!.index, 3);
      expect(engine.combo, 0);
    });
  });

  group('seek', () {
    test('forward marks the skipped words MISS and sets seeked', () {
      final rig = _Rig()..player.play();
      rig.run(11500);
      final first = rig.say('hello');
      rig.seekTo(24000);
      final engine = rig.session.engine!;
      expect(engine.seeked, isTrue);
      expect(engine.resultOf(0), first);
      expect(engine.resultOf(1)!.tier, Tier.miss);
      expect(engine.resultOf(2)!.tier, Tier.miss);
      expect(engine.currentWord!.index, 3);
      expect(engine.log.whereType<Seek>().single.t, 24000);
      expect(rig.say('sky')!.tier, Tier.ok);
    });

    test('backward keeps the resolved words and the current word', () {
      final rig = _Rig()..player.play();
      rig.run(11500);
      final first = rig.say('hello');
      rig.run(12500);
      rig.seekTo(5000);
      final engine = rig.session.engine!;
      expect(engine.seeked, isTrue);
      expect(engine.resultOf(0), first);
      expect(engine.currentWord!.index, 1);
      rig.session.type('b');
      expect(rig.session.commit(), isNull);
      expect(rig.session.typedText, 'b');
      rig.run(40000);
      expect(rig.session.result!.seeked, isTrue);
      _expectEqualsReplay(rig.session);
    });

    test('a play with pauses, seeks and typos exports a vector', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.say('hello');
      rig.run(11500);
      rig.player.pause();
      rig.player.play();
      rig.run(12000);
      rig.say('brigt');
      rig.run(12400);
      rig.seekTo(9000);
      rig.run(13000);
      rig.say('moon');
      rig.seekTo(21500);
      rig.say('sky');
      rig.run(40000);
      _expectEqualsReplay(rig.session);
      _writeExport(rig.session, 'play-export-synthetic-seeks');
    });
  });

  group('options (Amendment 1)', () {
    test('both are on by default and change before the start', () {
      final rig = _Rig();
      expect(rig.session.options, _bothOn);
      expect(rig.session.optionsEditable, isTrue);
      expect(rig.session.setAccentInsensitive(false), isTrue);
      expect(rig.session.setCaseInsensitive(false), isTrue);
      expect(rig.session.options.accentInsensitive, isFalse);
      expect(rig.session.options.caseInsensitive, isFalse);
      expect(rig.session.playSettings, isNull);
    });

    test('playback fixes them as the play settings and refuses changes', () {
      final rig = _Rig()..session.setCaseInsensitive(false);
      rig.player.play();
      const fixed = PlaySettings(
        accentInsensitive: true,
        caseInsensitive: false,
      );
      expect(rig.session.playSettings, fixed);
      expect(rig.session.engine!.settings, fixed);
      expect(rig.session.optionsEditable, isFalse);
      expect(rig.session.setCaseInsensitive(true), isFalse);
      expect(rig.session.setAccentInsensitive(false), isFalse);
      expect(rig.session.options, fixed);
      rig.run(40000);
      expect(rig.session.result!.settings, fixed);
    });

    test('they can change again once the play ends or is discarded', () {
      final ended = _Rig()..player.play();
      ended.run(40000);
      expect(ended.session.setAccentInsensitive(false), isTrue);
      expect(ended.session.result!.settings, _bothOn);
      final left = _Rig()..player.play();
      left.session.discard();
      expect(left.session.setAccentInsensitive(false), isTrue);
    });

    test('changing the options after the end leaves the result alone', () {
      final rig = _Rig()..player.play();
      rig.run(40000);
      final before = rig.session.result;
      expect(rig.session.setAccentInsensitive(false), isTrue);
      expect(rig.session.setCaseInsensitive(false), isTrue);
      expect(rig.session.result, before);
      expect(rig.session.playSettings, _bothOn);
      expect(rig.session.result!.settings, _bothOn);
      expect(rig.session.options, isNot(_bothOn));
    });

    test('the initial options can be given by the caller', () {
      const given = PlaySettings(
        accentInsensitive: false,
        caseInsensitive: true,
      );
      expect(_Rig(options: given).session.options, given);
    });
  });

  group('leaving and export', () {
    test('leaving before the end discards the play with no result', () {
      final rig = _Rig()..player.play();
      rig.run(11000);
      rig.say('hello');
      rig.session.dispose();
      expect(rig.session.phase, SessionPhase.discarded);
      expect(rig.session.result, isNull);
      expect(rig.session.engine, isNull);
      expect(rig.session.exportJson(), isNull);
    });

    test('a discarded session ignores typing, ticks and the player', () {
      final rig = _Rig()..player.play();
      rig.session.discard();
      expect(rig.session.type('a'), isFalse);
      expect(rig.session.backspace(), isFalse);
      rig.run(40000);
      expect(rig.session.phase, SessionPhase.discarded);
      expect(rig.session.result, isNull);
    });

    test('the export is a golden vector of the played timeline', () {
      final rig = _Rig()..player.play();
      expect(rig.session.exportJson(), isNull);
      rig.run(11000);
      rig.say('hello');
      rig.run(40000);
      expect(rig.session.canExport, isTrue);
      final vector = jsonDecode(
        rig.session.exportJson(name: 'x-play')!,
      ) as Map<String, Object?>;
      expect(vector.keys, [
        'name',
        'description',
        'config',
        'overrides',
        'timeline',
        'settings',
        'events',
        'expected',
      ]);
      expect(vector['name'], 'x-play');
      expect(vector['overrides'], isEmpty);
      expect(vector['events'], [
        {'type': 'commit', 't': 11000, 'word': 0, 'text': 'hello'},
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

    test('the development flag is the compile-time debug flag', () {
      expect(developmentBuild, kDebugMode);
    });
  });
}
