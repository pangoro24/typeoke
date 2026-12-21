/// Play (requirements 15.1 to 15.6, 14.7; ui-brief "Play"): the link field and
/// its check, the answer for the song, the recently played songs and, in a
/// development build, the practice songs.
///
/// The state and the calls live in [PlayController]; this file only shows them.
library;

import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/api_errors.dart';
import '../api/api_models.dart';
import '../app/app_session.dart';
import '../auth/auth_controller.dart';
import '../fixtures/fixture_loader.dart';
import '../game/app_settings.dart';
import '../l10n/app_localizations.dart';
import '../play/play_controller.dart';
import 'api_error_text.dart';
import 'auth_parts.dart';
import 'practice_song_list.dart';
import 'theme.dart';

/// Below this width the link field and its button stack.
const double _linkRowMinWidth = 560;

/// Side of the small progress mark of a busy row.
const double _progressSize = 16;

/// Below this width, or above this text scale, a recent row shows how the last
/// play ended under the artist, so the title keeps its width.
const double _recentRowMinWidth = 560;
const double _recentRowMaxTextScale = 1.3;

/// Waited after the reset time, so an early timer or a small clock difference
/// does not reload the day that is ending.
const Duration _resetMargin = Duration(seconds: 1);

/// The space a focus ring takes around a recent row.
const double _ringInset = AppFocus.offset;

/// The signed-in home. [active] is true while Play is in view: the counters and
/// the recent songs are loaded again each time it becomes active, and a song is
/// only opened while it is.
class PlayScreen extends StatefulWidget {
  const PlayScreen({
    required this.api,
    required this.session,
    required this.settings,
    required this.clock,
    required this.fixtures,
    required this.development,
    required this.onOpenSong,
    required this.onOpenPractice,
    this.invalidLink = false,
    this.active = true,
    this.toLocal,
    this.autofocusField = true,
    super.key,
  });

  /// Key the tests use to find the screen.
  static const Key screenKey = ValueKey<String>('screen-play');

  final ApiClient api;
  final AppSession session;
  final AppSettings settings;
  final Clock clock;
  final Future<List<FixtureOutcome>> fixtures;

  /// True in a development build, which lists the practice songs.
  final bool development;

  /// Called with the video id of the song to play.
  final ValueChanged<String> onOpenSong;

  /// Called with the practice id of the practice song chosen.
  final ValueChanged<String> onOpenPractice;

  /// True when the address asked for a song with an invalid video id.
  final bool invalidLink;
  final bool active;

  /// Local time of a UTC time; the system zone when null (tests fix it).
  final DateTime Function(DateTime utc)? toLocal;

  /// True to put the keyboard focus in the link field when the screen opens;
  /// false on a touch device, where it would open the on-screen keyboard.
  final bool autofocusField;

  @override
  State<PlayScreen> createState() => _PlayScreenState();
}

class _PlayScreenState extends State<PlayScreen> {
  late PlayController _controller;
  final TextEditingController _link = TextEditingController();
  final GlobalKey _refusalKey = GlobalKey();
  Timer? _resetTimer;
  DateTime? _timedReset;
  String? _rowBeingChecked;

  @override
  void initState() {
    super.initState();
    _startController();
  }

  void _startController() {
    _controller = PlayController(
      api: widget.api,
      session: widget.session,
      clock: widget.clock,
      toLocal: widget.toLocal ?? (utc) => utc.toLocal(),
    )..addListener(_onController);
    if (widget.invalidLink) _controller.showInvalidLink();
    if (widget.active) unawaited(_controller.load());
  }

