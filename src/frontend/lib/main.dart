import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'app/bootstrap.dart';
import 'app/build_flags.dart';
import 'app/runtime_config.dart';
import 'dev/simulated_scenarios.dart';
import 'dev/simulated_server.dart';
import 'fixtures/fixture_loader.dart';
import 'game/app_settings.dart';
import 'player/browser_download.dart';
import 'player/browser_pointer.dart';
import 'player/browser_session_storage.dart';
import 'player/browser_visibility.dart';
import 'player/youtube_player.dart';
import 'ui/game_screen.dart';

PlayerHandle _youtubePlayer(Song song) {
  final player = YoutubePlayer(song.videoId);
  return PlayerHandle(clock: player, view: player.buildView());
}

/// How long the simulated server holds back each answer, so the "checking" and
/// "signing in" states can be seen.
const Duration _simulatedLatency = Duration(milliseconds: 300);

Future<void> main() async {
  // The fixtures are read from the asset bundle before runApp, so the bindings
  // must exist first.
  WidgetsFlutterBinding.ensureInitialized();
  final config = RuntimeConfig.resolve();
  // Only a development build lists the practice songs, so only it reads them.
  final fixtures = developmentBuild
      ? loadFixtures(rootBundle)
      : Future.value(const <FixtureOutcome>[]);
  // The simulated server exists only in a development build: the constant flag
  // removes this branch, and the server with it, from a release build (15.6).
  SimulatedServer? simulated;
  PlayerFactory createPlayer = _youtubePlayer;
  if (developmentBuild && config is SimulatedServerConfig) {
    final songs = [
      for (final outcome in await fixtures)
        if (outcome is FixtureSong) outcome.song,
    ];
    simulated = SimulatedServer(
      songs: songs,
      clock: DateTime.now,
      latency: _simulatedLatency,
    );
    createPlayer = (song) => _youtubePlayer(
      Song(
        title: song.title,
        language: song.language,
        durationS: song.durationS,
        videoId: playableVideoId(song.videoId, songs),
        timeline: song.timeline,
      ),
    );
  }
  runApp(
    buildTypeokeApp(
      config: config,
      settings: AppSettings(),
      fixtures: fixtures,
      createPlayer: createPlayer,
      visibility: BrowserPageVisibility(),
      tokenStorage: BrowserSessionStorage(),
      httpClient: simulated ?? http.Client(),
      simulatedServer: simulated,
      pointer: BrowserPrimaryPointer(),
      // Only a development build offers the export; a release build never
      // creates the saver, so its code is removed (15.7).
      recordingSaver: developmentBuild ? BrowserRecordingSaver() : null,
    ),
  );
}
