import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/game/recording_export.dart';

void main() {
  group('recordingName', () {
    test('is a lowercase slug of the title that the vector schema accepts', () {
      expect(
        recordingName('Typing Practice Walk'),
        'recording-typing-practice-walk',
      );
      expect(
        recordingName('  Práctica de Escritura!! '),
        'recording-pr-ctica-de-escritura',
      );
      expect(recordingName('A--B'), 'recording-a-b');
    });

    test('falls back when the title has no letters or digits', () {
      expect(recordingName('***'), 'recording-play');
      expect(recordingName(''), 'recording-play');
    });

    test('always matches the schema pattern', () {
      final pattern = RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$');
      for (final title in ['x', 'Ñandú 2', '日本語', 'a b  c', '-a-']) {
        expect(pattern.hasMatch(recordingName(title)), isTrue, reason: title);
      }
    });
  });

  test('the file name is the name with the json extension', () {
    expect(recordingFileName('recording-x'), 'recording-x.json');
  });
}
