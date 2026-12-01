import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'fixtures/fixture_loader.dart';
import 'game/app_settings.dart';
import 'player/browser_visibility.dart';
import 'player/youtube_player.dart';
import 'ui/app.dart';
import 'ui/game_screen.dart';

PlayerHandle _youtubePlayer(Song song) {
  final player = YoutubePlayer(song.videoId);
  return PlayerHandle(clock: player, view: player.buildView());
}

void main() {
  // The fixtures are read from the asset bundle before runApp, so the bindings
  // must exist first.
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    TypeokeApp(
      settings: AppSettings(),
      fixtures: loadFixtures(rootBundle),
      createPlayer: _youtubePlayer,
      visibility: BrowserPageVisibility(),
    ),
  );
}
