import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/game/game_session.dart';
import 'package:typeoke_frontend/game/simulated_player.dart';
import 'package:typeoke_frontend/l10n/app_localizations.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';
import 'package:typeoke_frontend/ui/lyrics_view.dart';
import 'package:typeoke_frontend/ui/tier_popup.dart';
import 'package:typeoke_frontend/ui/typing_area.dart';
import 'package:typeoke_frontend/ui/theme.dart';

import '../support/game_rig.dart';

/// Types [text] one character at a time, as a keyboard delivers it.
Future<void> typeText(WidgetTester tester, String text) async {
  for (var length = 1; length <= text.length; length++) {
    await tester.enterText(
      find.byKey(typingFieldKey),
      text.substring(0, length),
    );
  }
  await tester.pump();
}

/// Presses [key] and pumps once: what the key changed is on the screen after it.
Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
}

/// Takes the keyboard away from the typing area and lets the screen see it.
Future<void> loseFocus(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  await tester.pump();
}

String fieldText(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(typingFieldKey)).controller!.text;

Finder inPopup(String text) =>
    find.descendant(of: find.byType(TierPopup), matching: find.text(text));

Finder inWord(int index, Finder matching) =>
    find.descendant(of: find.byKey(lyricWordKey(index)), matching: matching);

/// Starts the play and runs the video to [toMs].
Future<GameRig> playUntil(
  WidgetTester tester,
  int toMs, {
  Size size = const Size(1280, 800),
}) async {
  final rig = GameRig();
  await rig.pump(tester, size: size);
  await rig.start(tester);
  await rig.run(tester, toMs);
  return rig;
}