  @override
  void didUpdateWidget(PlayScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.api != oldWidget.api || widget.session != oldWidget.session) {
      // What one account saw is never shown to another.
      _controller.dispose();
      _link.clear();
      _timedReset = null;
      _rowBeingChecked = null;
      _resetTimer?.cancel();
      _startController();
      return;
    }
    if (widget.invalidLink && !oldWidget.invalidLink) {
      _controller.showInvalidLink();
    }
    if (widget.active && !oldWidget.active) unawaited(_controller.load());
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    _controller.dispose();
    _link.dispose();
    super.dispose();
  }

  void _onController() {
    _scheduleReset();
    _showRowRefusal();
  }

  /// The answer is drawn under the link field, which can be scrolled away when
  /// the check started from a recent row.
  void _showRowRefusal() {
    final checked = _rowBeingChecked;
    _rowBeingChecked = _controller.checkingRecentId;
    if (checked == null || _rowBeingChecked != null) return;
    if (!widget.active || _controller.answer is! SongRefused) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final refusal = _refusalKey.currentContext;
      if (refusal != null) unawaited(Scrollable.ensureVisible(refusal));
    });
  }

  /// The counters stop being current at the reset time and nothing else would
  /// redraw the screen then, so one timer is set for it.
  void _scheduleReset() {
    final next = _controller.account?.nextResetAt;
    if (next == _timedReset) return;
    _timedReset = next;
    _resetTimer?.cancel();
    if (next == null) return;
    final wait = next.difference(widget.clock().toUtc());
    if (wait > Duration.zero) {
      _resetTimer = Timer(wait + _resetMargin, _onReset);
    }
  }

  void _onReset() {
    setState(() {});
    if (widget.active) unawaited(_controller.load());
  }

  void _check() => unawaited(_controller.check());

  Future<void> _openRecent(String videoId) async {
    final song = await _controller.openRecent(videoId);
    if (song != null) _open(song.videoId);
  }

  /// A check can answer after the player left Play; nothing is opened then.
  void _open(String videoId) {
    if (mounted && widget.active) widget.onOpenSong(videoId);
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      key: PlayScreen.screenKey,
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.listMaxWidth),
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, _) => _content(context),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final reduceMotion = reducedMotion(context, widget.settings);
    final answer = _controller.answer;
    final today = _controller.today;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (MediaQuery.disableAnimationsOf(context)) ...[
          Text(l10n.reduceMotionSystem, style: _mutedStyle(context)),
          const SizedBox(height: AppSpacing.sm),
        ],
        _linkRow(l10n, reduceMotion),
        const SizedBox(height: AppSpacing.sm),
        ..._counterLines(l10n),
        if (_controller.checking && _controller.checkingRecentId == null)
          Semantics(liveRegion: true, child: Text(l10n.checkingHint)),
        const SizedBox(height: AppSpacing.md),
        // Aligned with the recent rows, which keep room for a focus ring.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: _ringInset),
          child: switch (answer) {
            SongRefused() => _Refusal(
              key: _refusalKey,
              text: _refusalText(l10n, answer.code),
            ),
            SongReady() => _SongCard(
              song: answer.song,
              today: today,
              noPlaysText: _controller.noPlaysLeft && today != null
                  ? _dailyLimitText(l10n, today)
                  : null,
              onPlay: _controller.canPlay
                  ? () => _open(answer.song.videoId)
                  : null,
            ),
            null => null,
          },
        ),
        const SizedBox(height: AppSpacing.md),
        _RecentSongs(
          state: _controller.recentState,
          songs: _controller.recent,
          checkingId: _controller.checkingRecentId,
          checking: _controller.checking,
          reduceMotion: reduceMotion,
          onOpen: (videoId) => unawaited(_openRecent(videoId)),
          onRetry: () => unawaited(_controller.loadRecent()),
        ),
        if (widget.development) ...[
          const SizedBox(height: AppSpacing.lg),
          FutureBuilder<List<FixtureOutcome>>(
            future: widget.fixtures,
            builder: (context, snapshot) => PracticeSongList(
              outcomes: snapshot.data,
              loadFailed: snapshot.hasError,
              settings: widget.settings,
              onOpenPractice: widget.onOpenPractice,
            ),
          ),
        ],
      ],
    );
  }

  Widget _linkRow(AppLocalizations l10n, bool reduceMotion) {
    final field = TextField(
      controller: _link,
      autofocus: widget.autofocusField && widget.active,
      keyboardType: TextInputType.url,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.go,
      onChanged: _controller.editLink,
      // Replaces the default, which would take the focus out of the field.
      onEditingComplete: _check,
      decoration: InputDecoration(
        labelText: l10n.linkLabel,
        helperText: l10n.linkHelper,
        helperMaxLines: 4,
        border: const OutlineInputBorder(),
      ),
    );
    final label = ActionLabel(
      text: l10n.checkSong,
      busyText: l10n.checking,
      busy: _controller.checking && _controller.checkingRecentId == null,
      reduceMotion: reduceMotion,
    );
    final onPressed = _controller.checking ? null : _check;
    // With a song card on screen, "Play this song" is the main action.
    final button = FocusRing(
      child: _controller.answer is SongReady
          ? FilledButton.tonal(onPressed: onPressed, child: label)
          : FilledButton(onPressed: onPressed, child: label),
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= _linkRowMinWidth
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: field),
                const SizedBox(width: AppSpacing.md),
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: button,
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                field,
                const SizedBox(height: AppSpacing.sm),
                button,
              ],
            ),
    );
  }

  /// The new songs left today, or why the summary could not be loaded.
  List<Widget> _counterLines(AppLocalizations l10n) {
    final today = _controller.today;
    if (today != null) {
      final songs = today.resolutions;
      return [Text(l10n.newSongsLeft(songs.left, songs.limit))];
    }
    final problem = _controller.accountProblem;
    if (problem == null || _controller.account != null) return const [];
    return [
      Semantics(liveRegion: true, child: Text(_refusalText(l10n, problem))),
    ];
  }

  String _dailyLimitText(AppLocalizations l10n, Account today) =>
      _refusalText(l10n, ApiErrorCode.dailyLimit, account: today);

  String _refusalText(
    AppLocalizations l10n,
    ApiErrorCode code, {
    Account? account,
  }) => apiErrorText(
    l10n,
    code,
    account: account ?? _controller.account,
    resetsAt: _controller.resetsAt,
  );
}

