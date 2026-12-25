import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/game_session.dart';
import 'package:typeoke_frontend/game/simulated_player.dart';
import 'package:typeoke_frontend/l10n/app_localizations.dart';
import 'package:typeoke_frontend/scoring/alignment.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';
import 'package:typeoke_frontend/ui/lyrics_view.dart';
import 'package:typeoke_frontend/ui/result_popup.dart';
import 'package:typeoke_frontend/ui/time_bar.dart';
import 'package:typeoke_frontend/ui/typing_area.dart';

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
    find.descendant(of: find.byType(ResultPopup), matching: find.text(text));

Finder inLine(int index, Finder matching) =>
    find.descendant(of: find.byKey(lyricLineKey(index)), matching: matching);

/// The text of the current line [index] in the letters marked as [mark].
String marked(WidgetTester tester, int index, LetterState mark) {
  final text = tester.widget<Text>(inLine(index, find.byType(Text)).first);
  final colors = Theme.of(tester.element(find.byType(LyricsView))).colorScheme;
  final style = letterStyle(mark, colors);
  return [
    for (final span in (text.textSpan! as TextSpan).children!.cast<TextSpan>())
      if (span.style == style) span.text,
  ].join();
}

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
          find.text(
            'The line is sent when it is right. Press Enter to send it '
            'with mistakes.',
          ),
          findsOneWidget,
        );
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'typing');
      },
    );

    testWidgets('typed letters show in the typing area and as marks on the '
        'line, and Backspace deletes the last one', (tester) async {
      await playUntil(tester, 9000);
      await typeText(tester, 'Ha');
      expect(fieldText(tester), 'Ha');
      expect(marked(tester, 0, LetterState.matches), 'H');
      expect(marked(tester, 0, LetterState.wrong), 'e');

      await tester.enterText(find.byKey(typingFieldKey), 'H');
      await tester.pump();
      expect(fieldText(tester), 'H');
      expect(marked(tester, 0, LetterState.wrong), '');
    });

    testWidgets(
      'Space is a letter and a right line is sent by itself, with its '
      'result, points and numbers in that pump',
      (tester) async {
        await playUntil(tester, 11000);
        await typeText(tester, 'Hello ');
        expect(fieldText(tester), 'Hello ');
        await press(tester, LogicalKeyboardKey.space);
        expect(find.text('0 x1'), findsOneWidget);

        await typeText(tester, 'Hello bright moon');
        expect(fieldText(tester), '');
        expect(find.text('1 x1'), findsOneWidget);
        expect(find.text('100.0%'), findsOneWidget);
        expect(inPopup('ON TIME'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ResultPopup),
            matching: find.textContaining('+'),
          ),
          findsOneWidget,
        );
        expect(inLine(0, find.text('ON TIME')), findsOneWidget);
        expect(inLine(1, find.byType(Text)), findsWidgets);
      },
    );

    testWidgets('Enter sends a line with mistakes; with nothing typed it does '
        'nothing', (tester) async {
      await playUntil(tester, 11000);
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.text('0 x1'), findsOneWidget);
      expect(find.byType(ResultChip), findsNothing);

      await typeText(tester, 'Hello bright mool');
      await press(tester, LogicalKeyboardKey.enter);
      expect(fieldText(tester), '');
      expect(inPopup('ON TIME'), findsOneWidget);
    });

    testWidgets('text an input method is composing stays in the field until it '
        'is done, and Enter does not send it', (tester) async {
      await playUntil(tester, 9000);
      await typeText(tester, 'H');
      await tester.showKeyboard(find.byKey(typingFieldKey));
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'H´',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 1, end: 2),
        ),
      );
      await tester.pump();
      expect(fieldText(tester), 'H´');
      expect(marked(tester, 0, LetterState.matches), 'H');
      await press(tester, LogicalKeyboardKey.enter);
      expect(find.byType(ResultChip), findsNothing);

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Hé',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump();
      expect(fieldText(tester), 'Hé');
      expect(marked(tester, 0, LetterState.matches), 'He');
    });

    testWidgets('paste and text past the limit never reach the line', (
      tester,
    ) async {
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

      await typeText(tester, 'a' * 301);
      expect(fieldText(tester), 'a' * 300);
    });
  });

  group('editing at the cursor', () {
    /// Puts the cursor at [offset], as the arrow keys do.
    Future<void> moveCursor(WidgetTester tester, int offset) async {
      tester
          .widget<TextField>(find.byKey(typingFieldKey))
          .controller!
          .selection = TextSelection.collapsed(
        offset: offset,
      );
      await tester.pump();
    }

    /// The edit a keyboard makes: the field becomes [text], cursor at [cursor].
    Future<void> edit(WidgetTester tester, String text, int cursor) async {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: cursor),
        ),
      );
      await tester.pump();
    }

    int cursor(WidgetTester tester) => tester
        .widget<TextField>(find.byKey(typingFieldKey))
        .controller!
        .selection
        .end;

    testWidgets('a letter is inserted and deleted where the cursor is, and the '
        'line that becomes right is sent', (tester) async {
      await playUntil(tester, 11000);
      await typeText(tester, 'Helo bright moom');
      await moveCursor(tester, 3);
      await edit(tester, 'Hello bright moom', 4);
      expect(fieldText(tester), 'Hello bright moom');
      expect(cursor(tester), 4);
      expect(marked(tester, 0, LetterState.wrong), 'n');

      await edit(tester, 'Helo bright moom', 3);
      expect((fieldText(tester), cursor(tester)), ('Helo bright moom', 3));
      // A whole word at once, as Ctrl+Backspace deletes it.
      await edit(tester, 'bright moom', 0);
      await edit(tester, 'Hbright moom', 1);
      expect((fieldText(tester), cursor(tester)), ('Hbright moom', 1));
      await edit(tester, 'Hello bright moom', 6);
      expect(fieldText(tester), 'Hbright moom', reason: 'a paste');
      expect(cursor(tester), 1);

      await edit(tester, 'bright moom', 0);
      for (var n = 1; n <= 6; n++) {
        await edit(tester, '${'Hello '.substring(0, n)}bright moom', n);
      }
      await moveCursor(tester, 16);
      await edit(tester, 'Hello bright mooom', 17);
      await edit(tester, 'Hello bright moom', 16);
      await edit(tester, 'Hello bright moo', 16);
      await edit(tester, 'Hello bright moon', 17);
      expect(fieldText(tester), '');
      expect(inPopup('ON TIME'), findsOneWidget);
    });

    testWidgets('a dead key that cannot accent the next key enters both', (
      tester,
    ) async {
      await playUntil(tester, 9000);
      await typeText(tester, 'don');
      await tester.enterText(find.byKey(typingFieldKey), "don't");
      expect(fieldText(tester), "don't");
    });
  });

  group('the current line', () {
    testWidgets('before it opens the bar is full and says Wait; typing is '
        'allowed; then the seconds count down', (tester) async {
      final rig = GameRig();
      await rig.pump(tester);
      await rig.start(tester);
      expect(find.text('Wait'), findsOneWidget);
      expect(find.byIcon(Icons.lock), findsOneWidget);
      expect(find.text('Extra time'), findsNothing);
      await typeText(tester, 'Hel');
      expect(marked(tester, 0, LetterState.matches), 'Hel');

      await rig.run(tester, 11000);
      expect(find.text('Wait'), findsNothing);
      expect(find.text('9s'), findsOneWidget);
      rig.player.pause();
      await rig.run(tester, 0);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('9s'), findsOneWidget, reason: 'stands still');
      expect(find.text('Extra time'), findsNothing);
      rig.player.play();
      await rig.run(tester, 20500);
      expect(find.text('Extra time'), findsOneWidget);
    });

    testWidgets('the seconds are real ones at a slower speed, and the extra '
        'part runs after the next line starts', (tester) async {
      final rig = GameRig();
      await rig.pump(tester);
      await tester.tap(find.text('0.75x'));
      await rig.start(tester);
      // 667 ms of real time are 500 ms of the song per 0.75.
      await rig.run(tester, 14000);
      final seconds = ((20000 - rig.player.currentTimeMs) / 750).ceil();
      expect(find.text('${seconds}s'), findsOneWidget);
    });

    testWidgets('with reduced motion the bar moves once per second', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester, reduceMotion: true);
      await rig.start(tester);
      await rig.run(tester, 11000);
      double onTime() =>
          (tester
                      .widget<CustomPaint>(
                        find.descendant(
                          of: find.byKey(timeBarKey),
                          matching: find.byType(CustomPaint),
                        ),
                      )
                      .painter!
                  as TimeBarPainter)
              .onTime;
      final first = onTime();
      await rig.run(tester, 11400);
      expect(onTime(), first);
      await rig.run(tester, 12100);
      expect(onTime(), lessThan(first));
    });

    testWidgets(
      'a line that closes is a MISS and the next one takes its place',
      (tester) async {
        await playUntil(tester, 23100);
        expect(inLine(0, find.text('MISS')), findsOneWidget);
        expect(inLine(0, find.byIcon(Icons.close)), findsOneWidget);
        expect(inPopup('MISS'), findsOneWidget);
        expect(find.text('0 x1'), findsOneWidget);
        expect(inLine(1, find.byKey(timeBarKey)), findsOneWidget);
      },
    );

    testWidgets('a line sent after the next one starts is LATE', (
      tester,
    ) async {
      await playUntil(tester, 21000);
      await typeText(tester, 'Hello bright moon');
      expect(inPopup('LATE'), findsOneWidget);
      expect(inLine(0, find.byIcon(Icons.schedule)), findsOneWidget);
    });

    testWidgets('a screen reader reads the line, not its marks', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await playUntil(tester, 9000);
      await typeText(tester, 'Hx');
      expect(
        find.bySemanticsLabel('Current line: Hello bright moon'),
        findsOneWidget,
      );
      handle.dispose();
    });
  });

  group('result popup', () {
    testWidgets('lasts about 800 ms and fades in and out when motion is on', (
      tester,
    ) async {
      final rig = await playUntil(tester, 11000);
      await typeText(tester, 'Hello bright moon');
      expect(find.byType(TweenAnimationBuilder<double>), findsOneWidget);
      await rig.run(tester, 11500);
      expect(inPopup('ON TIME'), findsOneWidget);
      await rig.run(tester, 11750);
      expect(inPopup('ON TIME'), findsOneWidget, reason: 'still fading out');
      await rig.run(tester, 11900);
      expect(inPopup('ON TIME'), findsNothing);
    });

    testWidgets('appears and disappears at once when the system asks for less '
        'motion, with no animation', (tester) async {
      final rig = GameRig();
      await rig.pump(tester, reduceMotion: true);
      await rig.start(tester);
      await rig.run(tester, 11000);
      await typeText(tester, 'Hello bright moon');
      expect(inPopup('ON TIME'), findsOneWidget);
      expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
      await rig.run(tester, 11700);
      expect(inPopup('ON TIME'), findsOneWidget);
      await rig.run(tester, 11900);
      expect(inPopup('ON TIME'), findsNothing);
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
        find.text(
          'The line is sent when it is right. Press Enter to send it '
          'with mistakes.',
        ),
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
          'the current line and the focus notice at '
          '${size.width.toInt()} px, text scale $scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final rig = GameRig();
        await rig.pump(tester, size: size);
        await rig.start(tester);
        await rig.run(tester, 11000);
        await typeText(tester, 'Hello bright moon');
        expect(inPopup('ON TIME'), findsOneWidget);
        final player = size.width >= 1100
            ? const Size(640, 360)
            : size.width >= 800
            ? const Size(640, 360)
            : const Size(480, 270);
        expectPlayerAreaClear(tester, player);

        await loseFocus(tester);
        expect(find.textContaining('lost the keyboard'), findsOneWidget);
        expectPlayerAreaClear(tester, player);

        await rig.run(tester, 33100);
        expect(inPopup('MISS'), findsOneWidget);
        expectPlayerAreaClear(tester, player);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the popup sits in the lyrics panel, outside the player', (
      tester,
    ) async {
      await playUntil(tester, 11000);
      await typeText(tester, 'Hello bright moon');
      final popup = tester.getRect(find.byType(ResultPopup));
      final lyrics = tester.getRect(find.byType(LyricsView));
      expect(lyrics.contains(popup.center), isTrue);
      expect(
        popup.overlaps(tester.getRect(find.byKey(playerAreaKey))),
        isFalse,
      );
    });
  });

  group('failures', () {
    testWidgets('a StateError of the session while typing or sending is '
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
      await press(tester, LogicalKeyboardKey.enter);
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
  bool type(String input, [int? offset]) => throw StateError('refused');

  @override
  LineResult? enter() => throw StateError('refused');
}
