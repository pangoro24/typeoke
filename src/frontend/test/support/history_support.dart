import '../api/api_support.dart';
import 'play_support.dart';

/// The body of `GET /v1/me/plays` with [entries], the lifetime total and the
/// token of the next page.
Map<String, Object?> historyBody(
  List<Map<String, Object?>> entries, {
  int total = 12480,
  String? next,
}) => {'entries': entries, 'lifetimeTotal': total, 'next': ?next};

/// An accepted play, a jumped one, a not counted one and an abandoned one.
List<Map<String, Object?>> variedPlays() => [
  playEntry('aaaaaaaaaaa', 'Morning Road'),
  {
    ...playEntry('bbbbbbbbbbb', 'Paper Boats', score: 2115),
    'seeked': true,
    'settings': {...settingsJson, 'speed_pct': 75},
  },
  {
    ...playEntry('ccccccccccc', 'Night Train', status: 'rejected'),
    'reason': 'IMPLAUSIBLE_TYPING_SPEED',
  },
  playEntry('ddddddddddd', 'Old Harbor', status: 'abandoned'),
];
