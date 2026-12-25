/// The unsent text of the current line (requirement 1.1 of line typing).
///
/// The buffer takes one typed character per input, at the end or at the cursor:
/// one base character, or one base character followed only by combining marks
/// (what a dead key or an IME delivers, for example `e` and U+0301). A dead key
/// that cannot accent the next key delivers both at once (`'t`), and both are
/// taken. Pasted text (two base characters in
/// one input), control characters, a lone combining mark, lone surrogates and
/// any input that does not fit in [maxChars] code points are ignored. Spaces and
/// punctuation are part of the text, except while it is empty: then whatever
/// has nothing to compare is ignored (section 5.2 of `docs/scoring.md`). Enter
/// sends and is never part of the text. The text is kept as typed (not
/// recomposed): the scoring normalizes it itself, and the limit counts the
/// stored code points, so a sent text always passes the event log check.
library;

import '../scoring/text.dart';

/// Longest typed line, in code points (`max_typed_chars` of the scoring).
const int maxTypedChars = 300;

/// The characters typed and not yet sent.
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

  /// Inserts [input] at [offset] (UTF-16 units of [text]; at the end when
  /// null) if it is one typeable character, or a dead key and the character it
  /// could not accent, and there is room; returns whether any was taken. A paste
  /// is never taken.
  bool insert(String input, [int? offset]) {
    final runes = input.runes.toList();
    final parts = runes.length == 2 && _deadKeys.contains(runes.first)
        ? [
            [runes.first],
            [runes.last],
          ]
        : [runes];
    if (!parts.every(_isOneTypeableCharacter) ||
        _codePoints + runes.length > maxChars) {
      return false;
    }
    var at = offset == null ? _characters.length : _indexAt(offset);
    var taken = false;
    for (final part in parts) {
      if (isEmpty && songLength(String.fromCharCodes(part)) == 0) continue;
      _characters.insert(at++, part);
      _codePoints += part.length;
      taken = true;
    }
    return taken;
  }

  /// Deletes the characters (with their marks) from [start] to [end], offsets
  /// in UTF-16 units of [text], or the last one when they are null; returns
  /// false when there is nothing there.
  bool delete([int? start, int? end]) {
    final from = start == null ? _characters.length - 1 : _indexAt(start);
    final to = end == null ? _characters.length : _indexAt(end);
    if (from < 0 || to <= from) return false;
    for (final character in _characters.getRange(from, to)) {
      _codePoints -= character.length;
    }
    _characters.removeRange(from, to);
    return true;
  }

  /// The number of characters that start before [offset].
  int _indexAt(int offset) {
    var index = 0;
    for (var units = 0; index < _characters.length && units < offset; index++) {
      units += String.fromCharCodes(_characters[index]).length;
    }
    return index;
  }

  /// Empties the buffer.
  void clear() {
    _characters.clear();
    _codePoints = 0;
  }
}

/// What a dead key leaves when the next key cannot take its accent: apostrophe,
/// quotation mark, grave, circumflex, tilde, diaeresis and acute.
const Set<int> _deadKeys = {0x27, 0x22, 0x60, 0x5E, 0x7E, 0xA8, 0xB4};

bool _isOneTypeableCharacter(List<int> runes) {
  if (runes.isEmpty) return false;
  final base = runes.first;
  if (isCombiningMark(base) || !_isTypeable(base)) return false;
  return runes.skip(1).every(isCombiningMark);
}

bool _isTypeable(int code) {
  final isControl = code < 0x20 || (code >= 0x7F && code <= 0x9F);
  final isSurrogate = code >= 0xD800 && code < 0xE000;
  return !isControl && !isSurrogate;
}
