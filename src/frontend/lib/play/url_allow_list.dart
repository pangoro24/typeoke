/// The strict allow-list of YouTube links (requirement 4.1), the same rule as
/// `parse_video_id` of the backend. Both are checked against
/// `testdata/urls/youtube-urls.json`.
library;

const int _maxUrlLength = 2048;
const String _id = r'[A-Za-z0-9_-]{11}';

final RegExp _idPattern = RegExp('^$_id\$');
final RegExp _printableAscii = RegExp(r'^[!-~]+$');
final RegExp _watchPattern = RegExp(
  r'^https://(?:www\.|m\.)?youtube\.com/watch\?([!-~]*)$',
);
final RegExp _shortPattern = RegExp(
  '^https://youtu\\.be/($_id)(?:[?#][!-~]*)?\$',
);
final RegExp _shortsPattern = RegExp(
  '^https://www\\.youtube\\.com/shorts/($_id)(?:[?#][!-~]*)?\$',
);

/// The video id of a link of the allow-list, or null for anything else.
///
/// Five forms, `https` only, lowercase hosts, an 11 character id. Extra query
/// parameters and a fragment are ignored. Nothing is trimmed.
String? parseVideoId(String url) {
  if (url.length > _maxUrlLength || !_printableAscii.hasMatch(url)) {
    return null;
  }
  final direct =
      _shortPattern.firstMatch(url) ?? _shortsPattern.firstMatch(url);
  if (direct != null) return direct.group(1);
  final watch = _watchPattern.firstMatch(url);
  if (watch == null) return null;
  final query = watch.group(1)!.split('#').first;
  for (final parameter in query.split('&')) {
    if (parameter.startsWith('v=')) {
      final value = parameter.substring(2);
      return _idPattern.hasMatch(value) ? value : null;
    }
  }
  return null;
}
