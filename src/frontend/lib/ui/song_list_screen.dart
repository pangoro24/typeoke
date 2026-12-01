import 'package:material_ui/material_ui.dart';

import '../fixtures/fixture_loader.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import 'device_notice.dart';
import 'theme.dart';

/// The home screen: the language and reduced-motion switches and one row per
/// fixture. A fixture that failed validation is listed as unavailable with its
/// reason and cannot be opened (A25).
///
/// [outcomes] is null while the fixtures load; [loadFailed] shows that the
/// load itself was rejected, which is not the same as an empty list.
class SongListScreen extends StatelessWidget {
  const SongListScreen({
    required this.outcomes,
    required this.settings,
    required this.onOpenSong,
    this.loadFailed = false,
    this.pointer = const FinePointer(),
    super.key,
  });

  final List<FixtureOutcome>? outcomes;
  final AppSettings settings;
  final ValueChanged<Song> onOpenSong;
  final bool loadFailed;

  /// The primary pointer, read for the device notice (A28).
  final PrimaryPointer pointer;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final systemReduces = MediaQuery.disableAnimationsOf(context);
    // The notice is the first stop of the Tab order, before the app bar
    // (ui-brief "Keyboard and focus order"), though it is laid out below it.
    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(secondary: ReadingOrderTraversalPolicy()),
      child: Scaffold(
        appBar: _OrderedAppBar(
          AppBar(
            title: Text(l10n.appTitle),
            actions: [
              _LanguageSwitch(
                settings: settings,
                reduceMotion: reducedMotion(context, settings),
              ),
              const SizedBox(width: AppSpacing.lg),
              _ReduceMotionSwitch(
                settings: settings,
                locked: systemReduces,
                reduceMotion: reducedMotion(context, settings),
              ),
              const SizedBox(width: AppSpacing.md),
            ],
          ),
        ),
        body: DeviceNoticeHost(
          settings: settings,
          pointer: pointer,
          child: FocusTraversalOrder(
            order: const NumericFocusOrder(2),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppSpacing.listMaxWidth,
                ),
                child: _Body(
                  outcomes: outcomes,
                  loadFailed: loadFailed,
                  reduceMotion: reducedMotion(context, settings),
                  systemReduces: systemReduces,
                  onOpenSong: onOpenSong,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The app bar as the second stop of the Tab order, after the device notice.
/// The app bar is its own focus group, so the order is set around the whole bar.
class _OrderedAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _OrderedAppBar(this.bar);

  final AppBar bar;

  @override
  Size get preferredSize => bar.preferredSize;

  @override
  Widget build(BuildContext context) =>
      FocusTraversalOrder(order: const NumericFocusOrder(1), child: bar);
}

class _LanguageSwitch extends StatelessWidget {
  const _LanguageSwitch({required this.settings, required this.reduceMotion});

  final AppSettings settings;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      container: true,
      label: l10n.languageLabel,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: Text(l10n.languageLabel)),
          const SizedBox(width: AppSpacing.sm),
          FocusRing(
            child: SegmentedButton<AppLanguage>(
              style: reduceMotion
                  ? const ButtonStyle(splashFactory: NoSplash.splashFactory)
                  : null,
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: AppLanguage.en,
                  label: Text(l10n.languageEnglish),
                ),
                ButtonSegment(
                  value: AppLanguage.es,
                  label: Text(l10n.languageSpanish),
                ),
              ],
              selected: {settings.language},
              onSelectionChanged: (selection) =>
                  settings.language = selection.single,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReduceMotionSwitch extends StatelessWidget {
  const _ReduceMotionSwitch({
    required this.settings,
    required this.locked,
    required this.reduceMotion,
  });

  final AppSettings settings;
  final bool locked;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MergeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.reduceMotion),
          const SizedBox(width: AppSpacing.sm),
          FocusRing(
            child: Switch(
              value: locked || settings.reduceMotion,
              overlayColor: reduceMotion ? noPressRipple : null,
              onChanged: locked
                  ? null
                  : (value) => settings.reduceMotion = value,
            ),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.outcomes,
    required this.reduceMotion,
    required this.systemReduces,
    required this.onOpenSong,
    required this.loadFailed,
  });

  final List<FixtureOutcome>? outcomes;
  final bool loadFailed;
  final bool reduceMotion;
  final bool systemReduces;
  final ValueChanged<Song> onOpenSong;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final items = outcomes;
    final firstAvailable = items?.indexWhere((o) => o is FixtureSong) ?? -1;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.songListTitle,
            style: theme.textTheme.headlineMedium,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          l10n.songListIntro,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (systemReduces)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(
              l10n.reduceMotionSystem,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.md),
        if (loadFailed)
          Semantics(liveRegion: true, child: Text(l10n.songsLoadFailed))
        else if (items == null)
          Semantics(liveRegion: true, child: Text(l10n.loadingSongs))
        else if (items.isEmpty)
          Text(l10n.noSongs)
        else
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: _SongRow(
                outcome: items[i],
                autofocus: i == firstAvailable,
                reduceMotion: reduceMotion,
                onOpenSong: onOpenSong,
              ),
            ),
      ],
    );
  }
}

class _SongRow extends StatelessWidget {
  const _SongRow({
    required this.outcome,
    required this.autofocus,
    required this.reduceMotion,
    required this.onOpenSong,
  });

  final FixtureOutcome outcome;
  final bool autofocus;
  final bool reduceMotion;
  final ValueChanged<Song> onOpenSong;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = outcome;
    final VoidCallback? open = switch (current) {
      FixtureSong(:final song) => () => onOpenSong(song),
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
        autofocus: autofocus,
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
