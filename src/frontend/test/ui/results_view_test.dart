import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/game/game_session.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/game/recording_export.dart';
import 'package:typeoke_frontend/game/results_breakdown.dart';
import 'package:typeoke_frontend/l10n/app_localizations.dart';
import 'package:typeoke_frontend/scoring/engine.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';
import 'package:typeoke_frontend/ui/results_view.dart';
import 'package:typeoke_frontend/ui/typing_area.dart';

import '../support/game_rig.dart';
import 'typing_area_test.dart' show press, typeText;

class _Saver implements RecordingSaver {
  final List<({String fileName, String json})> saved = [];

  @override
  void save({required String fileName, required String json}) =>
      saved.add((fileName: fileName, json: json));
}

/// Plays the whole song: some words right, one typo, one never typed, and runs
/// the video past the last line so the results view shows.
Future<void> finishPlay(
  WidgetTester tester,
  GameRig rig, {
  bool jump = false,
}) async {
  await rig.start(tester);
  for (final (at, word) in [
    (11000, 'Hello'),
    (12000, 'bright'),
    (13000, 'moon'),
    (21000, 'sk'),
    (31000, 'new'),
    (32000, 'day'),
    (41000, 'end'),
  ]) {
    await rig.run(tester, at);
    await typeText(tester, word);
    await press(tester, LogicalKeyboardKey.space);
    if (jump && at == 13000) {
      rig.player.seek(rig.player.currentTimeMs + 3000);
      await rig.run(tester, at + 100);
    }
  }
  await rig.run(tester, 50000);
}

String _percent(num fraction) => (NumberFormat.percentPattern(
  'en',
)..minimumFractionDigits = 1).format(fraction);

PlayResult _replayOf(String json) {
  final vector = jsonDecode(json) as Map<String, dynamic>;
  final outcome = replay(testTimeline, vector['settings'], vector['events']);
  return (outcome as Accepted<PlayResult>).value;
}

Finder _inBreakdown(Finder matching) =>
    find.descendant(of: find.byKey(resultsBreakdownKey), matching: matching);

Finder _inSummary(Finder matching) =>
    find.descendant(of: find.byKey(resultsSummaryKey), matching: matching);

