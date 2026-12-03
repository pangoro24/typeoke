// Tests of the typing buffer (13.1, 13.3, 13.9, A12, 6.9).
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/game/typing_buffer.dart';

void main() {
  test('appends one character at a time, including accents and ñ', () {
    final buffer = TypingBuffer();
    expect(buffer.isEmpty, isTrue);
    for (final c in 'canción'.split('')) {
      expect(buffer.append(c), isTrue);
    }
    expect(buffer.text, 'canción');
    expect(buffer.isEmpty, isFalse);
  });

  test('Backspace deletes the last character and does nothing when empty', () {
    final buffer = TypingBuffer()
      ..append('a')
      ..append('b');
    expect(buffer.backspace(), isTrue);
    expect(buffer.text, 'a');
    expect(buffer.backspace(), isTrue);
    expect(buffer.backspace(), isFalse);
    expect(buffer.text, '');
  });

  test('a code point outside the BMP is one character for Backspace', () {
    final buffer = TypingBuffer()
      ..append('a')
      ..append('\u{1D400}');
    expect(buffer.text.length, 3);
    buffer.backspace();
    expect(buffer.text, 'a');
  });

  test('a base character with its marks in one input is one character', () {
    final buffer = TypingBuffer();
    expect(buffer.append('e\u0301'), isTrue);
    expect(buffer.append('n\u0303'), isTrue);
    expect(buffer.text, 'e\u0301n\u0303');
    expect(buffer.backspace(), isTrue);
    expect(buffer.text, 'e\u0301');
    expect(buffer.backspace(), isTrue);
    expect(buffer.isEmpty, isTrue);
  });

  test('two base characters, or a lone mark, are not one character', () {
    final buffer = TypingBuffer();
    expect(buffer.append('ab'), isFalse);
    expect(buffer.append('e\u0301a'), isFalse);
    expect(buffer.append('\u0301'), isFalse);
    expect(buffer.append('\u0301e'), isFalse);
    expect(buffer.isEmpty, isTrue);
  });

  test('the limit counts stored code points and refuses what does not fit', () {
    final buffer = TypingBuffer();
    for (var i = 0; i < 63; i++) {
      buffer.append('x');
    }
    expect(buffer.append('e\u0301'), isFalse);
    expect(buffer.append('e'), isTrue);
    expect(buffer.text.runes.length, maxTypedChars);
    buffer.backspace();
    buffer.backspace();
    expect(buffer.append('e\u0301'), isTrue);
    expect(buffer.text.runes.length, maxTypedChars);
  });

  test('pasted text is ignored as a whole', () {
    final buffer = TypingBuffer()..append('a');
    expect(buffer.append('hello'), isFalse);
    expect(buffer.append('ab'), isFalse);
    expect(buffer.append(''), isFalse);
    expect(buffer.text, 'a');
  });

  test('space, enter, tab, control characters and surrogates are not text', () {
    final buffer = TypingBuffer();
    for (final c in [' ', '\n', '\r', '\t', ' ', '\u0000', '\u007F']) {
      expect(buffer.append(c), isFalse, reason: c.codeUnits.toString());
    }
    expect(buffer.append(String.fromCharCode(0xD800)), isFalse);
    expect(buffer.isEmpty, isTrue);
  });

  test('characters beyond 64 are ignored', () {
    final buffer = TypingBuffer();
    for (var i = 0; i < 70; i++) {
      buffer.append('x');
    }
    expect(buffer.text.length, maxTypedChars);
    expect(buffer.append('y'), isFalse);
    buffer.backspace();
    expect(buffer.append('y'), isTrue);
    expect(buffer.text.endsWith('y'), isTrue);
  });

  test('clear empties the buffer', () {
    final buffer = TypingBuffer()..append('a');
    buffer.clear();
    expect(buffer.isEmpty, isTrue);
  });
}
