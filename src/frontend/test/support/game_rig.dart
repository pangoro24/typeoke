import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/game/player_clock.dart';
import 'package:typeoke_frontend/game/recording_export.dart';
import 'package:typeoke_frontend/game/simulated_player.dart';
import 'package:typeoke_frontend/l10n/app_localizations.dart';
import 'package:typeoke_frontend/scoring/models.dart';
import 'package:typeoke_frontend/ui/game_screen.dart';
import 'package:typeoke_frontend/ui/theme.dart';

import 'fake_visibility.dart';

/// Four lines of two or three words each, starting at 10 s, 20 s, 30 s and 40 s.
const Timeline testTimeline = Timeline([
  Line(10000, 15000, 'Hello bright moon', [
    Word('Hello', 11000),
    Word('bright', 12000),
    Word('moon', 13000),
  ]),
  Line(20000, 25000, 'sky up', [Word('sky', 21000), Word('up', 22000)]),
  Line(30000, 35000, 'new day', [Word('new', 31000), Word('day', 32000)]),
  Line(40000, 45000, 'end', [Word('end', 41000)]),
]);

/// The song every game screen test plays.
const Song testSong = Song(
  title: 'Test Song',
  language: 'en',
  durationS: 60,
  videoId: 'aaaaaaaaaaa',
  timeline: testTimeline,
);

/// A simulated player that tells when it was disposed.
class RigPlayer extends SimulatedPlayer {
  RigPlayer({bool ready = true}) : super(durationMs: 60000, startReady: ready);

  bool disposed = false;

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

/// A game screen, its simulated player and the injected wall clock.
class GameRig {
  GameRig({
    bool ready = true,
    RigPlayer? player,
    this.song = testSong,
    FakeVisibility? visibility,
    this.recordingSaver,
  }) : player = player ?? RigPlayer(ready: ready),
       visibility = visibility ?? FakeVisibility();

  final RigPlayer player;

  /// The page visibility the screen listens to.
  final FakeVisibility visibility;

  /// Where the development export goes; null leaves the export out.
  final RecordingSaver? recordingSaver;

  /// The song the screen plays.
  final Song song;
  int wall = 1000;
  int _positionMs = 0;

  PlayerHandle _handle(Song song) =>
      PlayerHandle(clock: player, view: const SizedBox.expand());

  PlayerFactory get factory => _handle;

  /// Pumps the game screen alone, at [size].
  Future<void> pump(
    WidgetTester tester, {
    AppSettings? settings,
    Size size = const Size(1280, 800),
    Locale locale = const Locale('en'),
    Brightness brightness = Brightness.light,
    bool reduceMotion = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: reduceMotion);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(app(settings: settings, locale: locale));
    await tester.pump();
  }

  /// The game screen inside a themed, localized app.
  Widget app({AppSettings? settings, Locale locale = const Locale('en')}) =>
      MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        debugShowCheckedModeBanner: false,
        home: GameScreen(
          song: song,
          settings: settings ?? AppSettings(),
          createPlayer: factory,
          nowMs: () => wall,
          visibility: visibility,
          recordingSaver: recordingSaver,
        ),
      );

  /// Forgets the time the rig has run, for a second play of the same player
  /// after it was cued at 0.
  void restartClock() => _positionMs = 0;

  /// Presses the player's play and lets the game see it.
  Future<void> start(WidgetTester tester) async {
    player.play();
    await run(tester, 0);
  }

  /// Moves the video to [toMs] in steps of 50 ms, one game tick per step.
  Future<void> run(WidgetTester tester, int toMs) async {
    do {
      wall += 50;
      _positionMs += 50;
      player.advance(50);
      await tester.pump(const Duration(milliseconds: 50));
    } while (_positionMs < toMs && player.state == PlayerState.playing);
  }

  /// The filled button labeled [text].
  FilledButton button(WidgetTester tester, String text) => tester.widget(
    find.ancestor(
      of: find.text(text),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    ),
  );
}

/// Asserts that the player rectangle has [size] (at least 480 x 270) and that
/// the bounds of no other widget intersect it. Ancestors and descendants of the
/// player area are skipped: they hold it or are the player itself.
void expectPlayerAreaClear(WidgetTester tester, Size size) {
  final area = find.byKey(playerAreaKey);
  final rect = tester.getRect(area);
  expect(rect.size, size);
  expect(rect.width, greaterThanOrEqualTo(480));
  expect(rect.height, greaterThanOrEqualTo(270));
  final areaElement = area.evaluate().single;
  final holders = <Element>{areaElement};
  areaElement.visitAncestorElements((element) {
    holders.add(element);
    return true;
  });
  // The barrier of the page route paints nothing; every other widget counts.
  final offenders = <String>[];
  for (final element in tester.allElements) {
    final object = element.renderObject;
    if (element is! RenderObjectElement ||
        object is! RenderBox ||
        !object.hasSize ||
        object.size.isEmpty ||
        holders.contains(element) ||
        element.findAncestorWidgetOfExactType<ModalBarrier>() != null ||
        _wrapsModalBarrier(element)) {
      continue;
    }
    var inside = false;
    element.visitAncestorElements((ancestor) {
      inside = inside || identical(ancestor, areaElement);
      return !inside;
    });
    if (inside) continue;
    final bounds = object.localToGlobal(Offset.zero) & object.size;
    if (bounds.overlaps(rect)) offenders.add(element.widget.toString());
  }
  expect(offenders, isEmpty, reason: 'drawn over the player area');
}

/// The two option switches are fixed for the play.
void expectOptionsReadOnly(WidgetTester tester) {
  expect(find.text('Fixed for this play.'), findsOneWidget);
  expect(
    find.text('You can change these until the song starts.'),
    findsNothing,
  );
  for (final toggle in tester.widgetList<Switch>(find.byType(Switch))) {
    expect(toggle.onChanged, isNull);
  }
}

bool _wrapsModalBarrier(Element element) {
  var found = false;
  void visit(Element child) {
    if (found) return;
    if (child.widget is ModalBarrier) {
      found = true;
      return;
    }
    child.visitChildren(visit);
  }

  element.visitChildren(visit);
  return found;
}
