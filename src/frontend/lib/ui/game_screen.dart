import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_errors.dart';
import '../app/router.dart' show LeaveGuard;
import '../fixtures/fixture_loader.dart';
import '../game/finish_submitter.dart';
import '../game/app_settings.dart';
import '../game/game_session.dart';
import '../game/player_clock.dart';
import '../game/recording_export.dart';
import '../game/results_breakdown.dart';
import '../game/server_session.dart';
import '../game/visibility.dart';
import '../l10n/app_localizations.dart';
import '../scoring/models.dart';
import '../scoring/rules.dart';
import 'api_error_text.dart';
import 'device_notice.dart';
import 'leave_song_dialog.dart';
import 'lyrics_view.dart';
import 'result_popup.dart';
import 'results_view.dart';
import 'sign_in_again_dialog.dart';
import 'speed_name.dart';
import 'theme.dart';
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

/// Height of the row that holds Start or Resume (a 48 px button and its focus
/// ring), reserved in every state.
const double _controlRowHeight = 52;

/// Smallest player rectangle (12.2) and the preferred one.
const Size _playerMinSize = Size(480, 270);
const Size _playerSize = Size(640, 360);

/// The game screen of one song: the official player in a reserved rectangle,
/// the player options, the live score and the lyric lanes. Leaving it
/// discards the play (A26); a player error or an internal failure shows the
/// error state and no play is recorded (A29).
///
/// With a [server] session the timeline comes from the server: the session is
/// started by Start or by the player's own play control, which counts a play,
/// and leaving after that asks first (16.1, 16.2, 16.6, 16.8).
class GameScreen extends StatefulWidget {
  const GameScreen({
    required this.song,
    required this.settings,
    required this.createPlayer,
    this.nowMs,
    required this.visibility,
    this.recordingSaver,
    this.pointer = const FinePointer(),
    this.titlePrefix = '',
    this.restoreTitle,
    this.headerTrailing,
    this.server,
    this.leaveGuard,
    super.key,
  });

  /// The song; its timeline is empty and unused when [server] is given.
  final Song song;
  final AppSettings settings;
  final PlayerFactory createPlayer;

  /// Wall clock in milliseconds; a monotonic stopwatch when null.
  final int Function()? nowMs;

  /// Whether the browser tab is visible; a hidden tab pauses the play (14.4).
  final PageVisibility visibility;

  /// Saves the development export as a file; null in a release build, which
  /// leaves the "Export recording" action out of the results view and turns the
  /// session's export off.
  final RecordingSaver? recordingSaver;

  /// The primary pointer, read for the device notice (A28).
  final PrimaryPointer pointer;

  /// Put before the browser tab title ("[Simulated] " in a development build
  /// with the simulated server).
  final String titlePrefix;

  /// The tab title to put back when the game closes (the title of the page
  /// below it); the application name when null.
  final String? restoreTitle;

  /// Shown at the end of the header (the Simulated server chip); null when
  /// there is none.
  final Widget? headerTrailing;

  /// The server session of the song; null for a practice song. The caller
  /// disposes it.
  final ServerSession? server;

  /// Lets the screen hold back an address change (the browser Back button)
  /// while leaving has to be confirmed.
  final LeaveGuard? leaveGuard;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  final Stopwatch _stopwatch = Stopwatch()..start();
  final FocusNode _startFocus = FocusNode(debugLabel: 'start');
  final FocusNode _resumeFocus = FocusNode(debugLabel: 'resume');
  final FocusNode _resultFocus = FocusNode(debugLabel: 'result-action');
  late final PlayerHandle _player;
  late GameSession _session;
  StreamSubscription<PlayerErrorReason>? _errors;
  StreamSubscription<PlayerState>? _playerStates;
  StreamSubscription<bool>? _visibilityChanges;
  Timer? _tick;
  PlayerErrorReason? _playerError;
  bool _gameFailed = false;
  bool _ready = false;
  String _appTitle = '';
  String _pageTitle = '';
  bool _reduceMotion = false;
  bool _hidden = false;
  bool _pausedByHide = false;
  bool _wasPaused = false;
  int _resolvedSeen = 0;
  final ValueNotifier<int> _time = ValueNotifier<int>(0);
  LineResult? _popup;
  bool _popupVisible = false;
  int _popupSeq = 0;
  int _popupShownAt = 0;
  bool _resultsSeen = false;
  bool _exported = false;

  /// The state of the saved result last followed.
  FinishStatus? _finishSeen;
  bool _signInOpen = false;
  bool _signInClosing = false;

  /// Where the page was before it was scrolled to free a dialog of the player.
  double? _scrolledFrom;

  /// True while the pending start was asked by the player's play control.
  bool _videoWaiting = false;
  bool _leaveDialogOpen = false;
  bool _leaveDialogClosing = false;
  bool _leaving = false;

  /// Play was asked and the player has not reported it yet.
  bool _playRequested = false;

  /// A play waits for "Keep playing": nothing plays under the leave dialog.
  bool _playOwed = false;

  /// The play was counted while the tab was hidden, so nothing was started.
  bool _heldByHide = false;

