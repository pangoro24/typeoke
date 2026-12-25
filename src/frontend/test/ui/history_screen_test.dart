import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/ui/history_screen.dart';
import 'package:typeoke_frontend/ui/play_screen.dart';

import '../support/account_support.dart';
import '../support/history_support.dart';
import '../support/play_support.dart';

void _openOn(WidgetTester tester, String route, [Size? size]) {
  tester.view.physicalSize = size ?? const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.defaultRouteNameTestValue = route;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
}

Future<AccountRig> _pump(
  WidgetTester tester, {
  required List<Map<String, Object?>> entries,
  String? next,
  AppSettings? settings,
}) async {
  _openOn(tester, '/history');
  final rig = await AccountRig.create();
  rig.plays = () => jsonReply(historyBody(entries, next: next));
  await tester.pumpWidget(playApp(rig, settings: settings));
  await tester.pumpAndSettle();
  return rig;
}

/// True when the control showing [text] has the keyboard.
bool _focused(WidgetTester tester, String text) =>
    Focus.of(tester.element(find.text(text))).hasPrimaryFocus;

void main() {
  testWidgets('the total and each accepted play, newest first', (tester) async {
    await _pump(tester, entries: variedPlays());

    expect(find.text('Lifetime total'), findsOneWidget);
    expect(find.text('12,480'), findsOneWidget);
    expect(find.text('Morning Road'), findsOneWidget);
    expect(find.text('An artist'), findsNWidgets(4));
    // The start time of the entries, shown in the player's time (UTC here).
    expect(find.textContaining('Dec 13, 2026'), findsNWidgets(4));
    expect(find.text('3,480'), findsOneWidget);
    expect(find.text('Rank A'), findsNWidgets(2));
    expect(find.text('90.0%'), findsNWidgets(2));
    expect(find.text('Accents ignored'), findsNWidgets(2));
    expect(find.text('Case counted'), findsNWidgets(2));
    expect(find.text('Speed 1x'), findsOneWidget);
    expect(find.text('Speed 0.75x'), findsOneWidget);
    expect(find.text('Jumped'), findsOneWidget);
    expect(find.byIcon(Icons.fast_forward), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Morning Road')).dy,
      lessThan(tester.getTopLeft(find.text('Paper Boats')).dy),
    );
    expect(find.text('Load more'), findsNothing);
  });

  testWidgets('a play that did not count has a mark and no score', (
    tester,
  ) async {
    await _pump(
      tester,
      entries: [
        for (final (i, reason) in [
          'MALFORMED_EVENT_LOG',
          'IMPLAUSIBLE_TYPING_SPEED',
          'IMPLAUSIBLE_PLAY_DURATION',
          'SOMETHING_NEW',
        ].indexed)
          {
            ...playEntry('aaaaaaaaaa$i', 'Song $i', status: 'rejected'),
            'reason': reason,
          },
        playEntry('bbbbbbbbbbb', 'Left', status: 'abandoned'),
        playEntry('ccccccccccc', 'Late', status: 'expired'),
      ],
    );

    for (final text in [
      'Not counted: the recording of your typing was damaged.',
      'Not counted: the typing was faster than a person can type.',
      'Not counted: the song advanced faster than real time.',
      'Not counted',
      'Abandoned',
      'Expired',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.byIcon(Icons.block), findsNWidgets(4));
    expect(find.byIcon(Icons.logout), findsOneWidget);
    expect(find.byIcon(Icons.timer_off), findsOneWidget);
    expect(find.textContaining('Rank'), findsNothing);
    expect(find.textContaining('%'), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('Left[\\s\\S]*Abandoned')),
      findsOneWidget,
    );
  });

  testWidgets('no plays: total 0 and a way to Play', (tester) async {
    _openOn(tester, '/history');
    final rig = await AccountRig.create();
    await tester.pumpWidget(playApp(rig));
    await tester.pumpAndSettle();
    expect(find.text('Lifetime total'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(
      find.text('No plays yet. Play a song and your scores appear here.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Go to Play'));
    await tester.pumpAndSettle();

    expect(find.byKey(PlayScreen.screenKey), findsOneWidget);
  });

  testWidgets('loading, then an error with Retry', (tester) async {
    _openOn(tester, '/history');
    final rig = await AccountRig.create();
    rig.plays = () => errorReply('INTERNAL_ERROR', 500);
    final gate = Completer<void>();
    rig.gate = gate.future;
    await tester.pumpWidget(playApp(rig));
    await tester.pump();
    expect(find.text('Loading…'), findsOneWidget);
    expect(find.text('Lifetime total'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Could not load your history.'), findsOneWidget);

    rig.plays = () => jsonReply(historyBody(variedPlays()));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Morning Road'), findsOneWidget);
    expect(find.text('Could not load your history.'), findsNothing);
  });

  testWidgets('Load more keeps the rows, also when it fails', (tester) async {
    final rig = await _pump(tester, entries: variedPlays(), next: 'two');
    final gate = Completer<void>();
    rig.gate = gate.future;
    rig.plays = () => errorReply('INTERNAL_ERROR', 500);

    await tester.tap(find.text('Load more'));
    await tester.pump();
    expect(find.text('Loading…'), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('Could not load your history.'), findsOneWidget);
    expect(find.text('Morning Road'), findsOneWidget);

    rig.plays = () =>
        jsonReply(historyBody([playEntry('eeeeeeeeeee', 'Last One')]));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Morning Road'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Last One'),
      100,
      scrollable: find.descendant(
        of: find.byKey(HistoryScreen.screenKey),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('Load more'), findsNothing);
    expect(find.text('Could not load your history.'), findsNothing);
  });

  testWidgets('the first page is loaded again each time History opens', (
    tester,
  ) async {
    final rig = await _pump(tester, entries: variedPlays());
    rig.plays = () =>
        jsonReply(historyBody([playEntry('eeeeeeeeeee', 'Fresh One')]));

    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    expect(find.text('Fresh One'), findsOneWidget);
    expect(find.text('Morning Road'), findsNothing);
  });

  testWidgets('the first row takes the focus and Tab walks the rows', (
    tester,
  ) async {
    await _pump(tester, entries: variedPlays(), next: 'two');
    bool focused(String title) =>
        Focus.of(tester.element(find.text(title))).hasPrimaryFocus;

    expect(focused('Morning Road'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focused('Paper Boats'), isTrue);
  });

  testWidgets('a failed Load more leaves the focus on Retry', (tester) async {
    final rig = await _pump(tester, entries: variedPlays(), next: 'two');
    rig.plays = () => errorReply('INTERNAL_ERROR', 500);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(_focused(tester, 'Load more'), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_focused(tester, 'Retry'), isTrue);

    rig.plays = () =>
        jsonReply(historyBody([playEntry('eeeeeeeeeee', 'Last One')]));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(_focused(tester, 'Last One'), isTrue);
  });

  testWidgets('switching destinations keeps the loaded pages and the scroll', (
    tester,
  ) async {
    Map<String, Object?> at(int i) => {
      ...playEntry('aaaaaaaaaaa', 'Song $i'),
      'startedAt': DateTime.utc(2026, 12, 1, 23 - i).toIso8601String(),
    };
    final rig = await _pump(
      tester,
      entries: [for (var i = 1; i < 9; i++) at(i)],
      next: 'two',
    );
    final list = find.descendant(
      of: find.byKey(HistoryScreen.screenKey),
      matching: find.byType(Scrollable),
    );
    double offset() => tester.state<ScrollableState>(list).position.pixels;

    rig.plays = () => jsonReply(historyBody([at(9), at(10)]));
    await tester.scrollUntilVisible(
      find.text('Load more'),
      100,
      scrollable: list,
    );
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Song 10'),
      100,
      scrollable: list,
    );
    final before = offset();
    rig.plays = () => jsonReply(
      historyBody([for (var i = 0; i < 9; i++) at(i)], next: 'two'),
    );

    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    expect(offset(), before);
    expect(find.text('Song 10'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Song 0'),
      -100,
      scrollable: list,
    );
  });

  testWidgets('a failed refresh keeps the list and offers Retry', (
    tester,
  ) async {
    final rig = await _pump(tester, entries: variedPlays());
    rig.plays = () => errorReply('INTERNAL_ERROR', 500);
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    expect(find.text('Could not load your history.'), findsOneWidget);
    expect(find.text('Morning Road'), findsOneWidget);

    rig.plays = () => jsonReply(historyBody(variedPlays()));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load your history.'), findsNothing);
  });

  testWidgets('a status this version does not know shows no result', (
    tester,
  ) async {
    await _pump(
      tester,
      entries: [playEntry('aaaaaaaaaaa', 'Odd One', status: 'something-new')],
    );

    expect(find.text('Odd One'), findsOneWidget);
    expect(find.text('An artist'), findsOneWidget);
    expect(find.textContaining('Rank'), findsNothing);
    expect(find.text('Accents ignored'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('signing out while the history loads shows nothing of it', (
    tester,
  ) async {
    _openOn(tester, '/history');
    final rig = await AccountRig.create();
    rig.plays = () => jsonReply(historyBody(variedPlays()));
    final gate = Completer<void>();
    rig.gate = gate.future;
    await tester.pumpWidget(playApp(rig));
    await tester.pump();

    await rig.session.signOut();
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();

    expect(find.byKey(HistoryScreen.screenKey), findsNothing);
    expect(find.text('Morning Road'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (name, status, text) in [
    ('empty', 200, 'No plays yet. Play a song and your scores appear here.'),
    ('error', 500, 'Could not load your history.'),
  ]) {
    testWidgets('the $name state fits with text at 200 %', (tester) async {
      _openOn(tester, '/history', const Size(412, 915));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final rig = await AccountRig.create();
      if (status != 200) {
        rig.plays = () => errorReply('INTERNAL_ERROR', status);
      }
      await tester.pumpWidget(
        playApp(rig, settings: AppSettings()..dismissDeviceNotice()),
      );
      await tester.pumpAndSettle();

      expect(find.text(text), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Spanish, narrow window and text at 200 % fit', (tester) async {
    _openOn(tester, '/history', const Size(412, 915));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final rig = await AccountRig.create();
    rig.plays = () => jsonReply(historyBody(variedPlays(), next: 'two'));
    final settings = AppSettings()
      ..dismissDeviceNotice()
      ..language = AppLanguage.es;
    await tester.pumpWidget(playApp(rig, settings: settings));
    await tester.pumpAndSettle();

    expect(find.text('Total histórico'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
