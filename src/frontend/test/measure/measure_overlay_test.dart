import 'package:flutter/painting.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/measure/measure_host.dart';

import 'package:typeoke_frontend/ui/game_screen.dart';

import '../support/game_rig.dart';

/// Like the browser player, it confirms a pause later than the call.
class _LatePausePlayer extends RigPlayer {
  @override
  void pause() {}

  void confirmPause() => super.pause();
}

class _Host implements MeasureHost {
  @override
  double nowMs() => DateTime.now().microsecondsSinceEpoch / 1000;
  @override
  String userAgent() => 'test';
  @override
  String browser() => 'Other';
}

void main() {
  testWidgets(
    'the overlay shows its counters and the JSON of a measurement build',
    (tester) async {
      activeMeasureHost = _Host();
      addTearDown(() => activeMeasureHost = null);
      final rig = GameRig();
      await rig.pump(tester);
      await rig.start(tester);
      await rig.run(tester, 1000);
      expect(
        find.textContaining('Temporary measurement build'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Copy JSON'));
      await tester.tap(find.text('Copy JSON'));
      await tester.pump();
      expect(find.textContaining('"task": "5.12"'), findsOneWidget);
    },
    skip: !kMeasure,
  );

  testWidgets(
    'hiding the tab while playing records a 1.9 reaction through the visibility path',
    (tester) async {
      activeMeasureHost = _Host();
      addTearDown(() => activeMeasureHost = null);
      final player = _LatePausePlayer();
      final rig = GameRig(player: player);
      await rig.pump(tester);
      await rig.start(tester);
      await rig.run(tester, 1000);
      rig.visibility.setHidden(true);
      player.confirmPause();
      await tester.pump();
      await tester.ensureVisible(find.text('Copy JSON'));
      await tester.tap(find.text('Copy JSON'));
      await tester.pump();
      expect(find.textContaining('hidden 1'), findsOneWidget);
    },
    skip: !kMeasure,
  );

  for (final size in const [Size(1366, 768), Size(1920, 1080)]) {
    testWidgets(
      'the overlay keeps the player at least 480 x 270 and in view at $size',
      (tester) async {
        activeMeasureHost = _Host();
        addTearDown(() => activeMeasureHost = null);
        final rig = GameRig();
        await rig.pump(tester, size: size);
        final player = tester.getRect(find.byKey(playerAreaKey));
        expect(player.width, greaterThanOrEqualTo(480));
        expect(player.height, greaterThanOrEqualTo(270));
        expect(player.top, greaterThanOrEqualTo(0));
        expect(player.bottom, lessThanOrEqualTo(size.height));
        expect(
          find.textContaining('Temporary measurement build'),
          findsOneWidget,
        );
      },
      skip: !kMeasure,
    );
  }
}