  final GlobalKey _playerBox = GlobalKey(debugLabel: 'player-box');

  /// True when leaving now would lose a counted play (or one being counted),
  /// or a result that can still be sent.
  bool get _mustConfirmLeave {
    final server = widget.server;
    if (server == null || _leaving || _failed || _session.speedRefused) {
      return false;
    }
    return _session.phase == SessionPhase.ended
        ? server.finish?.holdsResult ?? false
        : server.started || server.starting;
  }

  bool get _failed => _playerError != null || _gameFailed;

  /// The displayed result once the play has ended; null while it is running.
  PlayResult? get _results =>
      _session.phase == SessionPhase.ended ? _session.result : null;

  @override
  void initState() {
    super.initState();
    _player = widget.createPlayer(widget.song);
    // The session listens to the clock and the player in this zone, so a
    // StateError thrown by one of those handlers reaches _onZoneError.
    _session = _createSession();
    _session.addListener(_onSession);
    _errors = _player.clock.errors.listen(_onPlayerError);
    unawaited(_player.clock.whenReady.then((_) => _onReady()));
    // Same zone as the session: a failing player handler reaches _onZoneError.
    _playerStates = runZonedGuarded(
      () => _player.clock.states.listen(_onPlayerState),
      _onZoneError,
    );
    widget.server?.addListener(_onServer);
    widget.leaveGuard?.holds = _holdAddressChange;
    _hidden = widget.visibility.hidden;
    _visibilityChanges = widget.visibility.changes.listen(_onVisibility);
    _syncTick();
  }

  GameSession _createSession() => runZonedGuarded(() {
    int nowMs() => _wallMs;
    final options = widget.settings.playerOptions;
    final exportEnabled = widget.recordingSaver != null;
    return widget.server == null
        ? GameSession(
            timeline: widget.song.timeline,
            player: _player.clock,
            nowMs: nowMs,
            options: options,
            exportEnabled: exportEnabled,
          )
        : GameSession.awaiting(
            player: _player.clock,
            nowMs: nowMs,
            options: options,
            exportEnabled: exportEnabled,
          );
  }, _onZoneError)!;

  void _redraw() {
    if (mounted) setState(() {});
  }

  /// Playback from the player's own control before the timeline arrived: the
  /// video is paused at once and the session is asked for (16.8). Under the
  /// leave dialog any playback is paused and owed instead.
  void _onPlayerState(PlayerState state) {
    if (state == PlayerState.playing ||
        state == PlayerState.paused ||
        state == PlayerState.ended) {
      _playRequested = false;
    }
    if (_leaveDialogOpen &&
        (state == PlayerState.playing || state == PlayerState.buffering)) {
      _playOwed = true;
      // Not from inside the state event: the player is still delivering it.
      scheduleMicrotask(() {
        if (mounted) _player.clock.pause();
      });
    } else if (widget.server != null &&
        state == PlayerState.playing &&
        _session.awaitingTimeline &&
        !_failed) {
      // Not from inside the state event: the player is still delivering it.
      scheduleMicrotask(() {
        if (!mounted) return;
        _player.clock.pause();
        _videoWaiting = true;
        unawaited(_startServer());
        _redraw();
      });
    }
    _redraw();
  }

  /// Start and Resume. A game with a server session asks for it first.
  void _onStart() {
    if (widget.server == null || !_session.awaitingTimeline) {
      _play();
      return;
    }
    _videoWaiting = false;
    unawaited(_startServer());
  }

  void _play() {
    _playRequested = true;
    _player.clock.play();
  }

  /// Starts the server session (it does nothing while one is being asked or
  /// cannot be) and, when the timeline arrives, plays the video from where it
  /// stopped. A refusal leaves the video paused.
  Future<void> _startServer() async {
    final started = await widget.server!.start(_session.options);
    if (started == null || !mounted || _failed || _leaving) return;
    _session.begin(started.timeline, started.settings);
    if (_leaveDialogOpen) {
      _playOwed = true;
    } else if (_hidden) {
      // A hidden tab never plays (14.4): the player presses Start when back.
      _heldByHide = true;
      _redraw();
    } else {
      _play();
    }
  }

  void _onServer() {
    if (!_mustConfirmLeave) _closeLeaveDialog();
    _followFinish();
    _redraw();
  }

