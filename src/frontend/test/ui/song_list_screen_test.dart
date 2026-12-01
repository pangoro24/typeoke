import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'dart:ui' show Tristate;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/fixtures/fixture_loader.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/l10n/app_localizations.dart';
import 'package:typeoke_frontend/ui/app.dart';

import '../support/song_fixtures.dart';
import '../support/fake_visibility.dart';

Future<List<Song>> _pump(
  WidgetTester tester,
  AppSettings settings, {
  List<FixtureOutcome> fixtures = mixedFixtures,
  bool systemReducesMotion = false,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: systemReducesMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final opened = <Song>[];
  await tester.pumpWidget(
    TypeokeApp(
      settings: settings,
      fixtures: Future.value(fixtures),
      createPlayer: simulatedPlayers(opened.add),
      visibility: FakeVisibility(),
    ),
  );
  await tester.pumpAndSettle();
  return opened;
}

void main() {
  testWidgets('lists both songs with title and language, and the unavailable '
      'one with its reason', (tester) async {
    await _pump(tester, AppSettings());
    expect(find.text('Typing Practice Walk'), findsOneWidget);
    expect(find.text('Practica de Escritura en el Parque'), findsOneWidget);
    expect(find.text('Spanish'), findsOneWidget);
    expect(find.text('broken-song.json'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('A required field is missing: lines.'), findsOneWidget);
  });

  testWidgets('opens an available song and ignores the unavailable one', (
    tester,
  ) async {
    final opened = await _pump(tester, AppSettings());
    await tester.tap(find.text('broken-song.json'));
    await tester.pump();
    expect(opened, isEmpty);
    await tester.tap(find.text('Typing Practice Walk'));
    await tester.pump();
    expect(opened.single.title, 'Typing Practice Walk');
  });

  testWidgets('the first available song has the focus and Enter opens it', (
    tester,
  ) async {
    final opened = await _pump(tester, AppSettings());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened.single.title, 'Typing Practice Walk');
  });

  testWidgets('switches to Spanish and back', (tester) async {
    final settings = AppSettings();
    await _pump(tester, settings);
    expect(find.text('Choose a song to play.'), findsOneWidget);

    await tester.tap(find.text('Español'));
    await tester.pumpAndSettle();
    expect(find.text('Elige una canción para jugar.'), findsOneWidget);
    expect(find.text('Canciones'), findsOneWidget);
    expect(find.text('Inglés'), findsOneWidget);
    expect(find.text('Falta un campo obligatorio: líneas.'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a song to play.'), findsOneWidget);
  });

  testWidgets('the rows tell a screen reader what they are', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, AppSettings());
    final available = tester.getSemantics(
      find.ancestor(
        of: find.text('Typing Practice Walk'),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.button == true,
        ),
      ),
    );
    expect(available.flagsCollection.isButton, isTrue);
    expect(available.flagsCollection.isEnabled, Tristate.isTrue);
    expect(available.label, contains('Typing Practice Walk'));

    final unavailable = tester.getSemantics(
      find.ancestor(
        of: find.text('broken-song.json'),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.enabled == false,
        ),
      ),
    );
    expect(unavailable.flagsCollection.isButton, isFalse);
    expect(unavailable.flagsCollection.isEnabled, Tristate.isFalse);
    expect(unavailable.label, contains('Unavailable'));
    expect(unavailable.label, contains('A required field is missing: lines.'));
    handle.dispose();
  });

  testWidgets('the language and motion controls are named groups', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, AppSettings());
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Semantics && w.properties.label == 'Language' && w.container,
      ),
      findsOneWidget,
    );
    final toggle = tester.getSemantics(find.byType(Switch));
    expect(toggle.label, 'Reduce motion');
    handle.dispose();
  });

  testWidgets('shows the loading line as a live region until songs arrive', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final pending = Completer<List<FixtureOutcome>>();
    await tester.pumpWidget(
      TypeokeApp(
        settings: AppSettings(),
        fixtures: pending.future,
        createPlayer: simulatedPlayers(),
        visibility: FakeVisibility(),
      ),
    );
    await tester.pump();
    expect(find.text('Loading songs…'), findsOneWidget);
    expect(
      tester
          .getSemantics(find.text('Loading songs…'))
          .flagsCollection
          .isLiveRegion,
      isTrue,
    );
    pending.complete(mixedFixtures);
    await tester.pumpAndSettle();
    expect(find.text('Loading songs…'), findsNothing);
    expect(find.text('Typing Practice Walk'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a failed load shows its own message, not the loading line or '
      'the empty list', (tester) async {
    final failing = Completer<List<FixtureOutcome>>();
    await tester.pumpWidget(
      TypeokeApp(
        settings: AppSettings(),
        fixtures: failing.future,
        createPlayer: simulatedPlayers(),
        visibility: FakeVisibility(),
      ),
    );
    failing.completeError(StateError('boom'));
    await tester.pumpAndSettle();
    expect(find.text('Loading songs…'), findsNothing);
    expect(find.text('The songs could not be loaded.'), findsOneWidget);
    expect(find.text('No songs found.'), findsNothing);

    await tester.tap(find.text('Español'));
    await tester.pumpAndSettle();
    expect(find.text('No se pudieron cargar las canciones.'), findsOneWidget);
  });

  testWidgets('field names in the reasons are words of the chosen language', (
    tester,
  ) async {
    const nested = FixtureFailure(
      'assets/fixtures/x.json',
      FixtureProblem.timesNotIncreasing,
      'lines[1].words[0].expected_ms',
    );
    await _pump(tester, AppSettings(), fixtures: const [nested]);
    expect(
      find.text('The times do not increase: lines[1].words[0].expected time.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Español'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Los tiempos no van en aumento: líneas[1].palabras[0].tiempo esperado.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('shows the empty state', (tester) async {
    await _pump(tester, AppSettings(), fixtures: const []);
    expect(find.text('No songs found.'), findsOneWidget);
  });

  testWidgets('the reduce motion switch changes the setting', (tester) async {
    final settings = AppSettings();
    await _pump(tester, settings);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(settings.reduceMotion, isTrue);
  });

  testWidgets('a system request for less motion locks the switch on', (
    tester,
  ) async {
    final settings = AppSettings();
    await _pump(tester, settings, systemReducesMotion: true);
    final toggle = tester.widget<Switch>(find.byType(Switch));
    expect(toggle.value, isTrue);
    expect(toggle.onChanged, isNull);
    expect(find.text('Your system asks for less motion.'), findsOneWidget);
  });

  test('the option and results wording exists in both languages', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final es = lookupAppLocalizations(const Locale('es'));
    expect(en.optionIgnoreAccents, 'Ignore accents');
    expect(es.optionIgnoreAccents, 'Ignorar acentos');
    expect(en.optionIgnoreCase, 'Ignore letter case');
    expect(es.optionIgnoreCase, 'Ignorar mayúsculas y minúsculas');
    expect(en.optionsLockedHelp, 'Fixed for this play.');
    expect(es.optionsLockedHelp, 'Fijas durante esta partida.');
    expect(en.optionsEditableHelp, isNot(es.optionsEditableHelp));
    expect(en.optionOn, 'On');
    expect(es.optionOff, 'Desactivado');
    expect(
      es.resultsOptionValue(es.optionIgnoreAccents, es.optionOn),
      'Ignorar acentos: Activado',
    );
    expect(en.resultsOptionsUsed, 'Options used');
    expect(es.resultsOptionsUsed, 'Opciones usadas');
  });

  test('no Text widget under lib/ui is built from a string literal', () {
    final literal = RegExp(r'''Text(\.rich)?\(\s*(const\s+)?r?['"]''');
    final offenders = <String>[];
    for (final entity in Directory('lib/ui').listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        if (literal.hasMatch(entity.readAsStringSync())) {
          offenders.add(entity.path);
        }
      }
    }
    expect(offenders, isEmpty);
  });
}
