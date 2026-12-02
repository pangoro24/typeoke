/// Temporary measurement panel of task 5.12 (never committed). It sits under
/// the typing area, never over the player, and takes no keyboard focus. It
/// never logs or stores lyrics or typed text.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../fixtures/fixture_loader.dart';
import '../game/game_session.dart';
import '../game/player_clock.dart';
import '../game/visibility.dart';
import 'burst_generator.dart';
import '../viability/metrics.dart' as metrics;
import 'measure_host.dart';
import 'measure_recorder.dart';

/// Cadence of the probe that reads the player and the game playhead.
const Duration _probeCadence = Duration(milliseconds: 20);

/// A typed key that produced no change within this time is forgotten.
const double _keyPairingWindowMs = 500;

/// Characters at which the burst empties the typing buffer.
const int _burstClearAt = 60;

/// The measurement panel.
class MeasureOverlay extends StatefulWidget {
  const MeasureOverlay({
    required this.host,
    required this.song,
    required this.clock,
    required this.session,
    required this.visibility,
    super.key,
  });

  final MeasureHost host;
  final Song song;
  final PlayerClock clock;

  /// The current session (it is replaced by "Play again").
  final GameSession Function() session;
  final PageVisibility visibility;

  @override
  State<MeasureOverlay> createState() => _MeasureOverlayState();
}

class _MeasureOverlayState extends State<MeasureOverlay> {
  final MeasureRecorder _rec = MeasureRecorder();
  final List<double> _pendingKeys = [];
  late final BurstGenerator _generator;
  StreamSubscription<PlayerState>? _states;
  StreamSubscription<bool>? _visibility;
  Timer? _probe;
  Timer? _refresh;
  GameSession? _attached;
  String _lastText = '';
  double? _lastFrameEnd;
  bool _burstRunning = false;
  List<int> _registered = [];
  String? _json;
  final TextEditingController _jsonField = TextEditingController();
  String _message = '';

  GameSession get _session => widget.session();

  @override
  void initState() {
    super.initState();
    final host = widget.host;
    _generator = BurstGenerator(dispatch: _burstKey, nowMs: host.nowMs);
    _states = widget.clock.states.listen(
      (s) => _rec.onPlayerState(host.nowMs(), s, _input()),
    );
    _visibility = widget.visibility.changes.listen(
      (hidden) =>
          _rec.onVisibility(host.nowMs(), hidden, playingNow: _gamePlaying()),
    );
    HardwareKeyboard.instance.addHandler(_onKey);
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _probe = Timer.periodic(_probeCadence, (_) => _onProbe());
    _refresh = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _generator.cancel();
    _probe?.cancel();
    _refresh?.cancel();
    unawaited(_states?.cancel());
    unawaited(_visibility?.cancel());
    HardwareKeyboard.instance.removeHandler(_onKey);
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _attached?.removeListener(_onSession);
    _jsonField.dispose();
    super.dispose();
  }

  bool _gamePlaying() =>
      _session.phase == SessionPhase.playing &&
      !_session.paused &&
      widget.clock.state == PlayerState.playing;

  bool _steady() =>
      _session.phase == SessionPhase.playing &&
      !_session.paused &&
      widget.clock.state == PlayerState.playing &&
      !widget.visibility.hidden;

  ProbeInput _input() => ProbeInput(
    nowMs: widget.host.nowMs(),
    reportedMs: widget.clock.currentTimeMs.toDouble(),
    playerState: widget.clock.state,
    gameMs: _session.positionMs.toDouble(),
    gamePlaying: _session.phase == SessionPhase.playing,
    gamePaused: _session.paused,
  );

  void _onProbe() {
    final session = _session;
    if (!identical(session, _attached)) {
      _attached?.removeListener(_onSession);
      _attached = session..addListener(_onSession);
      _lastText = session.typedText;
    }
    _rec.onProbe(_input());
  }

  bool _onKey(KeyEvent event) {
    final steady = _steady() && !_burstRunning;
    if (event is KeyDownEvent && event.character != null && steady) {
      _pendingKeys.add(event.timeStamp.inMicroseconds / 1000);
    }
    return false;
  }

  /// Pairs the newest pending key with the typed-text change it caused and
  /// takes the time to the next painted frame (criterion 1.3). Older pending
  /// keys changed nothing (the keydown comes before its own text change), so
  /// they are discarded and never paired with a later change.
  void _onSession() {
    final text = _session.typedText;
    if (text == _lastText) return;
    _lastText = text;
    if (_burstRunning || _pendingKeys.isEmpty) return;
    final now = widget.host.nowMs();
    final start = _pendingKeys.last;
    _rec.keystrokesDiscarded += _pendingKeys.length - 1;
    _pendingKeys.clear();
    if (now - start > _keyPairingWindowMs) {
      _rec.keystrokesDiscarded++;
      return;
    }
    WidgetsBinding.instance
      ..addPostFrameCallback(
        (_) => _rec.addKeyLatency(widget.host.nowMs() - start),
      )
      ..ensureVisualUpdate();
  }

