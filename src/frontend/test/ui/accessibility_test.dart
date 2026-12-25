import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/l10n/app_localizations.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/ui/device_notice.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';
import 'package:typeoke_frontend/ui/lyrics_view.dart';
import 'package:typeoke_frontend/ui/theme.dart';
import 'package:typeoke_frontend/ui/result_popup.dart';

import '../support/fake_visibility.dart';
import '../support/game_rig.dart';
import '../support/song_fixtures.dart';
import 'results_view_test.dart' show finishPlay;
import 'typing_area_test.dart' show press, typeText;
import '../support/app_support.dart';

// ---------------------------------------------------------------------------
// Color helpers (WCAG contrast, CIE76 distance, Machado 2009 simulation).
// ---------------------------------------------------------------------------

double _linear(double channel) => channel <= 0.04045
    ? channel / 12.92
    : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();

List<double> _rgb(Color color) => [
  _linear(color.r),
  _linear(color.g),
  _linear(color.b),
];

double _luminance(Color color) {
  final c = _rgb(color);
  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}

double contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

List<double> _lab(List<double> linear) {
  final x =
      (0.4124564 * linear[0] + 0.3575761 * linear[1] + 0.1804375 * linear[2]) /
      0.95047;
  final y =
      0.2126729 * linear[0] + 0.7151522 * linear[1] + 0.072175 * linear[2];
  final z =
      (0.0193339 * linear[0] + 0.119192 * linear[1] + 0.9503041 * linear[2]) /
      1.08883;
  double f(double t) => t > 216 / 24389
      ? math.pow(t, 1 / 3).toDouble()
      : (24389 / 27 * t + 16) / 116;
  final fx = f(x);
  final fy = f(y);
  final fz = f(z);
  return [116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)];
}

/// Full-severity matrices of Machado, Oliveira and Fernandes (2009), applied to
/// linear RGB.
const Map<String, List<List<double>>> _vision = {
  'normal': [
    [1, 0, 0],
    [0, 1, 0],
    [0, 0, 1],
  ],
  'protanopia': [
    [0.152286, 1.052583, -0.204868],
    [0.114503, 0.786281, 0.099216],
    [-0.003882, -0.048116, 1.051998],
  ],
  'deuteranopia': [
    [0.367322, 0.860646, -0.227968],
    [0.280085, 0.672501, 0.047413],
    [-0.011820, 0.042940, 0.968881],
  ],
  'tritanopia': [
    [1.255528, -0.076749, -0.178779],
    [-0.078411, 0.930809, 0.147602],
    [0.004733, 0.691367, 0.303900],
  ],
};

List<double> _simulatedLab(Color color, List<List<double>> matrix) {
  final c = _rgb(color);
  return _lab([
    for (final row in matrix)
      (row[0] * c[0] + row[1] * c[1] + row[2] * c[2]).clamp(0.0, 1.0),
  ]);
}

double _deltaE(List<double> a, List<double> b) => math.sqrt(
  math.pow(a[0] - b[0], 2) +
      math.pow(a[1] - b[1], 2) +
      math.pow(a[2] - b[2], 2),
);

/// The smallest distance between any two result fills under [vision].
double smallestResultDistance(String vision) {
  final matrix = _vision[vision]!;
  final labs = [
    for (final style in resultStyles.values) _simulatedLab(style.fill, matrix),
  ];
  var smallest = double.infinity;
  for (var i = 0; i < labs.length; i++) {
    for (var j = i + 1; j < labs.length; j++) {
      smallest = math.min(smallest, _deltaE(labs[i], labs[j]));
    }
  }
  return smallest;
}

// ---------------------------------------------------------------------------
// Keyboard helpers.
// ---------------------------------------------------------------------------

