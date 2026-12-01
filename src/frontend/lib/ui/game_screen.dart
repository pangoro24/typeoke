import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../fixtures/fixture_loader.dart';
import '../game/app_settings.dart';
import '../game/game_session.dart';
import '../game/player_clock.dart';
import '../l10n/app_localizations.dart';
import '../scoring/models.dart';
import '../scoring/rules.dart';
import 'lyrics_view.dart';
import 'theme.dart';
import 'tier_popup.dart';
import 'typing_area.dart';

/// The player of a song as the game screen needs it: the clock the game follows
/// and the widget that shows it. The widget is built once and keeps its place.
class PlayerHandle {
  const PlayerHandle({required this.clock, required this.view});

  final PlayerClock clock;
  final Widget view;
}

/// Creates the player of [song]; the browser build returns the YouTube player,
/// a widget test returns the simulated one.
typedef PlayerFactory = PlayerHandle Function(Song song);

/// How often the game follows the player. The sync clock reads the player every
/// 100 ms and interpolates in between, so a finer cadence only moves the view.
const Duration gameTickInterval = Duration(milliseconds: 33);

/// Key of the reserved player rectangle (nothing is ever drawn over it).
const Key playerAreaKey = ValueKey<String>('player-area');

/// Page width from which the side panel sits next to the player.
const double _sideBySideMinWidth = 1100;

/// Widest content of the game screen.
const double _contentMaxWidth = 1280;

/// Height of the header row with the "Back to songs" button (button and focus
/// ring); the row keeps it without the button so the player does not move.
const double _headerMinHeight = 52;

/// Smallest player rectangle (12.2) and the preferred one.
const Size _playerMinSize = Size(480, 270);
const Size _playerSize = Size(640, 360);

/// The game screen of one song: the official player in a reserved rectangle,
/// the two player options, the live score and the lyric lanes. Leaving it
/// discards the play (A26); a player error or an internal failure shows the
/// error state and no play is recorded (A29).
class GameScreen extends StatefulWidget {
  const GameScreen({
    required this.song,
    required this.settings,
    required this.createPlayer,
    this.nowMs,
    super.key,
  });

  final Song song;
  final AppSettings settings;
  final PlayerFactory createPlayer;

  /// Wall clock in milliseconds; a monotonic stopwatch when null.
  final int Function()? nowMs;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  final Stopwatch _stopwatch = Stopwatch()..start();
  final FocusNode _startFocus = FocusNode(debugLabel: 'start');
  late final PlayerHandle _player;
  late final GameSession _session;
  StreamSubscription<PlayerErrorReason>? _errors;
  Timer? _tick;
  PlayerErrorReason? _playerError;
  bool _gameFailed = false;
  bool _ready = false;
  String _appTitle = '';
  bool _reduceMotion = false;
  int _resolvedSeen = 0;
  int _timeSignature = 0;
  Tier? _popupTier;
  bool _popupVisible = false;
  int _popupSeq = 0;
  int _popupShownAt = 0;

  bool get _failed => _playerError != null || _gameFailed;

  @override
  void initState() {
    super.initState();
    _player = widget.createPlayer(widget.song);
    // The session listens to the clock and the player in this zone, so a
    // StateError thrown by one of those handlers reaches _onZoneError.
    _session = runZonedGuarded(
      () => GameSession(
        timeline: widget.song.timeline,
        player: _player.clock,
        nowMs: widget.nowMs ?? () => _stopwatch.elapsedMilliseconds,
        options: widget.settings.playerOptions,
      ),
      _onZoneError,
    )!;
    _session.addListener(_onSession);
    _errors = _player.clock.errors.listen(_onPlayerError);
    unawaited(_player.clock.whenReady.then((_) => _onReady()));
    _tick = Timer.periodic(gameTickInterval, (_) => _onTick());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _appTitle = AppLocalizations.of(context).appTitle;
  }

  @override
  void dispose() {
    _tick?.cancel();
    unawaited(_errors?.cancel());
    _session.removeListener(_onSession);
    _session.dispose();
    _player.clock.dispose();
    _startFocus.dispose();
    // The song list does not rebuild when this route closes, so the page title
    // goes back to the application name here.
    unawaited(
      SystemChrome.setApplicationSwitcherDescription(
        ApplicationSwitcherDescription(label: _appTitle),
      ),
    );
    super.dispose();
  }

