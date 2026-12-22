// What a release configuration (development flag off) offers: no practice song
// and no simulated server (requirement 15.6, assumption A24). The flag is passed
// explicitly, so the result does not depend on the defines of the test run; the
// built files are checked by scripts/check_release_output.py.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/app/router.dart';
import 'package:typeoke_frontend/app/runtime_config.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/ui/play_screen.dart';
import 'package:typeoke_frontend/ui/simulated_server_chip.dart';

import '../support/account_support.dart';
import '../support/play_support.dart';
import '../support/song_fixtures.dart';

void main() {
  test('a release build without values is an error, never the simulated '
      'server', () {
    final config = RuntimeConfig.resolve(
      development: false,
      apiBaseUrl: '',
      cognitoClientId: '',
    );
    expect(config, isA<ConfigurationErrorConfig>());
  });

  test('the practice song address does not exist in a release build', () {
    final uri = Uri.parse(AppRoute.practice('en-practice').location);
    final route = const AppRouteParser(development: false).parse(uri);
    expect(route.kind, isNot(RouteKind.practice));
  });

  testWidgets('Play lists no fixture song and shows no simulated server', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rig = await AccountRig.create();

    // The app is given loaded fixtures and must still not list them.
    await tester.pumpWidget(playApp(rig));
    await tester.pumpAndSettle();

    expect(find.byKey(PlayScreen.screenKey), findsOneWidget);
    for (final song in mixedFixtures.whereType<FixtureSong>()) {
      expect(find.text(song.song.title), findsNothing);
    }
    expect(find.text('Practice songs'), findsNothing);
    expect(find.text('Development build'), findsNothing);
    expect(find.byType(SimulatedServerChip), findsNothing);
  });
}
