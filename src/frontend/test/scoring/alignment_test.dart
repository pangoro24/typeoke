// Tests of the letter marks of the game screen (criterion 4.2).
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/alignment.dart';
import 'package:typeoke_frontend/scoring/models.dart';

const PlaySettings bothOn = PlaySettings(
  accentInsensitive: true,
  caseInsensitive: true,
);
const PlaySettings strict = PlaySettings(
  accentInsensitive: false,
  caseInsensitive: false,
);

/// One character per code point of the line: `+` matches, `x` wrong, `.` not typed
/// yet and a blank for a code point that never counts.
String marks(String line, String typed, [PlaySettings settings = bothOn]) => [
  for (final mark in markLetters(line, typed, settings))
    switch (mark) {
      null => ' ',
      LetterState.notTyped => '.',
      LetterState.matches => '+',
      LetterState.wrong => 'x',
    },
].join();

void main() {
  const line = 'Hello, bright moon';
  const cases = <(String, String)>[
    ('', '.....  ...... ....'),
    ('hel', '+++..  ...... ....'),
    ('hex', '++x..  ...... ....'),
    ('helo', '++x++  ...... ....'),
    ('helxlo', '+++++  ...... ....'),
    ('hello bright moon', '+++++  ++++++ ++++'),
    ('hello moon', '+++++  xxxxxx ++++'),
    ('hello brigth m', '+++++  ++++xx +...'),
    ('zzz', 'xxx..  ...... ....'),
  ];
  for (final (typed, expected) in cases) {
    test('"$typed" marks "$expected"', () {
      expect(marks(line, typed), expected);
    });
  }

  test('the play settings decide, one mark for each letter of the line', () {
    expect(marks('Canción', 'cancion'), '+++++++');
    expect(marks('Canción', 'cancion', strict), 'x++++x+');
    // A mark written apart shares the state of its letter.
    expect(marks('o\u0301k', 'o'), '++.');
  });

  test('a line of 100 letters is marked fast enough for every key', () {
    final long = 'hello bright moon ' * 6;
    final watch = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      markLetters(long, long, bothOn);
    }
    expect(watch.elapsedMilliseconds, lessThan(3000));
  });
}