  void _onReady() {
    if (!mounted || _failed) return;
    setState(() => _ready = true);
    // The button is enabled by the rebuild; it can take the focus after it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startFocus.requestFocus();
    });
  }

  int get _wallMs => (widget.nowMs ?? () => _stopwatch.elapsedMilliseconds)();

  void _onTick() {
    try {
      _session.tick();
    } on StateError {
      _fail(gameFailed: true);
      return;
    }
    _refreshTimeDependentView();
    if (_session.phase != SessionPhase.ready &&
        _session.phase != SessionPhase.playing) {
      _tick?.cancel();
    }
  }

  /// Shows the tier of the last resolved word (a commit or an expiry) in the
  /// popup slot; the same notification updates the numbers (13.5).
  void _onSession() {
    final results = _session.engine?.results ?? const <WordResult>[];
    if (results.length == _resolvedSeen) return;
    _resolvedSeen = results.length;
    // Intentional: words that expire together (catch-up, a seek) show one popup, the last tier.
    if (results.isEmpty || !mounted) return;
    setState(() {
      _popupTier = results.last.tier;
      _popupVisible = true;
      _popupSeq++;
      _popupShownAt = _wallMs;
    });
  }

  /// Hides the popup after about 800 ms (the fade out starts earlier when
  /// motion is on) and re-draws the lyrics when the playhead moves a word to or
  /// from locked, or a line to or from "not yet typeable". It runs on the
  /// existing game tick: there is no other timer.
  void _refreshTimeDependentView() {
    if (!mounted) return;
    final shown = _wallMs - _popupShownAt;
    final fadeStart = _reduceMotion
        ? tierPopupDuration
        : tierPopupDuration - tierPopupFade;
    var changed = false;
    if (_popupTier != null && shown >= tierPopupDuration.inMilliseconds) {
      _popupTier = null;
      _popupVisible = false;
      changed = true;
    } else if (_popupVisible && shown >= fadeStart.inMilliseconds) {
      _popupVisible = false;
      changed = true;
    }
    final signature = _lyricsTimeSignature();
    if (signature != _timeSignature) {
      _timeSignature = signature;
      changed = true;
    }
    if (changed) setState(() {});
  }

  int _lyricsTimeSignature() {
    final engine = _session.engine;
    if (engine == null) return 0;
    final at = _session.positionMs;
    final lead = _session.config.leadInMs;
    var upcoming = 0;
    for (final line in widget.song.timeline.lines) {
      if (line.startMs - lead > at) upcoming++;
    }
    return Object.hash(engine.isLocked(at), upcoming);
  }

  void _onZoneError(Object error, StackTrace stack) {
    if (error is StateError) {
      _fail(gameFailed: true);
    } else {
      Zone.current.handleUncaughtError(error, stack);
    }
  }

  void _onPlayerError(PlayerErrorReason reason) {
    final open =
        _session.phase == SessionPhase.ready ||
        _session.phase == SessionPhase.playing;
    if (open) _fail(reason: reason);
  }

  void _fail({PlayerErrorReason? reason, bool gameFailed = false}) {
    if (!mounted || _failed) return;
    _tick?.cancel();
    _session.discard();
    setState(() {
      _playerError = reason;
      _gameFailed = gameFailed;
    });
  }

  void _setAccents(bool value) {
    if (_session.setAccentInsensitive(value)) {
      widget.settings.rememberPlayerOptions(_session.options);
    }
  }

  void _setCase(bool value) {
    if (_session.setCaseInsensitive(value)) {
      widget.settings.rememberPlayerOptions(_session.options);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) || widget.settings.reduceMotion;
    _reduceMotion = reduceMotion;
    return Title(
      title: l10n.gamePageTitle(widget.song.title),
      color: theme.colorScheme.primary,
      child: Scaffold(
        body: LayoutBuilder(
          builder: (context, constraints) {
            const padding = AppSpacing.md;
            final pageWidth = math.max(
              constraints.maxWidth,
              _playerMinSize.width + 2 * padding,
            );
            final available =
                math.min(pageWidth, _contentMaxWidth) - 2 * padding;
            final stacked = available < _sideBySideMinWidth;
            final playerWidth = stacked
                ? available.clamp(_playerMinSize.width, _playerSize.width)
                : _playerSize.width;
            final player = Size(playerWidth, playerWidth * 9 / 16);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: pageWidth,
                child: SingleChildScrollView(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: _contentMaxWidth,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(padding),
                        child: _body(context, player, stacked, reduceMotion),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    Size player,
    bool stacked,
    bool reduceMotion,
  ) {
    final area = _PlayerArea(size: player, view: _player.view);
    final side = ListenableBuilder(
      listenable: _session,
      builder: (context, _) => _failed
          ? _ErrorPanel(playerError: _playerError, reduceMotion: reduceMotion)
          : _SidePanel(
              session: _session,
              ready: _ready,
              reduceMotion: reduceMotion,
              startFocus: _startFocus,
              onStart: _player.clock.play,
              onAccents: _setAccents,
              onCase: _setCase,
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Header(
          song: widget.song,
          reduceMotion: reduceMotion,
          showBack: !_failed,
        ),
        const SizedBox(height: AppSpacing.md),
        if (stacked) ...[
          area,
          const SizedBox(height: AppSpacing.md),
          side,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              area,
              const SizedBox(width: AppSpacing.lg),
              Expanded(child: side),
            ],
          ),
        if (!_failed) ...[
          const SizedBox(height: AppSpacing.lg),
          ListenableBuilder(
            listenable: _session,
            builder: (context, _) => LyricsView(
              timeline: widget.song.timeline,
              session: _session,
              popup: TierPopup(
                key: ValueKey<int>(_popupSeq),
                tier: _popupTier,
                visible: _popupVisible,
                reduceMotion: reduceMotion,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TypingArea(
            session: _session,
            onFailure: () => _fail(gameFailed: true),
          ),
        ],
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.song,
    required this.reduceMotion,
    required this.showBack,
  });

  final Song song;
  final bool reduceMotion;

  /// False in the error state, where the panel holds the only way back and a
  /// screen reader hears it once.
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final language = song.language == 'es'
        ? l10n.songLanguageEs
        : l10n.songLanguageEn;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _headerMinHeight),
      child: Row(
        children: [
          if (showBack) ...[
            _BackButton(reduceMotion: reduceMotion),
            const SizedBox(width: AppSpacing.md),
          ],
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                l10n.gameHeading(song.title, language),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.reduceMotion, this.autofocus = false});

  final bool reduceMotion;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final splash = reduceMotion ? NoSplash.splashFactory : null;
    return FocusRing(
      child: autofocus
          ? FilledButton.icon(
              autofocus: true,
              style: FilledButton.styleFrom(splashFactory: splash),
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back),
              label: Text(l10n.backToSongs),
            )
          : TextButton.icon(
              style: TextButton.styleFrom(splashFactory: splash),
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back),
              label: Text(l10n.backToSongs),
            ),
    );
  }
}

/// The reserved rectangle of the player. It holds only the player widget.
class _PlayerArea extends StatelessWidget {
  const _PlayerArea({required this.size, required this.view});

  final Size size;
  final Widget view;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: AppLocalizations.of(context).playerLabel,
      child: SizedBox(
        key: playerAreaKey,
        width: size.width,
        height: size.height,
        child: ColoredBox(color: const Color(0xFF000000), child: view),
      ),
    );
  }
}

class _SidePanel extends StatelessWidget {
  const _SidePanel({
    required this.session,
    required this.ready,
    required this.reduceMotion,
    required this.startFocus,
    required this.onStart,
    required this.onAccents,
    required this.onCase,
  });

  final GameSession session;
  final bool ready;
  final bool reduceMotion;
  final FocusNode startFocus;
  final VoidCallback onStart;
  final ValueChanged<bool> onAccents;
  final ValueChanged<bool> onCase;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final editable = session.optionsEditable;
    final options = session.options;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Hud(session: session),
        const SizedBox(height: AppSpacing.lg),
        Semantics(
          header: true,
          child: Text(l10n.optionsTitle, style: theme.textTheme.titleMedium),
        ),
        _OptionRow(
          label: l10n.optionIgnoreAccents,
          value: options.accentInsensitive,
          onChanged: editable ? onAccents : null,
        ),
        _OptionRow(
          label: l10n.optionIgnoreCase,
          value: options.caseInsensitive,
          onChanged: editable ? onCase : null,
        ),
        Text(
          editable ? l10n.optionsEditableHelp : l10n.optionsLockedHelp,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (session.phase == SessionPhase.ready) ...[
          const SizedBox(height: AppSpacing.md),
          _StartRow(
            ready: ready,
            reduceMotion: reduceMotion,
            focusNode: startFocus,
            onStart: onStart,
          ),
        ],
      ],
    );
  }
}

