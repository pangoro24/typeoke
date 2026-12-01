// Tests of text handling and word accuracy (sections 3 and 4 of docs/scoring.md).
// Mirror of the Python tests of task 3.3.
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/scoring/text.dart';

const PlaySettings onOn = PlaySettings(
  accentInsensitive: true,
  caseInsensitive: true,
);
const PlaySettings accentOff = PlaySettings(
  accentInsensitive: false,
  caseInsensitive: true,
);
const PlaySettings caseOff = PlaySettings(
  accentInsensitive: true,
  caseInsensitive: false,
);
const PlaySettings offOff = PlaySettings(
  accentInsensitive: false,
  caseInsensitive: false,
);
const List<PlaySettings> allSettings = [onOn, accentOff, caseOff, offOff];

String options(PlaySettings s) =>
    'accent=${s.accentInsensitive} case=${s.caseInsensitive}';

const String acute = '́';
const String tilde = '̃';
const String dot = '̇';

void main() {
  group('normalize (section 3.4 table)', () {
    final cases = <(String, PlaySettings, String)>[
      ('Canción,', onOn, 'cancion'),
      ('Canción,', accentOff, 'cancio${acute}n'),
      ('Canción,', caseOff, 'Cancion'),
      ('Canción,', offOff, 'Cancio${acute}n'),
      ('Ñandú!', onOn, 'nandu'),
      ('Don’t', onOn, 'dont'),
      ('İstanbul', onOn, 'istanbul'),
      ('İstanbul', accentOff, 'i${dot}stanbul'),
      ('STRAẞE', onOn, 'straße'),
      ('—', onOn, ''),
      ('—', offOff, ''),
      ('Hello,', onOn, 'hello'),
      ('Hello,', caseOff, 'Hello'),
    ];
    for (final (text, settings, expected) in cases) {
      test('"$text" ${options(settings)}', () {
        expect(normalize(text, settings), expected);
      });
    }

    test('lengths are counted in code points', () {
      expect(songLength('Canción,'), 7);
      expect(normalize('Canción,', accentOff).runes.length, 8);
      expect(normalize('İstanbul', accentOff).runes.length, 9);
      expect(normalize('Ñandú!', onOn).runes.length, 5);
      expect(songLength('\u{1F600}a'), 1);
    });

    test('song normalization ignores the play settings', () {
      expect(songNormalize('Canción,'), 'cancion');
      expect(songNormalize('Canción,'), normalize('Canción,', onOn));
    });

    test('NFC and NFD inputs are equal', () {
      expect(
        normalize('cañon', accentOff),
        normalize('can${tilde}on', accentOff),
      );
    });

    test('combining marks are put in canonical order', () {
      // U+0323 has class 220 and U+0301 class 230: both orders give one result.
      expect(normalize('ạ́', accentOff), normalize('ạ́', accentOff));
      expect(normalize('ạ́', accentOff), 'ạ́');
      expect(normalize('ạ́', accentOff), 'ạ́');
    });

    test('Hangul syllables decompose to jamo', () {
      // U+AC00 has no final consonant, U+D55C has one.
      expect(normalize('가', onOn).runes.toList(), [0x1100, 0x1161]);
      expect(normalize('한', onOn).runes.toList(), [0x1112, 0x1161, 0x11AB]);
    });

    test('ignorable categories are removed', () {
      expect(
        normalize('a-b_c(d)e«f»g!h\$i+j^k©l m​n\u0000o', onOn),
        'abcdefghijklmno',
      );
    });

    test('numbers, letters and spacing marks are kept', () {
      expect(normalize('a1ำ', onOn), 'a1ำ');
    });

    test('sigma is lowercased per code point', () {
      expect(normalize('ΟΔΟΣ', onOn), 'οδοσ');
      expect(normalize('ς', onOn), isNot(normalize('σ', onOn)));
    });

    test('Turkish and German limits', () {
      expect(normalize('ı', onOn), 'ı');
      expect(normalize('I', onOn), 'i');
      expect(normalize('ß', onOn), 'ß');
      expect(wordAccuracy('Straße', 'STRASSE', onOn), const Accuracy(5, 7));
      expect(wordAccuracy('Straße', 'STRAẞE', onOn), const Accuracy(6, 6));
    });
  });

  group('words', () {
    test('split uses the section 3.1 whitespace set', () {
      expect(splitWords('  one two　three\n\n four  '), [
        'one',
        'two',
        'three',
        'four',
      ]);
      expect(splitWords('a​b'), ['a​b']);
      expect(splitWords(' \t  '), isEmpty);
      expect(splitWords(''), isEmpty);
    });

    test('scorable', () {
      expect(isScorable('Canción,'), isTrue);
      expect(isScorable('—'), isFalse);
      expect(isScorable('!!!'), isFalse);
      expect(isScorable('\u{1F600}'), isFalse);
      expect(isScorable('a'), isTrue);
    });
  });

  test('levenshtein', () {
    expect(levenshtein('', ''), 0);
    expect(levenshtein('abc', ''), 3);
    expect(levenshtein('', 'abc'), 3);
    expect(levenshtein('kitten', 'sitting'), 3);
    expect(levenshtein('sitting', 'kitten'), 3);
    expect(levenshtein('ab', 'ba'), 2);
    expect(levenshtein('a\u{1F600}', 'a'), 1);
  });

  group('wordAccuracy', () {
    final cases = <(String, String, PlaySettings, Accuracy)>[
      ('canción', 'cancion', onOn, const Accuracy(7, 7)),
      ('canción', 'cansion', onOn, const Accuracy(6, 7)),
      ('canción', 'cancion', accentOff, const Accuracy(7, 8)),
      ('Hello', 'hello', caseOff, const Accuracy(4, 5)),
      ('Hello', 'hello', onOn, const Accuracy(5, 5)),
      ('Canción', 'cancion', caseOff, const Accuracy(6, 7)),
      ('Canción', 'cancion', offOff, const Accuracy(6, 8)),
      ('Canción', 'cancion', accentOff, const Accuracy(7, 8)),
      ('áéíb', 'áéíc', onOn, const Accuracy(3, 4)),
      ('áéíb', 'áéíc', accentOff, const Accuracy(3, 4)),
      ('hello', 'helxx', onOn, const Accuracy(3, 5)),
      ('hello', 'hexxx', onOn, const Accuracy(2, 5)),
      ('hello', 'hellx', onOn, const Accuracy(4, 5)),
      ('melody', 'melxxy', onOn, const Accuracy(4, 6)),
      ('bright', 'brigth', onOn, const Accuracy(4, 6)),
      ('no', 'nonsense', onOn, const Accuracy(2, 8)),
      ('hello', 'helloo', onOn, const Accuracy(5, 6)),
      ('hello', '!!!', onOn, const Accuracy(0, 5)),
      ('hello', '!!!', offOff, const Accuracy(0, 5)),
      ('Hello,', 'Hello', caseOff, const Accuracy(5, 5)),
      ('ñ', 'n', onOn, const Accuracy(1, 1)),
      ('ñ', 'n', accentOff, const Accuracy(1, 2)),
    ];
    for (final (expected, typed, settings, accuracy) in cases) {
      test('$expected / $typed ${options(settings)}', () {
        expect(wordAccuracy(expected, typed, settings), accuracy);
      });
    }

    test('a tie reports the song pair', () {
      expect(wordAccuracy('áéíb', 'áéíc', offOff), const Accuracy(3, 4));
      expect(
        wordAccuracy('canción', 'canción', accentOff),
        const Accuracy(7, 7),
      );
    });

    test('empty typed text after normalization is zero', () {
      expect(wordAccuracy('hello', '—', onOn), const Accuracy(0, 5));
    });

    test('accuracy stays within zero and one', () {
      for (final settings in allSettings) {
        final result = wordAccuracy('no', 'n' * 64, settings);
        expect(result.num, inInclusiveRange(0, result.den));
        expect(result.den, greaterThanOrEqualTo(1));
      }
    });

    test('an option off never exceeds both on', () {
      const alphabet = [
        'a', 'e', 'i', 'b', 'A', 'E', 'B', 'á', 'é', 'í', 'Á', 'ñ', 'Ñ', 'ß', //
        'Σ', 'ς', acute, tilde, dot, 'İ', '!', '-',
      ];
      var seed = 20261119;
      int next(int bound) {
        seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
        return (seed >> 8) % bound;
      }

      String pick(int length) =>
          List.generate(length, (_) => alphabet[next(alphabet.length)]).join();

      for (var round = 0; round < 1500; round++) {
        final expected = pick(1 + next(8));
        final typed = pick(next(11));
        if (!isScorable(expected)) {
          continue;
        }
        final best = wordAccuracy(expected, typed, onOn);
        for (final settings in allSettings) {
          final got = wordAccuracy(expected, typed, settings);
          expect(got.num, inInclusiveRange(0, got.den));
          expect(got.num * best.den <= best.num * got.den, isTrue);
        }
      }
    });
  });

  test('isCombiningMark tells accents from letters', () {
    expect(isCombiningMark(0x301), isTrue);
    expect(isCombiningMark(0x303), isTrue);
    expect(isCombiningMark(0x65), isFalse);
    expect(isCombiningMark(0xF1), isFalse);
  });
}