void main() {
  group('typing', () {
    testWidgets(
      'before the start the field is read-only and the hint says to press '
      'Start; the play moves the keyboard to it',
      (tester) async {
        final rig = GameRig();
        await rig.pump(tester);
        expect(find.text('Press Start, then type here.'), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byKey(typingFieldKey)).readOnly,
          true,
        );
        expect(find.text('Typing area'), findsNothing);

        await rig.start(tester);
        expect(find.text('Press Start, then type here.'), findsNothing);
        expect(
          find.text('Type the highlighted word, then press Space or Enter.'),
          findsOneWidget,
        );
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'typing');
      },
    );

    testWidgets('typed letters show in the typing area and on the current '
        'word, and Backspace deletes the last one', (tester) async {
      await playUntil(tester, 9000);
      await typeText(tester, 'He');
      expect(fieldText(tester), 'He');
      expect(inWord(0, find.text('He')), findsOneWidget);

      await tester.enterText(find.byKey(typingFieldKey), 'H');
      await tester.pump();
      expect(fieldText(tester), 'H');
      expect(inWord(0, find.text('H')), findsOneWidget);
    });

    testWidgets('Space commits the current word, clears the area and moves on, '
        'and the numbers change in that pump', (tester) async {
      await playUntil(tester, 11000);
      await typeText(tester, 'Hello');
      expect(find.text('0 x1'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.space);
      expect(fieldText(tester), '');
      expect(find.text('1 x1'), findsOneWidget);
      expect(find.text('100.0%'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      expect(inPopup('PERFECT'), findsOneWidget);
      expect(inWord(0, find.text('PERFECT')), findsOneWidget);
      expect(inWord(0, find.byIcon(Icons.star)), findsOneWidget);
      expect(inWord(1, find.text('bright')), findsOneWidget);
    });

    testWidgets('Enter commits too', (tester) async {
      await playUntil(tester, 11000);
      await typeText(tester, 'Hello');
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.text('1 x1'), findsOneWidget);
      expect(fieldText(tester), '');
    });

    testWidgets('Space or Enter with nothing typed does nothing', (
      tester,
    ) async {
      await playUntil(tester, 11000);
      await press(tester, LogicalKeyboardKey.space);
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.text('0 x1'), findsOneWidget);
      expect(inPopup('PERFECT'), findsNothing);
    });

    testWidgets('paste, whitespace and the 65th character never reach the '
        'text', (tester) async {
      await playUntil(tester, 9000);
      await tester.enterText(find.byKey(typingFieldKey), 'ab');
      await tester.pump();
      expect(fieldText(tester), '');

      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': 'x'} : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(fieldText(tester), '');

      await typeText(tester, 'a');
      await tester.enterText(find.byKey(typingFieldKey), 'a ');
      await tester.pump();
      expect(fieldText(tester), 'a');

      await typeText(tester, 'a' * 65);
      expect(fieldText(tester), 'a' * 64);
    });
  });

  group('word states', () {
    testWidgets('a word before the lead-in of its line is locked: dashed box, '
        'lock icon and a label; typing and commit do nothing', (tester) async {
      final handle = tester.ensureSemantics();
      final rig = GameRig();
      await rig.pump(tester);
      await rig.start(tester);
      await tester.pump();
      expect(
        find.bySemanticsLabel(
          'Current word, wait for the line to start: Hello',
        ),
        findsOneWidget,
      );
      expect(inWord(0, find.byIcon(Icons.lock)), findsOneWidget);

      await typeText(tester, 'Hel');
      await press(tester, LogicalKeyboardKey.space);
      expect(fieldText(tester), 'Hel', reason: 'the letters stay');
      expect(inWord(0, find.text('Hel')), findsOneWidget);
      expect(find.text('0 x1'), findsOneWidget);
      expect(inPopup('PERFECT'), findsNothing);

      await rig.run(tester, 8700);
      expect(find.bySemanticsLabel('Current word: Hello'), findsOneWidget);
      expect(inWord(0, find.byIcon(Icons.lock)), findsNothing);
      handle.dispose();
    });

    testWidgets('lines more than 1500 ms from their start are marked "Not yet" '
        'with a lock, and the mark leaves when they come near', (tester) async {
      final rig = GameRig();
      await rig.pump(tester);
      await rig.start(tester);
      expect(find.text('Not yet'), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byKey(lyricLineKey(0)),
          matching: find.text('Not yet'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(lyricLineKey(1)),
          matching: find.byIcon(Icons.lock_outline),
        ),
        findsOneWidget,
      );
      await rig.run(tester, 13500);
      expect(find.text('Not yet'), findsNWidgets(2));
      await rig.run(tester, 18700);
      expect(
        find.descendant(
          of: find.byKey(lyricLineKey(1)),
          matching: find.text('Not yet'),
        ),
        findsNothing,
        reason: 'the current line is never "Not yet"',
      );
      expect(find.text('Not yet'), findsNWidgets(2));
    });

    testWidgets(
      'a word that expires is a MISS and the marker moves by itself',
      (tester) async {
        await playUntil(tester, 17000);
        for (final index in [0, 1, 2]) {
          expect(inWord(index, find.text('MISS')), findsOneWidget);
          expect(inWord(index, find.byIcon(Icons.close)), findsOneWidget);
        }
        final struck = tester.widget<Text>(inWord(0, find.text('Hello')));
        expect(struck.style?.decoration, TextDecoration.lineThrough);
        expect(find.byKey(lyricWordKey(3)), findsOneWidget);
        expect(inWord(3, find.byIcon(Icons.lock)), findsOneWidget);
        expect(inPopup('MISS'), findsOneWidget);
        expect(find.text('0 x1'), findsOneWidget);
      },
    );

    testWidgets('words that were not typed to a resolved state stay plain', (
      tester,
    ) async {
      await playUntil(tester, 9000);
      expect(inWord(1, find.byType(TierChip)), findsNothing);
      expect(inWord(2, find.byType(TierChip)), findsNothing);
    });
  });

  group('tier popup', () {
    final cases = <String, (int, String)>{
      'PERFECT': (11000, 'Hello'),
      'GREAT': (12000, 'Hello'),
      'GOOD': (13000, 'Hello'),
      'OK': (14000, 'Hello'),
      'MISS': (11000, 'zzzzz'),
    };
    for (final entry in cases.entries) {
      testWidgets('${entry.key} for a word typed at ${entry.value.$1} ms', (
        tester,
      ) async {
        await playUntil(tester, entry.value.$1);
        await typeText(tester, entry.value.$2);
        await press(tester, LogicalKeyboardKey.space);
        expect(inPopup(entry.key), findsOneWidget);
        expect(inWord(0, find.text(entry.key)), findsOneWidget);
      });
    }

    testWidgets('EARLY for a word typed more than 3.5 s before its time', (
      tester,
    ) async {
      final rig = GameRig(
        song: const Song(
          title: 'Early Song',
          language: 'en',
          durationS: 60,
          videoId: 'aaaaaaaaaaa',
          timeline: Timeline([
            Line(10000, 16000, 'Hi', [Word('Hi', 14000)]),
          ]),
        ),
      );
      await rig.pump(tester);
      await rig.start(tester);
      await rig.run(tester, 9000);
      await typeText(tester, 'Hi');
      await press(tester, LogicalKeyboardKey.space);
      expect(inPopup('EARLY'), findsOneWidget);
      expect(inWord(0, find.byIcon(Icons.schedule)), findsOneWidget);
    });

    testWidgets('lasts about 800 ms and fades in and out when motion is on', (
      tester,
    ) async {
      final rig = await playUntil(tester, 11000);
      await typeText(tester, 'Hello');
      await press(tester, LogicalKeyboardKey.space);
      expect(find.byType(TweenAnimationBuilder<double>), findsOneWidget);
      await rig.run(tester, 11500);
      expect(inPopup('PERFECT'), findsOneWidget);
      await rig.run(tester, 11750);
      expect(inPopup('PERFECT'), findsOneWidget, reason: 'still fading out');
      await rig.run(tester, 11900);
      expect(inPopup('PERFECT'), findsNothing);
    });

    testWidgets('appears and disappears at once when the system asks for less '
        'motion, with no animation', (tester) async {
      final rig = GameRig();
      await rig.pump(tester, reduceMotion: true);
      await rig.start(tester);
      await rig.run(tester, 11000);
      await typeText(tester, 'Hello');
      await press(tester, LogicalKeyboardKey.space);
      expect(inPopup('PERFECT'), findsOneWidget);
      expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
      await rig.run(tester, 11700);
      expect(inPopup('PERFECT'), findsOneWidget);
      await rig.run(tester, 11900);
      expect(inPopup('PERFECT'), findsNothing);
    });

    testWidgets('every tier has its own icon and its name as text', (
      tester,
    ) async {
      final icons = <IconData>{};
      for (final tier in Tier.values) {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('es'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: TierChip(tier: tier),
          ),
        );
        expect(find.text(tier.wire), findsOneWidget);
        icons.add(TierPalette.styles[tier]!.icon);
      }
      expect(icons, hasLength(Tier.values.length));
    });
  });

  group('keyboard focus', () {
    testWidgets('losing the focus during a play shows the notice; one tap on '
        'the typing area restores it', (tester) async {
      await playUntil(tester, 9000, size: const Size(1280, 1400));
      const notice =
          'The typing area lost the keyboard. Click here, or press Tab until '
          'it is selected, to keep typing.';
      expect(find.text(notice), findsNothing);

      await loseFocus(tester);
      expect(find.text(notice), findsOneWidget);
      expect(
        find.text('Type the highlighted word, then press Space or Enter.'),
        findsNothing,
      );

      await tester.tap(find.byKey(typingFieldKey));
      await tester.pump();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'typing');
      expect(find.text(notice), findsNothing);
    });

    testWidgets('a tap on the notice restores the focus too', (tester) async {
      await playUntil(tester, 9000, size: const Size(1280, 1400));
      await loseFocus(tester);
      await tester.tap(find.textContaining('lost the keyboard'));
      await tester.pump();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'typing');
    });

    testWidgets('no notice before the start or while the game is paused', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      expect(find.textContaining('lost the keyboard'), findsNothing);
      await rig.start(tester);
      rig.player.pause();
      await rig.run(tester, 0);
      await loseFocus(tester);
      expect(find.textContaining('lost the keyboard'), findsNothing);
    });
  });

  group('layout', () {
    for (final (size, scale) in const [
      (Size(1280, 800), 1.0),
      (Size(1000, 700), 1.0),
      (Size(800, 700), 1.0),
      (Size(1280, 800), 2.0),
    ]) {
      testWidgets('nothing is drawn over the player rectangle with the popup, '
          'a locked word, a "Not yet" line and the focus notice at '
          '${size.width.toInt()} px, text scale $scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final rig = GameRig();
        await rig.pump(tester, size: size);
        await rig.start(tester);
        await rig.run(tester, 11000);
        await typeText(tester, 'Hello');
        await press(tester, LogicalKeyboardKey.space);
        expect(inPopup('PERFECT'), findsOneWidget);
        final player = size.width >= 1100
            ? const Size(640, 360)
            : size.width >= 800
            ? const Size(640, 360)
            : const Size(480, 270);
        expectPlayerAreaClear(tester, player);

        await loseFocus(tester);
        expect(find.textContaining('lost the keyboard'), findsOneWidget);
        expectPlayerAreaClear(tester, player);

        await rig.run(tester, 16000);
        expect(inPopup('MISS'), findsOneWidget);
        expectPlayerAreaClear(tester, player);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the popup sits in the lyrics panel, outside the player', (
      tester,
    ) async {
      await playUntil(tester, 11000);
      await typeText(tester, 'Hello');
      await press(tester, LogicalKeyboardKey.space);
      final popup = tester.getRect(find.byType(TierPopup));
      final lyrics = tester.getRect(find.byType(LyricsView));
      expect(lyrics.contains(popup.center), isTrue);
      expect(
        popup.overlaps(tester.getRect(find.byKey(playerAreaKey))),
        isFalse,
      );
    });
  });

  group('failures', () {
    testWidgets('a StateError of the session while typing or committing is '
        'reported to the screen', (tester) async {
      final session = _RefusingSession();
      addTearDown(session.dispose);
      var failures = 0;
      await tester.pumpWidget(
        MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: TypingArea(session: session, onFailure: () => failures++),
          ),
        ),
      );
      await tester.pump();
      await tester.showKeyboard(find.byKey(typingFieldKey));
      await tester.enterText(find.byKey(typingFieldKey), 'a');
      expect(failures, 1);
      await press(tester, LogicalKeyboardKey.space);
      expect(failures, 2);
    });
  });
}

/// A session that is playing and refuses every input with a [StateError].
class _RefusingSession extends GameSession {
  _RefusingSession()
    : super(
        timeline: testTimeline,
        player: SimulatedPlayer(durationMs: 60000),
        nowMs: () => 0,
      );

  @override
  SessionPhase get phase => SessionPhase.playing;

  @override
  bool type(String input) => throw StateError('refused');

  @override
  WordResult? commit() => throw StateError('refused');
}