/// A short name for the control that holds the keyboard focus.
String focused(WidgetTester tester) {
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  if (node == null || context == null) return 'none';
  if (node.debugLabel == 'breakdown') return 'breakdown';
  if (node.debugLabel == 'speed') return 'speed';
  final field = context.findAncestorWidgetOfExactType<TextField>();
  if (field?.decoration?.labelText == 'YouTube link') return 'link field';
  if (context.findAncestorWidgetOfExactType<EditableText>() != null ||
      context.widget is EditableText) {
    return 'typing area';
  }
  if (context.findAncestorWidgetOfExactType<Switch>() != null) return 'switch';
  String? text;
  void visit(Element element) {
    final widget = element.widget;
    if (text == null && widget is Text && widget.data != null) {
      text = widget.data;
      return;
    }
    element.visitChildren(visit);
  }

  (context as Element).visitChildren(visit);
  return text ?? node.debugLabel ?? 'unknown';
}

/// Presses Tab from the current focus until a control repeats and returns the
/// cycle, starting at [first].
Future<List<String>> tabCycle(WidgetTester tester, String first) async {
  final seen = <String>[];
  final start = FocusManager.instance.primaryFocus;
  for (var i = 0; i < 20; i++) {
    seen.add(focused(tester));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    // Back on the very first control (a lone stop included): cycle complete.
    if (identical(FocusManager.instance.primaryFocus, start)) break;
  }
  final at = seen.indexOf(first);
  expect(at, isNonNegative, reason: '$first is reachable: $seen');
  return [...seen.sublist(at), ...seen.sublist(0, at)];
}

/// The default page transition of Material (its widget type is private).
final Finder _zoomTransition = find.byWidgetPredicate(
  (widget) => widget.runtimeType.toString().contains('ZoomPageTransition'),
);

Widget fullApp({
  AppSettings? settings,
  PrimaryPointer pointer = const FinePointer(),
}) => testApp(
  settings: settings ?? AppSettings(),
  fixtures: Future.value(mixedFixtures),
  createPlayer: simulatedPlayers(),
  visibility: FakeVisibility(),
  pointer: pointer,
);

class _Coarse implements PrimaryPointer {
  @override
  bool get isCoarse => true;
}