class _Hud extends StatelessWidget {
  const _Hud({required this.session});

  final GameSession session;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final engine = session.engine;
    final noValue = l10n.hudNoValue;
    var score = noValue;
    var combo = noValue;
    var accuracy = noValue;
    if (engine != null) {
      score = NumberFormat.decimalPattern(locale).format(engine.score);
      final multiplier = comboMultiplierPct(engine.combo, session.config) / 100;
      combo = l10n.hudComboValue(
        NumberFormat.decimalPattern(locale).format(engine.combo),
        NumberFormat('#,##0.##', locale).format(multiplier),
      );
      if (engine.results.isNotEmpty) {
        accuracy = (NumberFormat.percentPattern(
          locale,
        )..minimumFractionDigits = 1).format(engine.accuracyBp / 10000);
      }
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _Stat(label: l10n.hudScore, value: score),
        ),
        Expanded(
          child: _Stat(label: l10n.hudCombo, value: combo),
        ),
        Expanded(
          child: _Stat(label: l10n.hudAccuracy, value: accuracy),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Text(value, style: theme.textTheme.headlineSmall),
        ],
      ),
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return MergeSemantics(
      child: Semantics(
        readOnly: onChanged == null,
        child: Row(
          children: [
            Expanded(child: Text(label)),
            Text(value ? l10n.optionOn : l10n.optionOff),
            const SizedBox(width: AppSpacing.sm),
            FocusRing(
              child: Switch(value: value, onChanged: onChanged),
            ),
          ],
        ),
      ),
    );
  }
}

