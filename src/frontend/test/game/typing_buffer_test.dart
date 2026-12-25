// Tests of the typing buffer (line typing 1.1 and 1.8, A8, A10).
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/game/typing_buffer.dart';

void main() {
  test('takes one character at a time, including accents and ñ', () {
    final buffer = TypingBuffer();
    expect(buffer.isEmpty, isTrue);
    for (final c in 'canción'.split('')) {
      expect(buffer.insert(c), isTrue);
    }
    expect(buffer.text, 'canción');
    expect(buffer.isEmpty, isFalse);
  });

  test('Backspace deletes the last character and does nothing when empty', () {
    final buffer = TypingBuffer()
      ..insert('a')
      ..insert('b');
    expect(buffer.delete(), isTrue);
    expect(buffer.text, 'a');
    expect(buffer.delete(), isTrue);
    expect(buffer.delete(), isFalse);
    expect(buffer.text, '');
  });

  test('a code point outside the BMP is one character for Backspace', () {
    final buffer = TypingBuffer()
      ..insert('a')
      ..insert('\u{1D400}');
    expect(buffer.text.length, 3);
    buffer.delete();
    expect(buffer.text, 'a');
  });

  test('a base character with its marks in one input is one character', () {
    final buffer = TypingBuffer();
    expect(buffer.insert('e\u0301'), isTrue);
    expect(buffer.insert('n\u0303'), isTrue);
    expect(buffer.text, 'e\u0301n\u0303');
    expect(buffer.delete(), isTrue);
    expect(buffer.text, 'e\u0301');
    expect(buffer.delete(), isTrue);
    expect(buffer.isEmpty, isTrue);
  });

  test('two base characters, or a lone mark, are not one character', () {
    final buffer = TypingBuffer();
    expect(buffer.insert('ab'), isFalse);
    expect(buffer.insert('e\u0301a'), isFalse);
    expect(buffer.insert('\u0301'), isFalse);
    expect(buffer.insert('\u0301e'), isFalse);
    expect(buffer.isEmpty, isTrue);
  });

  test('the limit counts stored code points and refuses what does not fit', () {
    final buffer = TypingBuffer();
    for (var i = 0; i < maxTypedChars - 1; i++) {
      buffer.insert('x');
    }
    expect(buffer.insert('e\u0301'), isFalse);
    expect(buffer.insert('e'), isTrue);
    expect(buffer.text.runes.length, maxTypedChars);
    buffer.delete();
    buffer.delete();
    expect(buffer.insert('e\u0301'), isTrue);
    expect(buffer.text.runes.length, maxTypedChars);
  });

  test('a dead key and the character it could not accent are both taken', () {
    final buffer = TypingBuffer();
    expect(buffer.insert("'t"), isTrue);
    expect(buffer.text, 't', reason: 'nothing to compare starts no line');
    expect(buffer.insert('´n'), isTrue);
    expect(buffer.text, 't´n');
    expect(buffer.insert("t'"), isFalse);
  });

  test('pasted text is ignored as a whole', () {
    final buffer = TypingBuffer()..insert('a');
    expect(buffer.insert('hello'), isFalse);
    expect(buffer.insert('ab'), isFalse);
    expect(buffer.insert(''), isFalse);
    expect(buffer.text, 'a');
  });

  test('enter, tab, control characters and surrogates are not text', () {
    final buffer = TypingBuffer()..insert('a');
    for (final c in ['\n', '\r', '\t', '\u0000', '\u007F']) {
      expect(buffer.insert(c), isFalse, reason: c.codeUnits.toString());
    }
    expect(buffer.insert(String.fromCharCode(0xD800)), isFalse);
    expect(buffer.text, 'a');
  });

  test('spaces and punctuation count only after the first letter', () {
    final buffer = TypingBuffer();
    for (final c in [' ', '.', ',', '!', '\u00A0']) {
      expect(buffer.insert(c), isFalse, reason: c.codeUnits.toString());
    }
    for (final c in ['a', ' ', ',', 'b']) {
      expect(buffer.insert(c), isTrue);
    }
    expect(buffer.text, 'a ,b');
  });

  test('characters beyond the limit are ignored', () {
    final buffer = TypingBuffer();
    for (var i = 0; i < maxTypedChars + 6; i++) {
      buffer.insert('x');
    }
    expect(buffer.text.length, maxTypedChars);
    buffer.delete();
    expect(buffer.insert('y'), isTrue);
    expect(buffer.text.endsWith('y'), isTrue);
  });

  test('clear empties the buffer', () {
    final buffer = TypingBuffer()..insert('a');
    buffer.clear();
    expect(buffer.isEmpty, isTrue);
  });
}