void main() {
  group('the results view', () {
    testWidgets('shows every value equal to the replay of the play log', (
      tester,
    ) async {
      final saver = _Saver();
      final rig = GameRig(recordingSaver: saver);
      await rig.pump(tester);
      await finishPlay(tester, rig);

      expect(find.byKey(resultsSummaryKey), findsOneWidget);
      expect(find.byKey(resultsBreakdownKey), findsOneWidget);
      expect(find.byKey(typingFieldKey), findsNothing);

      await tester.tap(find.byKey(exportRecordingKey));
      await tester.pump();
      final json = saver.saved.single.json;
      final expected = _replayOf(json);
      final recorded =
          (jsonDecode(json) as Map<String, dynamic>)['expected']['result'];
      expect(resultToJson(expected), recorded);

      expect(
        _inSummary(
          find.text(NumberFormat.decimalPattern('en').format(expected.score)),
        ),
        findsOneWidget,
      );
      expect(_inSummary(find.text(expected.rank.wire)), findsOneWidget);
      expect(
        _inSummary(find.text(_percent(expected.accuracyBp / 10000))),
        findsOneWidget,
      );
      expect(
        _inSummary(find.text(_percent(expected.hitRateBp / 10000))),
        findsWidgets,
      );
      expect(
        _inSummary(find.text(expected.maxCombo.toString())),
        findsOneWidget,
      );
      expect(find.text('Results'), findsOneWidget);

      final lines = buildBreakdown(testTimeline, expected);
      expect(lines, hasLength(4));
      for (final line in lines) {
        expect(_inBreakdown(find.text('Line ${line.number}')), findsOneWidget);
        expect(_inBreakdown(find.text('${line.points} points')), findsWidgets);
        if (line.bonus > 0) {
          expect(
            _inBreakdown(find.text('+${line.bonus} line bonus')),
            findsWidgets,
          );
        } else {
          expect(_inBreakdown(find.textContaining('line bonus')), findsWidgets);
        }
        for (final word in line.words) {
          expect(_inBreakdown(find.text(word.text)), findsOneWidget);
          expect(
            _inBreakdown(find.text(_percent(word.accuracy))),
            findsWidgets,
          );
        }
      }
      final tiers = {
        for (final line in expected.lines)
          for (final word in line.words) word.tier.wire,
      };
      for (final tier in tiers) {
        expect(_inBreakdown(find.text(tier)), findsWidgets);
      }
    });

    testWidgets('names the two options the play used, not the current ones', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      await finishPlay(tester, rig);

      expect(_inSummary(find.text('Options used')), findsOneWidget);
      expect(_inSummary(find.text('Ignore accents: Off')), findsOneWidget);
      expect(_inSummary(find.text('Ignore letter case: On')), findsOneWidget);
    });

    testWidgets('a play that jumped says it is not eligible for leaderboards, '
        'and the persistent seek notice makes way for it', (tester) async {
      final rig = GameRig();
      await rig.pump(tester);
      await finishPlay(tester, rig, jump: true);

      const statement =
          'Not eligible for leaderboards: you jumped in the video.';
      expect(find.text(statement), findsOneWidget);
      expect(
        find.textContaining('will not be eligible for leaderboards'),
        findsNothing,
      );
    });

    testWidgets('a play that did not jump has no such statement', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await finishPlay(tester, rig);

      expect(
        find.textContaining('Not eligible for leaderboards'),
        findsNothing,
      );
    });

    testWidgets('the player stays in place and nothing is drawn over it', (
      tester,
    ) async {
      final rig = GameRig(recordingSaver: _Saver());
      await rig.pump(tester);
      await rig.start(tester);
      final before = tester.getRect(find.byKey(playerAreaKey));
      await finishPlay(tester, rig, jump: true);

      final after = tester.getRect(find.byKey(playerAreaKey));
      expect(after.size, before.size);
      expect(after.left, before.left);
      expectPlayerAreaClear(tester, const Size(640, 360));
    });

    testWidgets('the video stops when the play ends before the video does', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await finishPlay(tester, rig);

      expect(rig.player.state, PlayerState.paused);
    });

    testWidgets('Play again cues the same video at 0 in the same player and '
        'starts a new empty play', (tester) async {
      final rig = GameRig();
      await rig.pump(tester);
      await finishPlay(tester, rig);
      expect(find.byType(Switch), findsNothing);

      await tester.tap(find.byKey(playAgainKey));
      await tester.pump();

      expect(rig.player.disposed, isFalse);
      expect(rig.player.state, PlayerState.cued);
      expect(rig.player.currentTimeMs, 0);
      expect(find.byKey(resultsSummaryKey), findsNothing);
      expect(find.byKey(typingFieldKey), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);
      expect(
        find.text('You can change these until the song starts.'),
        findsOneWidget,
      );
      expect(find.text('–'), findsWidgets);

      rig.restartClock();
      await rig.start(tester);
      await rig.run(tester, 11000);
      await typeText(tester, 'Hello');
      await press(tester, LogicalKeyboardKey.space);
      expect(find.text('PERFECT'), findsWidgets);
      expect(find.byKey(resultsSummaryKey), findsNothing);
    });

    testWidgets('Play again starts from the remembered options', (
      tester,
    ) async {
      final settings = AppSettings();
      final rig = GameRig();
      await rig.pump(tester, settings: settings);
      await tester.tap(find.byType(Switch).last);
      await tester.pump();
      await finishPlay(tester, rig);
      await tester.tap(find.byKey(playAgainKey));
      await tester.pump();

      final toggles = tester.widgetList<Switch>(find.byType(Switch)).toList();
      expect(toggles.first.value, isTrue);
      expect(toggles.last.value, isFalse);
    });

    testWidgets('Play again has the focus when the results show', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await finishPlay(tester, rig);
      await tester.pump();

      final focused = FocusManager.instance.primaryFocus;
      expect(focused?.debugLabel, 'play-again');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.byKey(resultsSummaryKey), findsNothing);
    });

    testWidgets('the tab order is Play again, Back to songs, Export recording '
        'and the list, with a single Back to songs', (tester) async {
      final rig = GameRig(recordingSaver: _Saver());
      await rig.pump(tester);
      await finishPlay(tester, rig);
      await tester.pump();
      expect(find.text('Back to songs'), findsOneWidget);

      bool focusIn(Finder holder) {
        final focused = FocusManager.instance.primaryFocus!.context!;
        return find
            .descendant(
              of: holder,
              matching: find.byWidget(focused.widget),
              skipOffstage: false,
            )
            .evaluate()
            .isNotEmpty;
      }

      final back = find.widgetWithText(OutlinedButton, 'Back to songs');
      final steps = <bool>[];
      steps.add(focusIn(find.byKey(playAgainKey)));
      await press(tester, LogicalKeyboardKey.tab);
      steps.add(focusIn(back));
      await press(tester, LogicalKeyboardKey.tab);
      steps.add(focusIn(find.byKey(exportRecordingKey)));
      await press(tester, LogicalKeyboardKey.tab);
      steps.add(focusIn(find.byKey(resultsBreakdownKey)));
      expect(steps, [true, true, true, true]);
    });

    testWidgets('at text scale 2.0 nothing overflows and the list keeps its '
        'height', (tester) async {
      final rig = GameRig(recordingSaver: _Saver());
      await rig.pump(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pump();
      await finishPlay(tester, rig, jump: true);
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byKey(resultsSummaryKey), findsOneWidget);
      final box = find.descendant(
        of: find.byKey(resultsBreakdownKey),
        matching: find.byType(SingleChildScrollView),
      );
      expect(
        tester
            .getSize(
              find.ancestor(of: box, matching: find.byType(SizedBox)).first,
            )
            .height,
        260,
      );
      expectPlayerAreaClear(tester, const Size(640, 360));
    });

    testWidgets('Back to songs leaves the game screen', (tester) async {
      final rig = GameRig();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => GameScreen(
                    song: rig.song,
                    settings: AppSettings(),
                    createPlayer: rig.factory,
                    nowMs: () => rig.wall,
                    visibility: rig.visibility,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await finishPlay(tester, rig);

      await tester.tap(_inSummary(find.text('Back to songs')));
      await tester.pumpAndSettle();

      expect(find.byKey(resultsSummaryKey), findsNothing);
      expect(find.text('open'), findsOneWidget);
      expect(rig.player.disposed, isTrue);
    });

    testWidgets('the texts follow the language', (tester) async {
      final rig = GameRig();
      await rig.pump(tester, locale: const Locale('es'));
      await finishPlay(tester, rig);

      expect(find.text('Resultados'), findsOneWidget);
      expect(find.text('Jugar de nuevo'), findsOneWidget);
      expect(find.text('Línea 1'), findsOneWidget);
      expect(find.text('Línea por línea'), findsOneWidget);
    });
  });

  group('the development export', () {
    testWidgets('saves the golden vector as a file the player asked for', (
      tester,
    ) async {
      final saver = _Saver();
      final rig = GameRig(recordingSaver: saver);
      await rig.pump(tester);
      await finishPlay(tester, rig);
      expect(developmentBuild, isTrue);
      expect(find.text('Recording exported.'), findsNothing);

      await tester.tap(find.byKey(exportRecordingKey));
      await tester.pump();

      final file = saver.saved.single;
      expect(file.fileName, 'recording-test-song.json');
      final vector = jsonDecode(file.json) as Map<String, dynamic>;
      expect(vector['name'], 'recording-test-song');
      expect(vector.keys, containsAll(['timeline', 'settings', 'events']));
      expect(find.text('Recording exported.'), findsOneWidget);
    });

    testWidgets('is absent when no saver is given (the release build)', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await finishPlay(tester, rig);

      expect(find.byKey(resultsSummaryKey), findsOneWidget);
      expect(find.byKey(exportRecordingKey), findsNothing);
      expect(find.text('Export recording'), findsNothing);
    });

    testWidgets('is absent before the play ends', (tester) async {
      final rig = GameRig(recordingSaver: _Saver());
      await rig.pump(tester);
      await rig.start(tester);

      expect(find.byKey(exportRecordingKey), findsNothing);
    });
  });

  group('the line by line list', () {
    final lines = [
      for (var n = 1; n <= 12; n++)
        BreakdownLine(
          number: n,
          points: n * 10,
          bonus: 0,
          words: const [
            BreakdownWord(
              text: 'word',
              tier: Tier.great,
              points: 5,
              accuracy: 0.5,
            ),
          ],
        ),
    ];

    Future<ScrollController> pumpList(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ResultsBreakdown(lines: lines)),
        ),
      );
      await tester.pump();
      return tester
          .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .controller!;
    }

    testWidgets('scrolls with the arrow keys and Page Up and Page Down when '
        'it has the focus', (tester) async {
      final scroll = await pumpList(tester);
      Focus.of(tester.element(find.text('Line 1'))).requestFocus();
      await tester.pump();

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(scroll.offset, 48);
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(scroll.offset, greaterThan(150));
      final afterPage = scroll.offset;
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(scroll.offset, afterPage - 48);
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(scroll.offset, lessThan(afterPage - 48));
      for (var n = 0; n < 20; n++) {
        await press(tester, LogicalKeyboardKey.pageDown);
      }
      expect(scroll.offset, scroll.position.maxScrollExtent);
      for (var n = 0; n < 20; n++) {
        await press(tester, LogicalKeyboardKey.pageUp);
      }
      expect(scroll.offset, 0);
    });
  });
}
