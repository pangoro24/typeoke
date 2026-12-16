/// The screens that later tasks build: Play, the game with a server session
/// and History (8.x).
///
/// Each stub shows at most its heading so the shell, the gate and the addresses
/// can be built and tested now. The one thing a stub does for real is Play,
/// which already shows the INVALID_URL message for an address with a bad video
/// id and, in a development build, the practice songs.
library;

import 'package:material_ui/material_ui.dart';

import '../fixtures/fixture_loader.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'practice_song_list.dart';
import 'theme.dart';

/// Keys the tests use to tell the screens apart.
abstract final class StubKeys {
  static const Key play = ValueKey<String>('screen-play');
  static const Key song = ValueKey<String>('screen-song');
  static const Key history = ValueKey<String>('screen-history');
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(AppSpacing.lg),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.headlineMedium),
    ),
  );
}

class _Stub extends StatelessWidget {
  const _Stub({required super.key, required this.heading});

  final String heading;

  @override
  Widget build(BuildContext context) =>
      Align(alignment: Alignment.topLeft, child: _Heading(heading));
}

/// The game of a resolved song (task 8.x).
class SongGameScreenStub extends StatelessWidget {
  const SongGameScreenStub({super.key});

  @override
  Widget build(BuildContext context) =>
      _Stub(key: StubKeys.song, heading: AppLocalizations.of(context).navPlay);
}

/// History (task 8.x).
class HistoryScreenStub extends StatelessWidget {
  const HistoryScreenStub({super.key});

  @override
  Widget build(BuildContext context) =>
      const SizedBox.expand(key: StubKeys.history);
}

/// Play (task 8.x): the INVALID_URL message when the address named a video id
/// that is not valid (no request is made), and the practice songs in a
/// development build.
class PlayScreenStub extends StatelessWidget {
  const PlayScreenStub({
    required this.settings,
    required this.fixtures,
    required this.development,
    required this.invalidLink,
    required this.onOpenPractice,
    super.key,
  });

  final AppSettings settings;
  final Future<List<FixtureOutcome>> fixtures;

  /// True in a development build, which lists the practice songs.
  final bool development;

  /// True when the address asked for a song with an invalid video id.
  final bool invalidLink;
  final ValueChanged<String> onOpenPractice;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return Align(
      key: StubKeys.play,
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppSpacing.listMaxWidth),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (invalidLink)
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Semantics(
                  liveRegion: true,
                  child: Material(
                    color: colors.errorContainer,
                    borderRadius: BorderRadius.circular(AppSpacing.md),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline, color: colors.error),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              l10n.errorInvalidUrl,
                              style: TextStyle(color: colors.onErrorContainer),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (development)
              Expanded(
                child: FutureBuilder<List<FixtureOutcome>>(
                  future: fixtures,
                  builder: (context, snapshot) => PracticeSongList(
                    outcomes: snapshot.data,
                    loadFailed: snapshot.hasError,
                    settings: settings,
                    onOpenPractice: onOpenPractice,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
