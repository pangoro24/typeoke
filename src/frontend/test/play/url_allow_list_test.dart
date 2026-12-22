// The allow-list of criterion 4.1 against the vectors the Python test of
// `lyrics.parse_video_id` reads.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/play/url_allow_list.dart';

const _videoId = 'dQw4w9WgXcQ';
const _invalid = 'INVALID_URL';

List<(String, String)> _vectors() {
  final file = File('../../testdata/urls/youtube-urls.json');
  final document = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  return [
    for (final vector in document['vectors']! as List<Object?>)
      (
        (vector! as Map<String, Object?>)['url']! as String,
        (vector as Map<String, Object?>)['expected']! as String,
      ),
  ];
}

void main() {
  final vectors = _vectors();

  test('the vectors have valid and invalid links', () {
    expect(vectors.where((v) => v.$2 == _invalid), isNotEmpty);
    expect(vectors.where((v) => v.$2 != _invalid), isNotEmpty);
  });

  for (final (url, expected) in vectors) {
    test('${jsonEncode(url)} gives $expected', () {
      expect(parseVideoId(url), expected == _invalid ? null : expected);
    });
  }

  test('a link of 2048 characters is the longest one accepted', () {
    const prefix = 'https://youtu.be/$_videoId?x=';
    expect(parseVideoId(prefix + 'a' * (2048 - prefix.length)), _videoId);
    expect(parseVideoId(prefix + 'a' * (2049 - prefix.length)), isNull);
  });
}