Future<void> setView(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  group('result colors', () {
    test('every result has its own icon and a text color that reads on the '
        'fill, as does a wrong letter', () {
      final icons = {for (final s in resultStyles.values) s.icon};
      expect(icons, hasLength(Timing.values.length));
      for (final timing in Timing.values) {
        final style = resultStyles[timing]!;
        expect(
          contrast(style.fill, style.onFill),
          greaterThanOrEqualTo(4.5),
          reason: timing.name,
        );
      }
      expect(
        contrast(wrongLetterFill, wrongLetterText),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('results stay apart under the three forms of color blindness', () {
      for (final vision in _vision.keys) {
        expect(
          smallestResultDistance(vision),
          greaterThanOrEqualTo(20),
          reason: vision,
        );
      }
    });

    testWidgets('a chip always shows the result name and its icon', (
      tester,
    ) async {
      for (final timing in Timing.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            locale: const Locale('es'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(body: ResultChip(timing: timing)),
          ),
        );
        expect(find.text(timing.wire.replaceAll('_', ' ')), findsOneWidget);
        expect(find.byIcon(resultStyles[timing]!.icon), findsOneWidget);
      }
    });
  });

  group('contrast of the real color schemes', () {
    for (final brightness in Brightness.values) {
      test('${brightness.name}: text pairs reach 4.5:1', () {
        final theme = brightness == Brightness.light
            ? AppTheme.light()
            : AppTheme.dark();
        final c = theme.colorScheme;
        final pairs = <String, (Color, Color)>{
          'onSurface/surface': (c.onSurface, c.surface),
          'onSurface/surfaceContainer': (c.onSurface, c.surfaceContainer),
          'onSurfaceVariant/surface': (c.onSurfaceVariant, c.surface),
          'onSurfaceVariant/surfaceContainer': (
            c.onSurfaceVariant,
            c.surfaceContainer,
          ),
          'onPrimary/primary': (c.onPrimary, c.primary),
          'onPrimaryContainer/primaryContainer': (
            c.onPrimaryContainer,
            c.primaryContainer,
          ),
          'onSecondaryContainer/secondaryContainer': (
            c.onSecondaryContainer,
            c.secondaryContainer,
          ),
          'onError/error': (c.onError, c.error),
          'onErrorContainer/errorContainer': (
            c.onErrorContainer,
            c.errorContainer,
          ),
          'primary/surface': (c.primary, c.surface),
          'error/surface': (c.error, c.surface),
        };
        for (final entry in pairs.entries) {
          expect(
            contrast(entry.value.$1, entry.value.$2),
            greaterThanOrEqualTo(4.5),
            reason: entry.key,
          );
        }
      });

      test(
        '${brightness.name}: outlines, focus ring and lock icon reach 3:1',
        () {
          final theme = brightness == Brightness.light
              ? AppTheme.light()
              : AppTheme.dark();
          final c = theme.colorScheme;
          final pairs = <String, (Color, Color)>{
            'outline/surface': (c.outline, c.surface),
            'outline/surfaceContainer': (c.outline, c.surfaceContainer),
            'focus ring/surface': (c.primary, c.surface),
            'focus ring/surfaceContainer': (c.primary, c.surfaceContainer),
            'focus ring/primaryContainer': (c.primary, c.primaryContainer),
            'lock icon/surface': (c.onSurfaceVariant, c.surface),
          };
          for (final entry in pairs.entries) {
            expect(
              contrast(entry.value.$1, entry.value.$2),
              greaterThanOrEqualTo(3),
              reason: entry.key,
            );
          }
        },
      );
    }

    test('the focus ring is 2 px, offset 2 px (ui-brief)', () {
      expect(AppFocus.width, 2);
      expect(AppFocus.offset, 2);
    });

    testWidgets('a focused control shows the ring in the primary color', (
      tester,
    ) async {
      await setView(tester, const Size(1280, 800));
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(FocusRing).first);
      final ring = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(FocusRing),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((decoration) => decoration.border)
          .whereType<Border>()
          .firstWhere((border) => border.top.color.a > 0);
      expect(ring.top.width, AppFocus.width);
      expect(ring.top.color, Theme.of(context).colorScheme.primary);
    });
  });

  group('the device notice (16.6, A28)', () {
    test('applies under 1280 x 720 or with a coarse pointer', () {
      expect(
        deviceNoticeApplies(const Size(1280, 720), coarsePointer: false),
        isFalse,
      );
      expect(
        deviceNoticeApplies(const Size(1279, 800), coarsePointer: false),
        isTrue,
      );
      expect(
        deviceNoticeApplies(const Size(1920, 719), coarsePointer: false),
        isTrue,
      );
      expect(
        deviceNoticeApplies(const Size(1920, 1080), coarsePointer: true),
        isTrue,
      );
    });

    testWidgets('shows at 1024 x 768, then Continue anyway hides it', (
      tester,
    ) async {
      await setView(tester, const Size(1024, 768));
      final settings = AppSettings();
      await tester.pumpWidget(fullApp(settings: settings));
      await tester.pumpAndSettle();
      expect(find.textContaining('works best on a computer'), findsOneWidget);
      expect(find.text('Continue anyway'), findsOneWidget);
      // The banner pushes the screen down; it never covers it.
      expect(
        tester.getBottomLeft(find.textContaining('works best')).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byType(TextField)).dy),
      );

      await tester.tap(find.text('Continue anyway'));
      await tester.pumpAndSettle();
      expect(find.text('Continue anyway'), findsNothing);
      expect(settings.deviceNoticeDismissed, isTrue);
    });

    testWidgets('is absent at 1280 x 720 with a fine pointer', (tester) async {
      await setView(tester, const Size(1280, 720));
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      expect(find.text('Continue anyway'), findsNothing);
    });

    testWidgets('shows with a coarse pointer on a large window', (
      tester,
    ) async {
      await setView(tester, const Size(1920, 1080));
      await tester.pumpWidget(fullApp(pointer: _Coarse()));
      await tester.pumpAndSettle();
      expect(find.text('Continue anyway'), findsOneWidget);
    });

    testWidgets('is written in Spanish when the language is Spanish', (
      tester,
    ) async {
      await setView(tester, const Size(1024, 768));
      final settings = AppSettings()..language = AppLanguage.es;
      await tester.pumpWidget(fullApp(settings: settings));
      await tester.pumpAndSettle();
      expect(find.text('Continuar de todos modos'), findsOneWidget);
    });

    testWidgets('never overlaps the player rectangle of the game screen', (
      tester,
    ) async {
      await setView(tester, const Size(1024, 768));
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Typing Practice Walk'));
      await tester.pumpAndSettle();
      expect(find.text('Continue anyway'), findsOneWidget);
      final player = tester.getRect(find.byKey(playerAreaKey));
      final notice = tester
          .getRect(find.textContaining('works best'))
          .expandToInclude(tester.getRect(find.text('Continue anyway')));
      expect(notice.overlaps(player), isFalse);
      expect(notice.bottom, lessThanOrEqualTo(player.top));
      // The player keeps its reserved size and nothing else enters it.
      expect(player.width, greaterThanOrEqualTo(480));
      expect(player.height, greaterThanOrEqualTo(270));
    });

    testWidgets('on the game screen Continue anyway is first and dismisses', (
      tester,
    ) async {
      await setView(tester, const Size(1024, 768));
      final settings = AppSettings();
      await tester.pumpWidget(fullApp(settings: settings));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Typing Practice Walk'));
      await tester.pumpAndSettle();
      expect(await tabCycle(tester, 'Continue anyway'), [
        'Continue anyway',
        'Back to songs',
        'switch',
        'switch',
        'speed',
        'Start',
        'typing area',
      ]);
      final before = tester.getRect(find.byKey(playerAreaKey));
      await tester.tap(find.text('Continue anyway'));
      await tester.pumpAndSettle();
      expect(find.text('Continue anyway'), findsNothing);
      expect(tester.getSize(find.byKey(playerAreaKey)), before.size);
    });

    testWidgets('is the first Tab stop from a fresh focus, then the menu, the '
        'app bar controls and the content', (tester) async {
      await setView(tester, const Size(1024, 768));
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      final stops = <String>[];
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        stops.add(focused(tester));
      }
      expect(stops, [
        'Continue anyway',
        'Play',
        'History',
        'Account',
        'English',
        'Español',
        'switch',
        'link field',
        'Check song',
        'Typing Practice Walk',
        'Practica de Escritura en el Parque',
        'broken-song.json',
      ]);
    });

    testWidgets('starts the Tab cycle of Play', (tester) async {
      await setView(tester, const Size(1024, 768));
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      final cycle = await tabCycle(tester, 'Continue anyway');
      expect(cycle, [
        'Continue anyway',
        'Play',
        'History',
        'Account',
        'English',
        'Español',
        'switch',
        'link field',
        'Check song',
        'Typing Practice Walk',
        'Practica de Escritura en el Parque',
        'broken-song.json',
      ]);
    });
  });

  group('keyboard only (16.1)', () {
    testWidgets('Play: the field, Check song, the rows and the menu by Tab', (
      tester,
    ) async {
      await setView(tester, const Size(1280, 800));
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      // The link field has the focus when Play opens.
      expect(focused(tester), 'link field');
      final cycle = await tabCycle(tester, 'English');
      expect(cycle, [
        'English',
        'Español',
        'switch',
        'link field',
        'Check song',
        'Typing Practice Walk',
        'Practica de Escritura en el Parque',
        'broken-song.json',
        'Play',
        'History',
        'Account',
      ]);
    });

    testWidgets('the language and reduce-motion switches work by keyboard', (
      tester,
    ) async {
      await setView(tester, const Size(1280, 800));
      final settings = AppSettings();
      await tester.pumpWidget(fullApp(settings: settings));
      await tester.pumpAndSettle();
      await tabCycle(tester, 'English');
      // Focus is back on the link field; walk to the Spanish segment.
      while (focused(tester) != 'Español') {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await press(tester, LogicalKeyboardKey.enter);
      expect(settings.language, AppLanguage.es);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focused(tester), 'switch');
      await press(tester, LogicalKeyboardKey.space);
      expect(settings.reduceMotion, isTrue);
    });

    testWidgets('a song opens with Enter and the game starts with Enter', (
      tester,
    ) async {
      await setView(tester, const Size(1280, 800));
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      while (focused(tester) != 'Typing Practice Walk') {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await press(tester, LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(GameScreen), findsOneWidget);
      expect(focused(tester), 'Start');
    });

    testWidgets('an unavailable row can be focused and Enter does nothing', (
      tester,
    ) async {
      await setView(tester, const Size(1280, 800));
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      while (focused(tester) != 'broken-song.json') {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await press(tester, LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(GameScreen), findsNothing);
    });

    testWidgets('game ready: Back, both options, speed, Start, typing area', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      expect(focused(tester), 'Start');
      expect(await tabCycle(tester, 'Back to songs'), [
        'Back to songs',
        'switch',
        'switch',
        'speed',
        'Start',
        'typing area',
      ]);
    });

    testWidgets('the arrow keys change the speed, at its single Tab stop', (
      tester,
    ) async {
      final rig = GameRig();
      final settings = AppSettings();
      await rig.pump(tester, settings: settings);
      expect(await tabCycle(tester, 'speed'), contains('speed'));
      while (focused(tester) != 'speed') {
        await press(tester, LogicalKeyboardKey.tab);
      }
      for (final (key, expected) in [
        (LogicalKeyboardKey.arrowRight, 90),
        (LogicalKeyboardKey.arrowDown, 80),
        (LogicalKeyboardKey.arrowRight, 75),
        (LogicalKeyboardKey.arrowRight, 75),
        (LogicalKeyboardKey.arrowLeft, 80),
        (LogicalKeyboardKey.arrowUp, 90),
      ]) {
        await press(tester, key);
        expect(settings.playerOptions.speedPct, expected);
        expect(focused(tester), 'speed');
      }
    });

    testWidgets('game playing: Back, then the typing area with the focus', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await rig.start(tester);
      expect(focused(tester), 'typing area');
      expect(await tabCycle(tester, 'Back to songs'), [
        'Back to songs',
        'typing area',
      ]);
    });

    testWidgets('game paused: Back, Resume, typing area, Resume has focus', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await rig.start(tester);
      rig.player.pause();
      await rig.run(tester, 0);
      await tester.pump();
      expect(focused(tester), 'Resume');
      expect(await tabCycle(tester, 'Back to songs'), [
        'Back to songs',
        'Resume',
        'typing area',
      ]);
    });

    testWidgets('results: Play again has focus; then Back and the line list', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await finishPlay(tester, rig);
      expect(focused(tester), 'Play again');
      final cycle = await tabCycle(tester, 'Play again');
      expect(cycle, ['Play again', 'Back to songs', 'breakdown']);
    });

    testWidgets('game error: Back to songs has focus and is the only action', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      rig.player.raiseError(PlayerErrorReason.playbackError);
      await tester.pump();
      expect(focused(tester), 'Back to songs');
      expect(find.text('Back to songs'), findsOneWidget);
      expect(await tabCycle(tester, 'Back to songs'), ['Back to songs']);
    });

    testWidgets(
      'Enter on the focused Start button starts the play and moves focus',
      (tester) async {
        final rig = GameRig();
        await rig.pump(tester);
        await press(tester, LogicalKeyboardKey.enter);
        await tester.pump();
        expect(find.text('Fixed for this play.'), findsOneWidget);
        await typeText(tester, 'He');
        expect(focused(tester), 'typing area');
      },
    );
  });

  group('reduced motion (16.3)', () {
    Future<void> changeLine(WidgetTester tester, GameRig rig) async {
      await rig.start(tester);
      await rig.run(tester, 11000);
      await typeText(tester, 'Hello bright moon');
      await rig.run(tester, 14000);
    }

    testWidgets('normal motion: the popup and the lane slide run animations', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await rig.start(tester);
      await rig.run(tester, 11000);
      await typeText(tester, 'Hello bright moon');
      expect(find.text('ON TIME'), findsWidgets);
      await tester.pump(const Duration(milliseconds: 20));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    });

    testWidgets('the system setting alone makes the popup instant', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester, reduceMotion: true);
      await rig.start(tester);
      await rig.run(tester, 11000);
      await typeText(tester, 'Hello bright moon');
      // The text field scrolls its caret into view for 100 ms; wait it out.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('ON TIME'), findsWidgets);
      expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('the in-app switch alone makes the popup instant', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester, settings: AppSettings()..reduceMotion = true);
      await rig.start(tester);
      await rig.run(tester, 11000);
      await typeText(tester, 'Hello bright moon');
      // The text field scrolls its caret into view for 100 ms; wait it out.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('ON TIME'), findsWidgets);
      expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
    });

    Future<void> typeLine(
      WidgetTester tester,
      GameRig rig,
      (int, String) line,
    ) async {
      await rig.run(tester, line.$1);
      await typeText(tester, line.$2);
    }

    const secondLine = (21000, 'sky up');
    const thirdLine = (31000, 'new day');

    testWidgets('lyric lanes slide when the line changes, normal motion', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await changeLine(tester, rig);
      await typeLine(tester, rig, secondLine);
      expect(find.byKey(lyricLineKey(2)), findsOneWidget);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(lyricSlideDuration);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('with reduced motion no animation runs during a play', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester, reduceMotion: true);
      await changeLine(tester, rig);
      await typeLine(tester, rig, secondLine);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(lyricLineKey(2)), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('the system turning reduced motion on mid-play stops the '
        'slide', (tester) async {
      final rig = GameRig();
      await rig.pump(tester);
      await changeLine(tester, rig);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      await typeLine(tester, rig, secondLine);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(lyricLineKey(2)), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('motion on, off, on again, with line changes in between', (
      tester,
    ) async {
      final rig = GameRig();
      await rig.pump(tester);
      await changeLine(tester, rig);
      await typeLine(tester, rig, secondLine);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 400));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      await tester.pump();
      // A second slide after the controller was stopped must not throw.
      await typeLine(tester, rig, thirdLine);
      expect(tester.takeException(), isNull);
      expect(find.byKey(lyricLineKey(3)), findsOneWidget);
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    });

    testWidgets('the song list locks the switch on when the system asks', (
      tester,
    ) async {
      await setView(tester, const Size(1280, 800));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      final toggle = tester.widget<Switch>(find.byType(Switch));
      expect(toggle.value, isTrue);
      expect(toggle.onChanged, isNull);
      expect(find.text('Your system asks for less motion.'), findsOneWidget);
    });

    testWidgets('the page change has no transition when motion is reduced', (
      tester,
    ) async {
      await setView(tester, const Size(1280, 800));
      final settings = AppSettings()..reduceMotion = true;
      await tester.pumpWidget(fullApp(settings: settings));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Typing Practice Walk'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(_zoomTransition, findsNothing);
      await tester.pumpAndSettle();
      expect(find.byType(GameScreen), findsOneWidget);
    });

    testWidgets('the page change keeps its transition with normal motion', (
      tester,
    ) async {
      await setView(tester, const Size(1280, 800));
      await tester.pumpWidget(fullApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Typing Practice Walk'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(_zoomTransition, findsWidgets);
      await tester.pumpAndSettle();
    });

    testWidgets('the loading spinner is left out when motion is reduced', (
      tester,
    ) async {
      final rig = GameRig(ready: false);
      await rig.pump(tester, reduceMotion: true);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Loading the player…'), findsOneWidget);
    });
  });
}
