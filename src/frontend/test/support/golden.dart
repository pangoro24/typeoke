import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Loads every font family of the font manifest (the bundled Roboto and the
/// Material icons) so golden images show text instead of test boxes.
Future<void> loadAppFonts() async {
  final manifest = await rootBundle.loadString('FontManifest.json');
  for (final entry in json.decode(manifest) as List<dynamic>) {
    final family = entry as Map<String, dynamic>;
    final loader = FontLoader(family['family'] as String);
    for (final font in family['fonts'] as List<dynamic>) {
      loader.addFont(
        rootBundle.load((font as Map<String, dynamic>)['asset'] as String),
      );
    }
    await loader.load();
  }
}

/// Pumps [app] at [size] (logical pixels), runs [prepare] (to move the screen
/// into the state to capture) and compares it with
/// `test/goldens/images/<name>_<theme>.png`. [settle] is false for a state with
/// an animation that never ends; [prepare] then pumps its own frames.
Future<void> expectScreenGolden(
  WidgetTester tester, {
  required String name,
  required Widget app,
  required Size size,
  required Brightness brightness,
  Future<void> Function(WidgetTester tester)? prepare,
  double textScale = 1,
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
  await prepare?.call(tester);
  if (settle) await tester.pumpAndSettle();

  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('images/${name}_${brightness.name}.png'),
  );
}
