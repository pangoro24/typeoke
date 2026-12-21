import 'package:material_ui/material_ui.dart';

import '../fixtures/fixture_loader.dart';
import '../app/router.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'theme.dart';

/// The practice songs section of Play in a development build: one row per
/// fixture. A fixture
/// that failed validation is listed as unavailable with its reason and cannot be
/// opened (A25).
///
/// [outcomes] is null while the fixtures load; [loadFailed] shows that the
/// load itself was rejected, which is not the same as an empty list.
class PracticeSongList extends StatelessWidget {
  const PracticeSongList({
    required this.outcomes,
    required this.settings,
    required this.onOpenPractice,
    this.loadFailed = false,
    super.key,
  });

  final List<FixtureOutcome>? outcomes;
  final AppSettings settings;

  /// Called with the practice id (see `practiceIdOf`) of the song chosen.
  final ValueChanged<String> onOpenPractice;
  final bool loadFailed;

  @override
  Widget build(BuildContext context) {
    return _Body(
      outcomes: outcomes,
      loadFailed: loadFailed,
      reduceMotion: reducedMotion(context, settings),
      onOpenPractice: onOpenPractice,
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.outcomes,
    required this.reduceMotion,
    required this.onOpenPractice,
    required this.loadFailed,
  });

  final List<FixtureOutcome>? outcomes;
  final bool loadFailed;
  final bool reduceMotion;
  final ValueChanged<String> onOpenPractice;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final items = outcomes;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(l10n.practiceSongs, style: theme.textTheme.titleMedium),
        ),
        Text(l10n.developmentBuild, style: muted),
        const SizedBox(height: AppSpacing.sm),
        if (loadFailed)
          Semantics(liveRegion: true, child: Text(l10n.songsLoadFailed))
        else if (items == null)
          Semantics(liveRegion: true, child: Text(l10n.loadingSongs))
        else if (items.isEmpty)
          Text(l10n.noSongs)
        else
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: _SongRow(
                outcome: item,
                reduceMotion: reduceMotion,
                onOpenPractice: onOpenPractice,
              ),
            ),
      ],
    );
  }
}

class _SongRow extends StatelessWidget {
  const _SongRow({
    required this.outcome,
    required this.reduceMotion,
    required this.onOpenPractice,
  });

  final FixtureOutcome outcome;
  final bool reduceMotion;
  final ValueChanged<String> onOpenPractice;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = outcome;
    final VoidCallback? open = switch (current) {
      FixtureSong() => () => onOpenPractice(practiceIdOf(current.assetPath)),
      FixtureFailure() => null,
    };
    final String title;
    final String subtitle;
    final Widget leading;
    final Widget trailing;
    switch (current) {
      case FixtureSong(:final song):
        title = song.title;
        subtitle = _songLanguage(l10n, song.language);
        leading = const SizedBox.shrink();
        trailing = const Icon(Icons.chevron_right);
      case FixtureFailure():
        title = current.displayName;
        subtitle = _reason(l10n, current);
        leading = Padding(
          padding: const EdgeInsets.only(right: AppSpacing.md),
          child: Icon(Icons.error_outline, color: colors.error),
        );
        trailing = Text(
          l10n.songUnavailable,
          style: theme.textTheme.labelLarge?.copyWith(color: colors.error),
        );
    }
    return FocusRing(
      child: FocusableActionDetector(
        mouseCursor: open == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              open?.call();
              return null;
            },
          ),
        },
        child: Semantics(
          container: true,
          button: open != null,
          enabled: open != null,
          focusable: true,
          child: Material(
            color: colors.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppSpacing.md),
              side: BorderSide(color: colors.outline),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              canRequestFocus: false,
              onTap: open,
              splashFactory: reduceMotion ? NoSplash.splashFactory : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.md,
                ),
                child: Row(
                  children: [
                    leading,
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.titleMedium),
                          Text(
                            subtitle,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    trailing,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _songLanguage(AppLocalizations l10n, String code) =>
    code == 'es' ? l10n.songLanguageEs : l10n.songLanguageEn;

String _reason(AppLocalizations l10n, FixtureFailure failure) {
  final detail = _fieldWords(l10n, failure.detail);
  return switch (failure.problem) {
    FixtureProblem.unreadable => l10n.fixtureUnreadable,
    FixtureProblem.notJsonObject => l10n.fixtureNotJsonObject,
    FixtureProblem.missingField => l10n.fixtureMissingField(detail),
    FixtureProblem.wrongType => l10n.fixtureWrongType(detail),
    FixtureProblem.unsupportedLanguage => l10n.fixtureUnsupportedLanguage(
      detail,
    ),
    FixtureProblem.durationOutOfRange => l10n.fixtureDurationOutOfRange,
    FixtureProblem.invalidVideoId => l10n.fixtureInvalidVideoId,
    FixtureProblem.timeOutOfRange => l10n.fixtureTimeOutOfRange(detail),
    FixtureProblem.timesNotIncreasing => l10n.fixtureTimesNotIncreasing(detail),
    FixtureProblem.timeBeyondDuration => l10n.fixtureTimeBeyondDuration(detail),
    FixtureProblem.wordWithoutTime => l10n.fixtureWordWithoutTime(detail),
    FixtureProblem.timeOnUnscorableWord => l10n.fixtureTimeOnUnscorableWord(
      detail,
    ),
  };
}

/// Replaces the field names the loader reports (`lines[1].words[0].expected_ms`)
/// with words of the chosen language; indexes and other values stay as they are.
String _fieldWords(AppLocalizations l10n, String detail) {
  final words = <String, String>{
    'title': l10n.fieldTitle,
    'language': l10n.fieldLanguage,
    'duration_s': l10n.fieldDuration,
    'video_id': l10n.fieldVideoId,
    'lines': l10n.fieldLines,
    'words': l10n.fieldWords,
    'text': l10n.fieldText,
    'start_ms': l10n.fieldStart,
    'end_ms': l10n.fieldEnd,
    'expected_ms': l10n.fieldExpectedTime,
  };
  return detail.replaceAllMapped(
    RegExp('[a-z_]+'),
    (match) => words[match[0]] ?? match[0]!,
  );
}