TextStyle? _mutedStyle(BuildContext context) {
  final theme = Theme.of(context);
  return theme.textTheme.bodyMedium?.copyWith(
    color: theme.colorScheme.onSurfaceVariant,
  );
}

/// Why the song cannot be played, announced once.
class _Refusal extends StatelessWidget {
  const _Refusal({required this.text, super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Material(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(AppSpacing.md),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Icon(Icons.error_outline, color: colors.onErrorContainer),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(color: colors.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The checked song and its main action.
class _SongCard extends StatelessWidget {
  const _SongCard({
    required this.song,
    required this.today,
    required this.noPlaysText,
    required this.onPlay,
  });

  final SongSummary song;

  /// Today's counters; null when they are unknown.
  final Account? today;

  /// Why the song cannot be played today; null while there are plays left.
  final String? noPlaysText;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final plays = today?.plays;
    final language = song.language == 'es'
        ? l10n.songLanguageEs
        : l10n.songLanguageEn;
    final minutes = song.durationSeconds ~/ 60;
    final seconds = '${song.durationSeconds % 60}'.padLeft(2, '0');
    final blocked = noPlaysText;
    final length = '$minutes:$seconds  $language';
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: theme.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: AppSpacing.md,
              children: [
                Semantics(
                  header: true,
                  child: Text(song.title, style: theme.textTheme.titleMedium),
                ),
                Text(length),
              ],
            ),
            Text(song.artist, style: _mutedStyle(context)),
            const SizedBox(height: AppSpacing.sm),
            if (plays != null)
              Text(l10n.playsLeft(plays.left, plays.allowance)),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.sm,
              children: [
                if (blocked == null)
                  Text(l10n.playCountsAtStart)
                else
                  Semantics(liveRegion: true, child: Text(blocked)),
                FocusRing(
                  child: FilledButton(
                    onPressed: onPlay,
                    child: Text(l10n.playThisSong),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The recently played section with its loading, empty and error states.
class _RecentSongs extends StatelessWidget {
  const _RecentSongs({
    required this.state,
    required this.songs,
    required this.checkingId,
    required this.checking,
    required this.reduceMotion,
    required this.onOpen,
    required this.onRetry,
  });

  final RecentState state;
  final List<RecentSong> songs;
  final String? checkingId;

  /// True while any check runs; only the row that started it stays enabled.
  final bool checking;
  final bool reduceMotion;
  final ValueChanged<String> onOpen;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.recentSongs,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        ...switch (state) {
          RecentState.loading => [
            Semantics(liveRegion: true, child: Text(l10n.loading)),
          ],
          RecentState.failed => [
            AuthProblem(text: l10n.recentError),
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: FocusRing(
                child: FilledButton.tonal(
                  onPressed: onRetry,
                  child: Text(l10n.retry),
                ),
              ),
            ),
          ],
          RecentState.ready when songs.isEmpty => [Text(l10n.recentEmpty)],
          RecentState.ready => [
            for (final song in songs)
              Padding(
                key: ValueKey<String>(song.videoId),
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: _RecentRow(
                  song: song,
                  checking: song.videoId == checkingId,
                  enabled: !checking || song.videoId == checkingId,
                  reduceMotion: reduceMotion,
                  onOpen: () => onOpen(song.videoId),
                ),
              ),
          ],
        },
      ],
    );
  }
}

class _RecentRow extends StatelessWidget {
  const _RecentRow({
    required this.song,
    required this.checking,
    required this.enabled,
    required this.reduceMotion,
    required this.onOpen,
  });

  final RecentSong song;
  final bool checking;
  final bool enabled;
  final bool reduceMotion;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return FocusRing(
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppSpacing.md),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, box) => _tile(
            context,
            stacked:
                box.maxWidth < _recentRowMinWidth ||
                MediaQuery.textScalerOf(context).scale(1) >
                    _recentRowMaxTextScale,
          ),
        ),
      ),
    );
  }

  /// A [stacked] tile keeps only a mark beside the title.
  Widget _tile(BuildContext context, {required bool stacked}) {
    final outcome = _outcome(context);
    // With reduced motion the progress is a word, too wide to sit beside.
    final wordBelow = stacked && checking && reduceMotion;
    return ListTile(
      enabled: enabled,
      title: Text(song.title),
      subtitle: !stacked
          ? Text(song.artist)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(song.artist),
                ?outcome,
                if (wordBelow) _mark(context),
              ],
            ),
      trailing: wordBelow
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!stacked && outcome != null) ...[
                  outcome,
                  const SizedBox(width: AppSpacing.sm),
                ],
                _mark(context),
              ],
            ),
      splashColor: reduceMotion ? Colors.transparent : null,
      onTap: onOpen,
    );
  }

  /// The score of the last play, or how it ended without one.
  Widget? _outcome(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final score = song.score;
    if (score != null) {
      final number = NumberFormat.decimalPattern(l10n.localeName);
      return Text(
        number.format(score),
        style: _faded(context, Theme.of(context).textTheme.titleMedium),
      );
    }
    final (IconData, String)? status = switch (song.status) {
      PlayStatus.rejected => (Icons.block, l10n.recentNotCounted),
      PlayStatus.abandoned => (Icons.logout, l10n.statusAbandoned),
      PlayStatus.expired => (Icons.timer_off, l10n.statusExpired),
      PlayStatus.accepted || PlayStatus.unknown => null,
    };
    if (status == null) return null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(status.$1),
        const SizedBox(width: AppSpacing.xs),
        Flexible(
          child: Text(
            status.$2,
            style: _faded(context, Theme.of(context).textTheme.bodyMedium),
          ),
        ),
      ],
    );
  }

  /// A text color of its own would hide that the row is disabled.
  TextStyle? _faded(BuildContext context, TextStyle? style) =>
      enabled ? style : style?.copyWith(color: Theme.of(context).disabledColor);

  /// The progress of the check this row started, or the chevron.
  Widget _mark(BuildContext context) {
    if (!checking) return const Icon(Icons.chevron_right);
    final text = AppLocalizations.of(context).checking;
    return Semantics(
      liveRegion: true,
      label: text,
      excludeSemantics: true,
      child: reduceMotion
          ? Text(text)
          : const SizedBox.square(
              dimension: _progressSize,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
    );
  }
}
