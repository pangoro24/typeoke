import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../fixtures/fixture_loader.dart';
import '../game/app_settings.dart';
import '../game/recording_export.dart';
import '../game/visibility.dart';
import '../l10n/app_localizations.dart';
import 'device_notice.dart';
import 'game_screen.dart';
import 'song_list_screen.dart';
import 'theme.dart';

/// Root of the application: theme (light or dark as the system asks), the two
/// languages and the song list as the home screen.
///
/// [fixtures] completes with every fixture outcome; the list shows a loading
/// line until then. Choosing a song pushes the game screen with the player made
/// by [createPlayer]; the browser Back button pops it like "Back to songs"
/// (Flutter web routes the history event to the Navigator).
/// [nowMs] replaces the wall clock of the game (tests).
class TypeokeApp extends StatelessWidget {
  const TypeokeApp({
    required this.settings,
    required this.fixtures,
    required this.createPlayer,
    this.nowMs,
    required this.visibility,
    this.recordingSaver,
    this.pointer = const FinePointer(),
    super.key,
  });

  final AppSettings settings;
  final Future<List<FixtureOutcome>> fixtures;
  final PlayerFactory createPlayer;
  final int Function()? nowMs;

  /// Page visibility handed to every game screen.
  final PageVisibility visibility;

  /// Saves the development export; null in a release build.
  final RecordingSaver? recordingSaver;

  /// The primary pointer, read for the device notice (A28).
  final PrimaryPointer pointer;

  void _open(BuildContext context, Song song) {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GameScreen(
            song: song,
            settings: settings,
            createPlayer: createPlayer,
            nowMs: nowMs,
            visibility: visibility,
            recordingSaver: recordingSaver,
            pointer: pointer,
          ),
        ),
      ),
    );
  }

  /// The page change is instant when reduced motion is on (ui-brief "Motion").
  ThemeData _withTransitions(ThemeData theme) => theme.copyWith(
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final platform in TargetPlatform.values)
          platform: _MotionAwareTransitions(settings),
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
        debugShowCheckedModeBanner: false,
        theme: _withTransitions(AppTheme.light()),
        darkTheme: _withTransitions(AppTheme.dark()),
        themeMode: ThemeMode.system,
        locale: Locale(settings.language.name),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: FutureBuilder<List<FixtureOutcome>>(
          future: fixtures,
          builder: (context, snapshot) {
            if (kDebugMode && snapshot.hasError) {
              debugPrint('Fixture load failed: ${snapshot.error}');
            }
            // A rejected load has its own message, never endless loading.
            return SongListScreen(
              outcomes: snapshot.data,
              loadFailed: snapshot.hasError,
              settings: settings,
              pointer: pointer,
              onOpenSong: (song) => _open(context, song),
            );
          },
        ),
      ),
    );
  }
}

/// The default page transition, or none when reduced motion is on.
class _MotionAwareTransitions extends PageTransitionsBuilder {
  const _MotionAwareTransitions(this.settings);

  final AppSettings settings;

  static const PageTransitionsBuilder _standard = ZoomPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reducedMotion(context, settings)) return child;
    return _standard.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}
