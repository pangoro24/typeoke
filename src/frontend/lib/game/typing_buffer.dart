/// The text the player has typed for the current word (requirements 13.1, 13.3, 13.9).
///
/// The buffer takes one typed character per input: one base character, or one
/// base character followed only by combining marks (what a dead key or an IME
/// delivers, for example `e` and U+0301). Pasted text (two base characters in
/// one input), whitespace, control characters, a lone combining mark, lone
/// surrogates and any input that does not fit in [maxChars] code points are
/// ignored (A12, 6.9). Space and Enter are the commit keys: they are never
/// part of the text. The text is kept as typed (not recomposed): the scoring
/// normalizes it to NFD itself, and the 64 limit counts the stored code
/// points, so the committed text always passes the event log check.
library;

import '../scoring/text.dart';

/// Longest typed word, in code points (A12; `max_typed_chars` of the scoring).
const int maxTypedChars = 64;

/// The characters typed since the last commit.
class TypingBuffer {
  /// Creates an empty buffer that holds at most [maxChars] code points.
  TypingBuffer({this.maxChars = maxTypedChars});

  /// Longest text the buffer accepts, in code points.
  final int maxChars;

  /// One entry per typed character: the base and its marks.
  final List<List<int>> _characters = [];
  int _codePoints = 0;

  /// The typed text.
  String get text => String.fromCharCodes([for (final c in _characters) ...c]);

  /// True when nothing is typed.
  bool get isEmpty => _characters.isEmpty;

  /// Appends [input] when it is one typeable character and there is room;
  /// returns whether it was taken. A paste is never taken.
  bool append(String input) {
    final runes = input.runes.toList();
    if (!_isOneTypeableCharacter(runes) ||
        _codePoints + runes.length > maxChars) {
      return false;
    }
    _characters.add(runes);
    _codePoints += runes.length;
    return true;
  }

  /// Deletes the last typed character (with its marks); returns false when
  /// nothing is typed.
  bool backspace() {
    if (_characters.isEmpty) return false;
    _codePoints -= _characters.removeLast().length;
    return true;
  }

  /// Empties the buffer.
  void clear() {
    _characters.clear();
    _codePoints = 0;
  }
}

bool _isOneTypeableCharacter(List<int> runes) {
  if (runes.isEmpty) return false;
  final base = runes.first;
  if (isCombiningMark(base) || !_isTypeable(base)) return false;
  return runes.skip(1).every(isCombiningMark);
}

bool _isTypeable(int code) {
  final isControl = code < 0x20 || (code >= 0x7F && code <= 0x9F);
  final isSurrogate = code >= 0xD800 && code < 0xE000;
  return !isControl &&
      !isSurrogate &&
      splitWords(String.fromCharCode(code)).isNotEmpty;
}