class _StartRow extends StatelessWidget {
  const _StartRow({
    required this.ready,
    required this.reduceMotion,
    required this.focusNode,
    required this.onStart,
  });

  final bool ready;
  final bool reduceMotion;
  final FocusNode focusNode;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        FocusRing(
          child: FilledButton.icon(
            focusNode: focusNode,
            style: FilledButton.styleFrom(
              splashFactory: reduceMotion ? NoSplash.splashFactory : null,
            ),
            onPressed: ready ? onStart : null,
            icon: const Icon(Icons.play_arrow),
            label: Text(l10n.start),
          ),
        ),
        if (!ready) ...[
          const SizedBox(width: AppSpacing.md),
          if (!reduceMotion) ...[
            const SizedBox.square(
              dimension: AppSpacing.md,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: AppSpacing.sm),
          ],
          Flexible(
            child: Semantics(liveRegion: true, child: Text(l10n.loadingPlayer)),
          ),
        ],
      ],
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.playerError, required this.reduceMotion});

  final bool reduceMotion;

  /// Why the player failed; null when the game itself stopped.
  final PlayerErrorReason? playerError;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reason = switch (playerError) {
      PlayerErrorReason.invalidVideoId => l10n.errorInvalidVideoId,
      PlayerErrorReason.videoNotFound => l10n.errorVideoNotFound,
      PlayerErrorReason.notEmbeddable => l10n.errorNotEmbeddable,
      PlayerErrorReason.playbackError => l10n.errorPlaybackError,
      PlayerErrorReason.playerNotLoaded => l10n.errorPlayerNotLoaded,
      null => l10n.errorGameFailed,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(AppSpacing.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: DefaultTextStyle.merge(
            style: TextStyle(color: colors.onErrorContainer),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.error_outline, color: colors.onErrorContainer),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        l10n.errorTitle,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: colors.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(reason),
                Text(l10n.errorNoPlay),
                const SizedBox(height: AppSpacing.md),
                _BackButton(reduceMotion: reduceMotion, autofocus: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
