@Tags(['golden'])
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/dev/simulated_server.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/ui/simulated_server_chip.dart';

import '../auth/auth_support.dart';
import '../support/account_support.dart';
import '../support/golden.dart';
import '../support/play_support.dart';

const Size _wide = Size(1280, 800);
const Size _narrow = Size(412, 915);
const Size _small = Size(1024, 768);

/// The settings of a player on a narrow window who pressed "Continue anyway".
AppSettings _narrowSettings() => AppSettings()..dismissDeviceNotice();

Future<AccountRig> _rig() async {
  final rig = await AccountRig.create();
  rig.plays = () => jsonReply(playsBody(threePlays()));
  return rig;
}

Future<void> _enterLink(WidgetTester tester) async {
  await tester.enterText(
    find.byType(TextField),
    'https://youtu.be/abcdefghijk',
  );
  await tester.tap(find.text('Check song'));
}

void main() {
  setUpAll(loadAppFonts);

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    for (final (label, size) in [('1280', _wide), ('412', _narrow)]) {
      AppSettings? settings() => size == _narrow ? _narrowSettings() : null;

      testWidgets('play, recent songs, $label, $theme', (tester) async {
        final rig = await _rig();
        await expectScreenGolden(
          tester,
          name: 'play_empty_$label',
          size: size,
          brightness: brightness,
          app: playApp(rig, settings: settings()),
        );
      });

      testWidgets('play, song ready, $label, $theme', (tester) async {
        final rig = await _rig();
        await expectScreenGolden(
          tester,
          name: 'play_ready_$label',
          size: size,
          brightness: brightness,
          app: playApp(rig, settings: settings()),
          prepare: _enterLink,
        );
      });
    }

    testWidgets('play, checking, $theme', (tester) async {
      final rig = await _rig();
      final gate = Completer<void>();
      await expectScreenGolden(
        tester,
        name: 'play_checking',
        size: _wide,
        brightness: brightness,
        app: playApp(rig),
        // The progress mark never settles.
        settle: false,
        prepare: (tester) async {
          rig.gate = gate.future;
          await _enterLink(tester);
          // One frame starts the button's change to disabled, the next ends it.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
        },
      );
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('play, no plays left, $theme', (tester) async {
      final rig = await _rig();
      rig.account = () => jsonReply(accountBody(used: 3, allowance: 3));
      await expectScreenGolden(
        tester,
        name: 'play_no_plays',
        size: _wide,
        brightness: brightness,
        app: playApp(rig),
        prepare: _enterLink,
      );
    });

    for (final (name, code, status, songsLeft) in [
      ('play_no_synced_lyrics', 'NO_SYNCED_LYRICS', 422, 7),
      ('play_resolve_limit', 'RESOLVE_LIMIT', 429, 0),
    ]) {
      testWidgets('$name, $theme', (tester) async {
        final rig = await _rig();
        rig.account = () => jsonReply(accountBody(songsLeft: songsLeft));
        rig.resolve = () => errorReply(code, status);
        await expectScreenGolden(
          tester,
          name: name,
          size: _wide,
          brightness: brightness,
          app: playApp(rig),
          prepare: _enterLink,
        );
      });
    }

    testWidgets('play, practice songs with an unavailable one, $theme', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      await expectScreenGolden(
        tester,
        name: 'play_practice_songs',
        size: _wide,
        brightness: brightness,
        app: playApp(rig, development: true),
      );
    });

    testWidgets('play with the simulated server menu open, $theme', (
      tester,
    ) async {
      final rig = await _rig();
      await expectScreenGolden(
        tester,
        name: 'play_simulated_server_menu',
        size: _wide,
        brightness: brightness,
        app: playApp(
          rig,
          development: true,
          simulatedServer: SimulatedServer(songs: const [], clock: () => start),
        ),
        prepare: (tester) => tester.tap(find.byType(SimulatedServerChip)),
      );
    });

    testWidgets('play with the device notice, $theme', (tester) async {
      final rig = await _rig();
      await expectScreenGolden(
        tester,
        name: 'play_device_notice',
        size: _small,
        brightness: brightness,
        app: playApp(rig),
      );
    });
  }

  testWidgets('play, song ready, text scale 2, light', (tester) async {
    final rig = await _rig();
    await expectScreenGolden(
      tester,
      name: 'play_ready_text2_1280',
      size: _wide,
      brightness: Brightness.light,
      textScale: 2,
      app: playApp(rig),
      prepare: (tester) async {
        await tester.enterText(
          find.byType(TextField),
          'https://youtu.be/abcdefghijk',
        );
        await tester.ensureVisible(find.text('Check song'));
        await tester.tap(find.text('Check song'));
      },
    );
  });
}
