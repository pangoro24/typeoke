import 'package:typeoke_frontend/dev/simulated_server.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/ui/app.dart';

import '../api/api_support.dart';
import '../auth/auth_support.dart';
import 'account_support.dart';
import 'app_support.dart';
import 'fake_visibility.dart';
import 'song_fixtures.dart';

/// A history entry of the song [videoId]; [status] other than accepted carries
/// no result.
Map<String, Object?> playEntry(
  String videoId,
  String title, {
  String status = 'accepted',
  int score = 3480,
}) => {
  'startedAt': start.toIso8601String(),
  'videoId': videoId,
  'title': title,
  'artist': 'An artist',
  'status': status,
  'settings': settingsJson,
  if (status == 'rejected') 'reason': 'NON_MONOTONIC_TIME',
  if (status == 'accepted') ...{
    'score': score,
    'rank': 'A',
    'accuracyBp': 9000,
    'hitRateBp': 8000,
    'maxCombo': 5,
    'seeked': false,
  },
};

/// Three recent songs: two with a score and one abandoned.
List<Map<String, Object?>> threePlays() => [
  playEntry('aaaaaaaaaaa', 'Morning Road'),
  playEntry('bbbbbbbbbbb', 'Paper Boats', score: 2115),
  playEntry('ccccccccccc', 'Night Train', status: 'abandoned'),
];

/// The body of `GET /v1/me/plays` with [entries].
Map<String, Object?> playsBody(List<Map<String, Object?>> entries) => {
  'entries': entries,
  'lifetimeTotal': 0,
  'next': null,
};

/// The app signed in over [rig], on Play, as a release build unless told
/// otherwise. Times show in UTC so images do not depend on the machine.
TypeokeApp playApp(
  AccountRig rig, {
  AppSettings? settings,
  bool development = false,
  SimulatedServer? simulatedServer,
  DateTime Function()? clock,
}) => testApp(
  settings: settings ?? AppSettings(),
  fixtures: Future.value(mixedFixtures),
  createPlayer: simulatedPlayers(),
  visibility: FakeVisibility(),
  session: rig.session,
  api: rig.env.client,
  clock: clock ?? () => start,
  toLocal: (utc) => utc.toUtc(),
  development: development,
  simulatedServer: simulatedServer,
);