  /// Follows the result on its way to the server: "Sign in again" opens when it
  /// is needed, and the focus goes to the main action of the state shown.
  void _followFinish() {
    final status = widget.server?.finish?.status;
    if (status == _finishSeen) return;
    _finishSeen = status;
    // While saving there is no main action: a key meant for the song must not
    // leave the page.
    if (status == null ||
        status == FinishStatus.saving ||
        status == FinishStatus.retrying) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (status == FinishStatus.signInNeeded) {
        unawaited(_signInAgain());
      } else {
        _focusResult();
      }
    });
  }

  void _focusResult() {
    if (!_signInOpen && _resultFocus.context != null) {
      _resultFocus.requestFocus();
    }
  }

  /// "Sign in again" over the results (14.6); the result is sent after it.
  Future<void> _signInAgain() async {
    final server = widget.server!;
    final finish = server.finish;
    // Under the leave question it waits for "Stay".
    if (_signInOpen || _leaveDialogOpen || finish == null) return;
    _signInOpen = true;
    final choice = await showSignInAgainDialog(
      context,
      session: server.session,
      settings: widget.settings,
      player: _playerRect,
      scrollPlayerAway: _scrollPlayerAway,
    );
    if (!mounted) return;
    _signInOpen = false;
    _signInClosing = false;
    _scrollBack();
    switch (choice) {
      case SignInAgainChoice.signedIn:
        finish.signedIn();
      case SignInAgainChoice.signOut:
        unawaited(server.session.signOut());
      case SignInAgainChoice.resetRequired:
        server.session.expire();
      case null:
        finish.signInDismissed();
    }
  }

  /// An address change asked by the browser: true keeps the game in place.
  bool _holdAddressChange() {
    if (!_signInOpen && !_mustConfirmLeave) return false;
    _announceTitle();
    if (_signInOpen) {
      // Back closes "Sign in again" like Cancel; it waits for a running one.
      if (!_signInClosing) {
        _signInClosing = true;
        unawaited(
          Navigator.of(context).maybePop().then((_) => _signInClosing = false),
        );
      }
      return true;
    }
    if (_leaveDialogOpen) {
      // Back while the dialog is open closes it like "Keep playing".
      _closeLeaveDialog();
    } else {
      unawaited(_confirmLeave());
    }
    return true;
  }

  /// A browser that went back shows the title of that history entry until the
  /// app sets one again; an unchanged title is ignored, so another one goes
  /// first.
  void _announceTitle() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final label in [_appTitle, _pageTitle]) {
        unawaited(
          SystemChrome.setApplicationSwitcherDescription(
            ApplicationSwitcherDescription(label: label),
          ),
        );
      }
    });
  }

  /// Closes the leave dialog as "Keep playing" does, once.
  void _closeLeaveDialog() {
    if (!_leaveDialogOpen || _leaveDialogClosing || _leaving) return;
    _leaveDialogClosing = true;
    Navigator.of(context).pop(false);
  }

  /// Back on the results after "Stay", or after the answer closed the question.
  void _afterStay() {
    if (widget.server?.finish?.status == FinishStatus.signInNeeded) {
      unawaited(_signInAgain());
    } else {
      _focusResult();
    }
  }

  /// "Leave this song?". Nothing plays while the dialog is open: the video is
  /// paused and the page cannot take the focus. "Keep playing" issues the play
  /// that was running, asked or answered meanwhile.
  Future<void> _confirmLeave() async {
    if (_leaveDialogOpen) return;
    final unsentResult = _session.phase == SessionPhase.ended;
    final state = _player.clock.state;
    _playOwed =
        _playRequested ||
        state == PlayerState.playing ||
        state == PlayerState.buffering;
    _playRequested = false;
    setState(() => _leaveDialogOpen = true);
    _player.clock.pause();
    final leave = await showLeaveSongDialog(
      context,
      player: _playerRect,
      scrollPlayerAway: _scrollPlayerAway,
      unsentResult: unsentResult,
    );
    if (!mounted) return;
    if (leave) {
      _leaving = true;
      Navigator.of(context).pop();
      return;
    }
    final owed = _playOwed;
    _playOwed = false;
    _scrollBack();
    setState(() {
      _leaveDialogOpen = false;
      _leaveDialogClosing = false;
    });
    // After the rebuild, so the page takes the focus again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _failed) return;
      if (unsentResult) {
        _afterStay();
      } else {
        _afterKeepPlaying(owed);
      }
    });
  }

  void _afterKeepPlaying(bool owed) {
    final ready = _session.phase == SessionPhase.ready;
    (ready ? _startFocus : _resumeFocus).requestFocus();
    if (!owed || _session.awaitingTimeline) return;
    if (!_hidden) {
      _play();
    } else if (ready) {
      setState(() => _heldByHide = true);
    }
  }

  Rect? _playerRect() {
    final box = _playerBox.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
  }

  /// A hidden tab pauses the player and the game; a visible tab does not
  /// resume them (14.4, A14): the player presses Resume or the video's own
  /// control.
  void _onVisibility(bool hidden) {
    _hidden = hidden;
    if (hidden && _session.phase == SessionPhase.playing && !_session.paused) {
      _player.clock.pause();
    }
    _syncTick();
  }

  void _scrollPlayerAway() {
    final box = _playerBox.currentContext;
    if (box == null) return;
    final page = Scrollable.maybeOf(box, axis: Axis.vertical)?.position;
    if (page == null) return;
    _scrolledFrom ??= page.pixels;
    page.jumpTo(page.maxScrollExtent);
  }

  /// Puts the page back where it was before [_scrollPlayerAway], so the player
  /// is in view again before anything plays (ADR 0004).
  void _scrollBack() {
    final from = _scrolledFrom;
    final box = _playerBox.currentContext;
    if (from == null || box == null) return;
    _scrolledFrom = null;
    final page = Scrollable.maybeOf(box, axis: Axis.vertical)?.position;
    page?.jumpTo(math.min(from, page.maxScrollExtent));
  }

  /// The game tick is the only timer. It runs while there is something to
  /// follow: not in a hidden tab, and not while paused unless the result popup
  /// still has to go away. A player event restarts it (see [_onSession]).
  bool get _tickNeeded {
    final open =
        _session.phase == SessionPhase.ready ||
        _session.phase == SessionPhase.playing;
    return !_failed && open && !_hidden && !(_session.paused && _popup == null);
  }

  void _syncTick() {
    final needed = _tickNeeded;
    if (needed && _tick == null) {
      _tick = Timer.periodic(gameTickInterval, (_) => _onTick());
    } else if (!needed) {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _appTitle = widget.restoreTitle ?? AppLocalizations.of(context).appTitle;
  }

  @override
  void dispose() {
    _tick?.cancel();
    unawaited(_errors?.cancel());
    unawaited(_playerStates?.cancel());
    unawaited(_visibilityChanges?.cancel());
    widget.server?.removeListener(_onServer);
    // A newer game may already hold the guard while this one closes.
    if (widget.leaveGuard?.holds == _holdAddressChange) {
      widget.leaveGuard?.holds = null;
    }
    _session.removeListener(_onSession);
    _session.dispose();
    _player.clock.dispose();
    _startFocus.dispose();
    _resumeFocus.dispose();
    _resultFocus.dispose();
    _time.dispose();
    // The page below does not rebuild when this route closes, so the tab title
    // goes back to its own here.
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
    _time.value = _session.positionMs;
    _expirePopup();
    _syncTick();
  }

  /// Shows the result of the last resolved line (a send or an expiry) in the
  /// popup slot; the same notification updates the numbers.
  void _onSession() {
    _time.value = _session.positionMs;
    _followPause();
    _followRefusedSpeed();
    _syncTick();
    _followEnd();
    final results = _session.engine?.results ?? const <LineResult>[];
    if (results.length == _resolvedSeen) return;
    _resolvedSeen = results.length;
    // Lines that expire together (catch-up, a seek) show one popup, the last.
    if (results.isEmpty || !mounted) return;
    setState(() {
      _popup = results.last;
      _popupVisible = true;
      _popupSeq++;
      _popupShownAt = _wallMs;
    });
  }

  /// A video that did not take the chosen speed: the play is over with no
  /// result, so the video stops and the panel offers to play at normal speed.
  void _followRefusedSpeed() {
    if (!_session.speedRefused || _session.phase != SessionPhase.discarded) {
      return;
    }
    final state = _player.clock.state;
    if (state == PlayerState.playing || state == PlayerState.buffering) {
      _player.clock.pause();
    }
    _redraw();
  }

  /// A new play at normal speed; it counts as one of the day's plays.
  void _playAtNormalSpeed() {
    widget.settings.rememberPlayerOptions(
      _session.options.copyWith(speedPct: 100),
    );
    _playAgain();
    _onStart();
  }

  /// When the play ends the results view takes the place of the side panel and
  /// the lyrics; the video stops (it can still run when the last line is long
  /// over). A practice song focuses "Play again"; a game with a server session
  /// sends its result (16.3) and focuses as [_followFinish] says.
  void _followEnd() {
    if (_session.phase != SessionPhase.ended || _resultsSeen) return;
    _resultsSeen = true;
    // Leaving no longer asks.
    _redraw();
    final state = _player.clock.state;
    if (state == PlayerState.playing || state == PlayerState.buffering) {
      _player.clock.pause();
    }
    final server = widget.server;
    final engine = _session.engine;
    final result = _session.result;
    if (server != null && engine != null && result != null) {
      server.submitFinish(events: engine.log, clientResult: result);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusResult();
      });
    }
  }

  /// "Play again": the same video is cued at 0 in the same player (it is not
  /// loaded again) and a new empty play starts from the remembered options (A24).
  void _playAgain() {
    if (_failed) return;
    _tick?.cancel();
    _tick = null;
    _session.removeListener(_onSession);
    _session.dispose();
    _player.clock.cue();
    widget.server?.reset();
    _videoWaiting = false;
    _heldByHide = false;
    _playRequested = false;
    _session = _createSession();
    _session.addListener(_onSession);
    setState(() {
      _resultsSeen = false;
      _exported = false;
      _wasPaused = false;
      _pausedByHide = false;
      _resolvedSeen = 0;
      _popup = null;
      _popupVisible = false;
    });
    _syncTick();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startFocus.requestFocus();
    });
  }

  void _export() {
    final saver = widget.recordingSaver;
    final name = recordingName(widget.song.title);
    final json = _session.exportJson(name: name);
    if (saver == null || json == null) return;
    saver.save(fileName: recordingFileName(name), json: json);
    setState(() => _exported = true);
  }

  /// On a pause the focus goes to Resume (the typing area takes it back when
  /// the play resumes); the "left the tab" wording lasts until the next resume.
  void _followPause() {
    final paused = _session.paused;
    if (paused && !_wasPaused) {
      // The wording follows the pause the player confirmed while the tab was
      // hidden; a pause that never came leaves nothing behind.
      _pausedByHide = _hidden;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _resumeFocus.context != null) {
          _resumeFocus.requestFocus();
        }
      });
    } else if (!paused && _wasPaused) {
      _pausedByHide = false;
    }
    _wasPaused = paused;
  }

  /// Hides the popup after about 800 ms (the fade out starts earlier when
  /// motion is on). It runs on the existing game tick: there is no other timer.
  void _expirePopup() {
    if (!mounted || _popup == null) return;
    final shown = _wallMs - _popupShownAt;
    final fadeStart = _reduceMotion
        ? resultPopupDuration
        : resultPopupDuration - resultPopupFade;
    if (shown >= resultPopupDuration.inMilliseconds) {
      setState(() {
        _popup = null;
        _popupVisible = false;
      });
    } else if (_popupVisible && shown >= fadeStart.inMilliseconds) {
      setState(() => _popupVisible = false);
    }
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
    _tick = null;
    _closeLeaveDialog();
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

  void _setSpeed(int pct) {
    if (_session.setSpeed(pct)) {
      widget.settings.rememberPlayerOptions(_session.options);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final reduceMotion = reducedMotion(context, widget.settings);
    _reduceMotion = reduceMotion;
    _pageTitle =
        '${widget.titlePrefix}${l10n.gamePageTitle(widget.song.title)}';
    return PopScope(
      canPop: !_mustConfirmLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmLeave());
      },
      child: Title(
        title: _pageTitle,
        color: theme.colorScheme.primary,
        child: ExcludeFocus(
          excluding: _leaveDialogOpen,
          child: _scaffold(reduceMotion),
        ),
      ),
    );
  }

  Widget _scaffold(bool reduceMotion) {
    return Scaffold(
      // Tab follows the sections of the page (notice, header, side panel,
      // lyrics and typing), not the scrolled position of the controls: the
      // page scrolls when the window is small.
      body: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(
          secondary: ReadingOrderTraversalPolicy(),
        ),
        child: DeviceNoticeHost(
          settings: widget.settings,
          pointer: widget.pointer,
          child: LayoutBuilder(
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
      ),
    );
  }

  /// The result to show in full: the replay of the play for a practice song,
  /// only the server's one for a game with a server session (16.3).
  PlayResult? get _shownResult =>
      widget.server == null ? _results : widget.server!.finish?.result;

  Widget _resultsPanel(BuildContext context, bool reduceMotion) {
    final l10n = AppLocalizations.of(context);
    final server = widget.server;
    final today = server?.today;
    final noMore = server?.noMorePlays ?? false;
    final actions = ResultActions(
      mainFocus: _resultFocus,
      reduceMotion: reduceMotion,
      onPlayAgain: noMore ? null : _playAgain,
      playAgainHelp: today == null
          ? null
          : noMore
          ? apiErrorText(
              l10n,
              ApiErrorCode.dailyLimit,
              account: today,
              resetsAt: server!.resetsAt,
            )
          : l10n.startCountsPlay(today.plays.left, today.plays.allowance),
      onBack: () => Navigator.of(context).maybePop(),
      onExport: widget.recordingSaver != null && _session.canExport
          ? _export
          : null,
      exported: _exported,
    );
    final shown = _shownResult;
    if (shown != null) {
      return ResultsSummary(result: shown, actions: actions);
    }
    final finish = server?.finish;
    return ResultStatusPanel(
      status: finish?.status ?? FinishStatus.saving,
      retryNumber: finish?.retryNumber ?? 0,
      rejection: finish?.rejectionReason,
      local: _results!,
      actions: actions,
      onTryAgain: () => finish?.tryAgain(),
    );
  }

  Widget _body(
    BuildContext context,
    Size player,
    bool stacked,
    bool reduceMotion,
  ) {
    final area = KeyedSubtree(
      key: _playerBox,
      child: _PlayerArea(size: player, view: _player.view),
    );
    final side = ListenableBuilder(
      listenable: Listenable.merge([_session, widget.server]),
      builder: (context, _) => _failed
          ? _ErrorPanel(
              playerError: _playerError,
              reduceMotion: reduceMotion,
              counted:
                  (widget.server?.started ?? false) ||
                  (widget.server?.starting ?? false),
            )
          : _session.speedRefused
          ? _SpeedRefusedPanel(
              server: widget.server,
              reduceMotion: reduceMotion,
              onPlayAtNormalSpeed: _playAtNormalSpeed,
            )
          : _results != null
          ? _resultsPanel(context, reduceMotion)
          : _SidePanel(
              session: _session,
              ready: _ready,
              reduceMotion: reduceMotion,
              startFocus: _startFocus,
              resumeFocus: _resumeFocus,
              playerState: _player.clock.state,
              pausedByHide: _pausedByHide,
              server: widget.server,
              videoWaiting: _videoWaiting,
              heldByHide: _heldByHide,
              onStart: _onStart,
              onAccents: _setAccents,
              onCase: _setCase,
              onSpeed: _setSpeed,
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FocusTraversalOrder(
          order: const NumericFocusOrder(1),
          child: ListenableBuilder(
            listenable: Listenable.merge([_session, widget.server]),
            builder: (context, _) => _Header(
              song: widget.song,
              reduceMotion: reduceMotion,
              // One "Back to songs": the panel holds it in those states.
              showBack:
                  !_failed &&
                  _results == null &&
                  widget.server?.refusal != ApiErrorCode.songNotResolved,
              trailing: widget.headerTrailing,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (stacked) ...[
          area,
          const SizedBox(height: AppSpacing.md),
          FocusTraversalOrder(order: const NumericFocusOrder(2), child: side),
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              area,
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: FocusTraversalOrder(
                  order: const NumericFocusOrder(2),
                  child: side,
                ),
              ),
            ],
          ),
        if (!_failed) ...[
          const SizedBox(height: AppSpacing.md),
          FocusTraversalOrder(
            order: const NumericFocusOrder(3),
            child: ListenableBuilder(
              listenable: Listenable.merge([_session, widget.server]),
              builder: (context, _) => _session.speedRefused
                  ? const SizedBox.shrink()
                  : _results != null
                  ? _shownResult == null
                        ? const SizedBox.shrink()
                        : ResultsBreakdown(
                            lines: buildBreakdown(
                              _session.timeline,
                              _shownResult!,
                            ),
                          )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LyricsView(
                          timeline: _session.timeline,
                          session: _session,
                          time: _time,
                          reduceMotion: reduceMotion,
                          popup: ResultPopup(
                            key: ValueKey<int>(_popupSeq),
                            result: _popup,
                            visible: _popupVisible,
                            reduceMotion: reduceMotion,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        TypingArea(
                          session: _session,
                          onFailure: () => _fail(gameFailed: true),
                        ),
                      ],
                    ),
            ),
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
    this.trailing,
  });

  final Song song;
  final bool reduceMotion;

  /// Shown after the heading, when there is one.
  final Widget? trailing;

  /// False in the error state and in the results view, where the panel holds
  /// the only way back and a screen reader hears it once.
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
          if (trailing != null) ...[
            const SizedBox(width: AppSpacing.md),
            trailing!,
          ],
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
    required this.resumeFocus,
    required this.playerState,
    required this.pausedByHide,
    required this.server,
    required this.videoWaiting,
    required this.heldByHide,
    required this.onStart,
    required this.onAccents,
    required this.onCase,
    required this.onSpeed,
  });

  final ServerSession? server;

  /// True when the player's own play control asked for the session.
  final bool videoWaiting;

  /// True when the play was counted while the tab was hidden.
  final bool heldByHide;

  final GameSession session;
  final bool ready;
  final bool reduceMotion;
  final FocusNode startFocus;
  final FocusNode resumeFocus;
  final PlayerState playerState;
  final bool pausedByHide;
  final VoidCallback onStart;
  final ValueChanged<bool> onAccents;
  final ValueChanged<bool> onCase;
  final ValueChanged<int> onSpeed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final server = this.server;
    final editable = session.optionsEditable && !(server?.starting ?? false);
    final options = session.options;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Hud(session: session),
        const SizedBox(height: AppSpacing.md),
        Semantics(
          header: true,
          child: Text(l10n.optionsTitle, style: theme.textTheme.titleMedium),
        ),
        _OptionRow(
          label: l10n.optionIgnoreAccents,
          value: options.accentInsensitive,
          reduceMotion: reduceMotion,
          onChanged: editable ? onAccents : null,
        ),
        _OptionRow(
          label: l10n.optionIgnoreCase,
          value: options.caseInsensitive,
          reduceMotion: reduceMotion,
          onChanged: editable ? onCase : null,
        ),
        _SpeedRow(
          value: options.speedPct,
          reduceMotion: reduceMotion,
          onChanged: editable ? onSpeed : null,
        ),
        _ReservedText(
          text: editable ? l10n.optionsEditableHelp : l10n.optionsLockedHelp,
          alternatives: [l10n.optionsEditableHelp, l10n.optionsLockedHelp],
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _controlRowHeight),
          child: _controlRow(context, l10n),
        ),
        _NoticeSlot(
          paused: _pauseNotice(l10n),
          seeked: session.engine?.seeked ?? false,
          reserve: [
            l10n.noticePaused,
            l10n.noticePausedHidden,
            l10n.noticeBuffering,
          ],
          seekText: l10n.noticeSeeked,
          waiting: videoWaiting && (server?.starting ?? false)
              ? l10n.waitingForLyrics
              : null,
          refusal: _refusalNotice(l10n),
          header: _playsLeftLine(context, l10n),
          counted: heldByHide && session.phase == SessionPhase.ready
              ? l10n.playCountedPressStart
              : null,
        ),
      ],
    );
  }

  /// Start while the play has not started, Resume while it is paused; the row
  /// keeps its height in every state so nothing below it moves (ui-brief).
  Widget _controlRow(BuildContext context, AppLocalizations l10n) {
    if (session.phase == SessionPhase.ready) {
      if (server?.refusal == ApiErrorCode.songNotResolved) {
        // The song has to be checked again from Play.
        return Align(
          alignment: Alignment.centerLeft,
          child: _BackButton(reduceMotion: reduceMotion, autofocus: true),
        );
      }
      return _StartRow(
        ready: ready,
        starting: server?.starting ?? false,
        blocked: server?.blocked ?? false,
        reduceMotion: reduceMotion,
        focusNode: startFocus,
        onStart: onStart,
      );
    }
    if (session.phase == SessionPhase.playing &&
        session.paused &&
        playerState != PlayerState.buffering) {
      return Align(
        alignment: Alignment.centerLeft,
        child: FocusRing(
          child: FilledButton.icon(
            focusNode: resumeFocus,
            style: FilledButton.styleFrom(
              splashFactory: reduceMotion ? NoSplash.splashFactory : null,
            ),
            onPressed: onStart,
            icon: const Icon(Icons.play_arrow),
            label: Text(l10n.resume),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  /// Under Start before a session exists: what Start will count.
  Widget? _playsLeftLine(BuildContext context, AppLocalizations l10n) {
    final server = this.server;
    final today = server?.today;
    if (server == null ||
        today == null ||
        server.started ||
        server.blocked ||
        session.phase != SessionPhase.ready) {
      return null;
    }
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Text(
        l10n.startCountsPlay(today.plays.left, today.plays.allowance),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  /// Why the play cannot start, when it cannot.
  String? _refusalNotice(AppLocalizations l10n) {
    final server = this.server;
    if (server == null || session.phase != SessionPhase.ready) return null;
    final code = server.noPlaysLeft ? ApiErrorCode.dailyLimit : server.refusal;
    if (code == null || server.started) return null;
    final today = server.today;
    return apiErrorText(
      l10n,
      code,
      account: today,
      resetsAt: today == null ? null : server.resetsAt,
    );
  }

  String? _pauseNotice(AppLocalizations l10n) {
    if (session.phase != SessionPhase.playing || !session.paused) return null;
    if (pausedByHide) return l10n.noticePausedHidden;
    return playerState == PlayerState.buffering
        ? l10n.noticeBuffering
        : l10n.noticePaused;
  }
}

/// Height of [text] laid out at [width] with the text scale of [context].
double _textHeight(
  BuildContext context,
  String text,
  TextStyle? style,
  double width,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: math.max(0, width));
  final height = painter.height;
  painter.dispose();
  return height;
}

/// A text that keeps the height of the tallest of [alternatives], so a change
/// of wording does not move what is below it.
class _ReservedText extends StatelessWidget {
  const _ReservedText({
    required this.text,
    required this.alternatives,
    required this.style,
  });

  final String text;
  final List<String> alternatives;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final reserved = alternatives
            .map((t) => _textHeight(context, t, style, constraints.maxWidth))
            .reduce(math.max);
        return ConstrainedBox(
          constraints: BoxConstraints(minHeight: reserved),
          child: Text(text, style: style),
        );
      },
    );
  }
}

/// The notice slot of the side panel (ui-brief: up to two notices). It reserves
/// the height of the tallest pause notice plus the seek notice from the start
/// of the screen, at the current width and text scale, so a pause or a seek
/// never moves the lyrics and the typing area.
class _NoticeSlot extends StatelessWidget {
  const _NoticeSlot({
    required this.paused,
    required this.seeked,
    required this.reserve,
    required this.seekText,
    this.waiting,
    this.refusal,
    this.header,
    this.counted,
  });

  /// Says the play is counted and waits for Start.
  final String? counted;

  /// Shown first: the plays left, before the play starts.
  final Widget? header;

  /// Shown while the video waits for the timeline.
  final String? waiting;

  /// Why the start was refused.
  final String? refusal;

  /// The text of the pause notice, or null when the play is not paused.
  final String? paused;
  final bool seeked;

  /// Every wording the pause notice can take.
  final List<String> reserve;
  final String seekText;

  static const double _gap = AppSpacing.sm;
  static const double _horizontal = _Notice.horizontalPadding * 2;
  static const double _vertical = _Notice.verticalPadding * 2;
  static const double _iconWidth = 24 + AppSpacing.sm;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, constraints) {
        final textWidth = constraints.maxWidth - _horizontal - _iconWidth;
        double noticeHeight(String text) =>
            math.max(24, _textHeight(context, text, style, textWidth)) +
            _vertical;
        final pause = reserve.map(noticeHeight).reduce(math.max);
        final reserved = _gap + pause + _gap + noticeHeight(seekText);
        return ConstrainedBox(
          constraints: BoxConstraints(minHeight: reserved),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?header,
              if (counted != null)
                Padding(
                  padding: const EdgeInsets.only(top: _gap),
                  child: _Notice(icon: Icons.info_outline, text: counted!),
                ),
              if (waiting != null)
                Padding(
                  padding: const EdgeInsets.only(top: _gap),
                  child: _Notice(icon: Icons.hourglass_empty, text: waiting!),
                ),
              if (refusal != null)
                Padding(
                  padding: const EdgeInsets.only(top: _gap),
                  child: _Notice(icon: Icons.error_outline, text: refusal!),
                ),
              if (paused != null)
                Padding(
                  padding: const EdgeInsets.only(top: _gap),
                  child: _Notice(
                    icon: Icons.pause_circle_outline,
                    text: paused!,
                  ),
                ),
              if (seeked)
                Padding(
                  padding: const EdgeInsets.only(top: _gap),
                  child: _Notice(icon: Icons.info_outline, text: seekText),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// A persistent notice of the side panel: an icon and a sentence, announced
/// to a screen reader when it appears (ui-brief: secondaryContainer colors).
class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text});

  static const double horizontalPadding = AppSpacing.sm + AppSpacing.xs;
  static const double verticalPadding = AppSpacing.sm;

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(AppSpacing.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: verticalPadding,
        ),
        child: Semantics(
          container: true,
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: colors.onSecondaryContainer),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  text,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: colors.onSecondaryContainer),
                ),
              ),
            ],
          ),
        ),
      ),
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
    required this.reduceMotion,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final bool reduceMotion;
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
              child: Switch(
                value: value,
                onChanged: onChanged,
                overlayColor: reduceMotion ? noPressRipple : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The playback speed: one stop of the Tab order, changed with the arrow keys
/// or a click.
class _SpeedRow extends StatelessWidget {
  const _SpeedRow({
    required this.value,
    required this.reduceMotion,
    required this.onChanged,
  });

  final int value;
  final bool reduceMotion;
  final ValueChanged<int>? onChanged;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    // [speedPcts] runs from the fastest, on the left, to the slowest.
    final step =
        key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.arrowDown
        ? 1
        : key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowUp
        ? -1
        : 0;
    final change = onChanged;
    if (step == 0 || change == null || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final next = (speedPcts.indexOf(value) + step).clamp(
      0,
      speedPcts.length - 1,
    );
    change(speedPcts[next]);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final change = onChanged;
    return Wrap(
      spacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(l10n.optionSpeed),
        FocusRing(
          child: Focus(
            debugLabel: 'speed',
            canRequestFocus: change != null,
            skipTraversal: change == null,
            onKeyEvent: _onKey,
            child: Semantics(
              container: true,
              label: l10n.optionSpeed,
              value: speedName(value),
              child: ExcludeFocus(
                child: SegmentedButton<int>(
                  segments: [
                    for (final pct in speedPcts)
                      ButtonSegment<int>(
                        value: pct,
                        label: Text(speedName(pct)),
                      ),
                  ],
                  selected: {value},
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    splashFactory: reduceMotion ? NoSplash.splashFactory : null,
                  ),
                  onSelectionChanged: change == null
                      ? null
                      : (selection) => change(selection.single),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The play that ended because the video did not take its speed: what happened
/// and a new play at normal speed.
class _SpeedRefusedPanel extends StatelessWidget {
  const _SpeedRefusedPanel({
    required this.server,
    required this.reduceMotion,
    required this.onPlayAtNormalSpeed,
  });

  final ServerSession? server;
  final bool reduceMotion;
  final VoidCallback onPlayAtNormalSpeed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final server = this.server;
    final today = server?.today;
    final noMore = server?.noMorePlays ?? false;
    final help = today == null
        ? null
        : noMore
        ? apiErrorText(
            l10n,
            ApiErrorCode.dailyLimit,
            account: today,
            resetsAt: server!.resetsAt,
          )
        : l10n.startCountsPlay(today.plays.left, today.plays.allowance);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Notice(icon: Icons.info_outline, text: l10n.speedRefused),
        const SizedBox(height: AppSpacing.md),
        // Never focused by itself: a Space or Enter meant for the song must not
        // spend another play.
        FocusRing(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              splashFactory: reduceMotion ? NoSplash.splashFactory : null,
            ),
            onPressed: noMore ? null : onPlayAtNormalSpeed,
            icon: const Icon(Icons.play_arrow),
            label: Text(l10n.playAtNormalSpeed),
          ),
        ),
        if (help != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(help),
          ),
      ],
    );
  }
}

class _StartRow extends StatelessWidget {
  const _StartRow({
    required this.ready,
    required this.starting,
    required this.blocked,
    required this.reduceMotion,
    required this.focusNode,
    required this.onStart,
  });

  /// True while the session is asked for: the button ignores presses and
  /// keeps the focus.
  final bool starting;

  /// True when the server cannot start a play now.
  final bool blocked;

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
            onPressed: !ready || blocked
                ? null
                : starting
                ? () {}
                : onStart,
            icon: const Icon(Icons.play_arrow),
            label: starting
                ? Semantics(liveRegion: true, child: Text(l10n.starting))
                : Text(l10n.start),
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
  const _ErrorPanel({
    required this.playerError,
    required this.reduceMotion,
    required this.counted,
  });

  final bool reduceMotion;

  /// True when a server session was started: the play counts.
  final bool counted;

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
                Text(counted ? l10n.playStillCounts : l10n.errorNoPlay),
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