  void _onTimings(List<FrameTiming> timings) {
    if (!_steady()) {
      _lastFrameEnd = null;
      return;
    }
    for (final t in timings) {
      final end = t.timestampInMicroseconds(FramePhase.rasterFinish) / 1000;
      final previous = _lastFrameEnd;
      _lastFrameEnd = end;
      _rec.addFrame(
        t.totalSpan.inMicroseconds / 1000,
        previous == null ? null : end - previous,
      );
    }
  }

  // ------------------------------------------------------------------ burst

  bool get _canBurst =>
      !_burstRunning &&
      _session.phase == SessionPhase.playing &&
      !_session.paused;

  void _startBurst() {
    if (!_canBurst) return;
    _registered = [];
    _rec.burstRefused = 0;
    _burstRunning = true;
    _generator.start(
      count: metrics.burstCharsPerSecond * metrics.burstSeconds,
      perSecond: metrics.burstCharsPerSecond,
      onDone: _finishBurst,
    );
    setState(() {});
  }

  /// One generated keystroke through the typing path of the session (the call
  /// the text field makes); registered when the typed text grew by that
  /// character.
  void _burstKey(int id) {
    final session = _session;
    if (session.typedText.runes.length >= _burstClearAt) {
      while (session.backspace()) {}
    }
    final character = charForId(id);
    final before = session.typedText.runes.length;
    try {
      session.type(character);
    } on StateError {
      _rec.burstRefused++;
      return;
    }
    final after = session.typedText;
    if (after.runes.length == before + 1 && after.endsWith(character)) {
      _registered.add(id);
    } else {
      _rec.burstRefused++;
    }
  }

  void _finishBurst() {
    final session = _session;
    while (session.backspace()) {}
    _rec
      ..burst = metrics.keystrokeIntegrity(_generator.sent, _registered)
      ..burstSent = _generator.sent.length
      ..burstDurationMs =
          (_generator.finishedAtMs ?? 0) - _generator.startedAtMs;
    _burstRunning = false;
    if (mounted) setState(() {});
  }

  // ----------------------------------------------------------------- report

  String _buildMode() => kReleaseMode
      ? 'release'
      : kProfileMode
      ? 'profile'
      : 'debug';

  String _makeJson() {
    final host = widget.host;
    final data = _rec.toJson(
      browser: host.browser(),
      userAgent: host.userAgent(),
      fixtureVideoId: widget.song.videoId,
      fixtureTitle: widget.song.title,
      uiLocale: Localizations.localeOf(context).languageCode,
      buildMode: _buildMode(),
    );
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  Future<void> _copy() async {
    final json = _makeJson();
    _jsonField.text = json;
    setState(() => _json = json);
    await Clipboard.setData(ClipboardData(text: json));
    if (mounted) setState(() => _message = 'Copied.');
  }

  String _counters() {
    final r = _rec;
    final burst = r.burst;
    final burstText = _burstRunning
        ? 'running ${_generator.sent.length}/${metrics.burstCharsPerSecond * metrics.burstSeconds}'
        : burst == null
        ? 'not run'
        : 'sent ${r.burstSent} lost ${burst.lost} dup ${burst.duplicated} '
              'order ${burst.outOfOrder}';
    return 'play ${r.playSeconds.toStringAsFixed(0)} s | '
        'keys ${r.keyLatencies.length}/${metrics.minLatencyKeystrokes} | '
        'FrameTiming frames ${r.frameSpans.length} '
        '(intervals ${r.frameIntervals.length}/${metrics.minFrameSamples}) | '
        'drift ${r.driftGame.length}/${metrics.minDriftSamples} | '
        'pause ${r.pauseMs.length} buffer ${r.bufferingMs.length} '
        'resume ${r.resumeMs.length} | seek ${r.seekMs.length} | '
        'hidden ${r.hiddenMs.length} | burst $burstText';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeFocus(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Temporary measurement build 5.12',
                  style: theme.textTheme.labelLarge,
                ),
                Text(_counters(), style: theme.textTheme.bodySmall),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: _canBurst ? _startBurst : null,
                      child: const Text('Run burst (15 chars/s, 10 s)'),
                    ),
                    TextButton(
                      onPressed: _copy,
                      child: const Text('Copy JSON'),
                    ),
                    Text(_message, style: theme.textTheme.bodySmall),
                  ],
                ),
              ],
            ),
          ),
          if (_json != null)
            SizedBox(
              height: 160,
              child: TextField(
                controller: _jsonField,
                readOnly: true,
                maxLines: null,
                expands: true,
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}
