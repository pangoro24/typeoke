/// Pure collector of the measurement build (temporary, task 5.12): the samples
/// of criteria 1.3 to 1.9 taken on the real game screen. Every time value is
/// passed in; the definitions and the JSON shape are those of the milestone 1
/// viability report (`viability/metrics.dart`).
library;

import 'dart:math' as math;

import '../game/player_clock.dart';
import '../viability/metrics.dart' as metrics;

/// One reaction measured against an event, kept raw for the report.
typedef MeasureEvent = ({String type, double atMs, double? valueMs});

/// What the screen looks like at one probe.
class ProbeInput {
  const ProbeInput({
    required this.nowMs,
    required this.reportedMs,
    required this.playerState,
    required this.gameMs,
    required this.gamePlaying,
    required this.gamePaused,
  });

  final double nowMs;

  /// Current time as the player reports it.
  final double reportedMs;
  final PlayerState playerState;

  /// The game playhead.
  final double gameMs;

  /// True when the session is in its playing phase.
  final bool gamePlaying;

  /// True when the session is paused or buffering.
  final bool gamePaused;
}

const double _quietAfterEventMs = 1500;
const double _pendingTimeoutMs = 3000;

/// Collects the samples and builds the report.
class MeasureRecorder {
  /// Key to next painted frame, hand-typed keystrokes (1.3).
  final List<double> keyLatencies = [];

  /// Cost of each rendered frame (build, raster) in milliseconds (1.5).
  final List<double> frameSpans = [];

  /// Interval between consecutive rendered frames (informational, 1.5).
  final List<double> frameIntervals = [];

  /// Game playhead and reported time at each change of the reported time (1.6).
  final List<double> driftGame = [];
  final List<double> driftReference = [];

  final List<double> pauseMs = [];
  final List<double> bufferingMs = [];
  final List<double> resumeMs = [];
  final List<double> seekMs = [];
  final List<double> hiddenMs = [];

  /// Every reaction with its time since the start, for filtering afterwards.
  final List<MeasureEvent> events = [];

  int seekUnresolved = 0;
  int pauseUnresolved = 0;
  int hiddenNotPaused = 0;

  metrics.KeystrokeIntegrity? burst;
  int burstSent = 0;
  double burstDurationMs = 0;
  int burstRefused = 0;

  /// Hand-typed keys that changed nothing and were never paired (informational).
  int keystrokesDiscarded = 0;

  /// Seconds the video played while the game was playing and the tab visible.
  double playSeconds = 0;

  bool tabHidden = false;

  double? _lastProbe;
  PlayerState? _lastState;
  double? _lastReported;
  double? _lastDistinctReported;
  double _quietUntil = 0;
  double _excludeStatesUntil = 0;
  double? _pendingSeekAt;
  ({PlayerState state, double at})? _pendingState;
  double? _hiddenAt;

  /// A hand-typed keystroke reached the next painted frame after [ms].
  void addKeyLatency(double ms) {
    if (tabHidden) return;
    keyLatencies.add(ms);
  }

  /// One rendered frame: [spanMs] of work, [intervalMs] since the previous one.
  void addFrame(double spanMs, double? intervalMs) {
    if (tabHidden) return;
    frameSpans.add(spanMs);
    if (intervalMs != null) frameIntervals.add(intervalMs);
  }

  /// The tab became hidden or visible.
  void onVisibility(double now, bool hidden, {required bool playingNow}) {
    tabHidden = hidden;
    if (hidden) {
      _hiddenAt = playingNow ? now : null;
    } else {
      if (_hiddenAt != null) hiddenNotPaused++;
      _hiddenAt = null;
      _quietUntil = now + _quietAfterEventMs;
      _excludeStatesUntil = now + _quietAfterEventMs;
      _lastProbe = null;
    }
  }

  /// The player reported a state change (the page did not call the player).
  void onPlayerState(double now, PlayerState state, ProbeInput input) {
    final previous = _lastState;
    _lastState = state;
    final excluded = now < _excludeStatesUntil;
    _quietUntil = now + _quietAfterEventMs;
    final hiddenAt = _hiddenAt;
    if (hiddenAt != null && state == PlayerState.paused) {
      final ms = now - hiddenAt;
      hiddenMs.add(ms);
      events.add((type: 'hidden', atMs: now, valueMs: ms));
      _hiddenAt = null;
      return;
    }
    if (!input.gamePlaying) return;
    final relevant = switch (state) {
      PlayerState.paused || PlayerState.buffering => true,
      PlayerState.playing =>
        previous == PlayerState.paused || previous == PlayerState.buffering,
      _ => false,
    };
    if (!relevant) return;
    if (excluded) {
      events.add((type: 'stateExcluded', atMs: now, valueMs: null));
      _pendingState = null;
      return;
    }
    final replaced = _pendingState;
    if (replaced != null) {
      pauseUnresolved++;
      events.add((type: 'stateUnresolved', atMs: replaced.at, valueMs: null));
    }
    _pendingState = (state: state, at: now);
    _resolveState(input);
  }

  bool _matches(PlayerState state, ProbeInput input) =>
      input.gamePaused == (state != PlayerState.playing);

  void _resolveState(ProbeInput input) {
    final pending = _pendingState;
    if (pending == null) return;
    final now = input.nowMs;
    if (_matches(pending.state, input)) {
      final ms = math.max(0.0, now - pending.at);
      final (list, name) = switch (pending.state) {
        PlayerState.paused => (pauseMs, 'pause'),
        PlayerState.buffering => (bufferingMs, 'buffering'),
        _ => (resumeMs, 'resume'),
      };
      list.add(ms);
      events.add((type: name, atMs: pending.at, valueMs: ms));
      _pendingState = null;
    } else if (now - pending.at > _pendingTimeoutMs) {
      pauseUnresolved++;
      events.add((type: 'stateUnresolved', atMs: pending.at, valueMs: null));
      _pendingState = null;
    }
  }

  /// Periodic reading of the player and of the game playhead: drift samples
  /// (1.6), seek detection and its reaction (1.8), pending state reactions (1.7).
  void onProbe(ProbeInput input) {
    final now = input.nowMs;
    final last = _lastProbe;
    final dt = last == null ? 0.0 : now - last;
    _lastProbe = now;
    _lastState ??= input.playerState;
    final reported = input.reportedMs;
    final previous = _lastReported;
    final steady =
        input.gamePlaying &&
        !input.gamePaused &&
        !tabHidden &&
        input.playerState == PlayerState.playing;
    if (steady && last != null) playSeconds += dt / 1000;
    if (previous != null && last != null && !tabHidden) {
      final expected =
          previous + (_lastProbeState == PlayerState.playing ? dt : 0);
      if ((reported - expected).abs() >= metrics.seekMinJumpMs &&
          _pendingSeekAt == null &&
          input.gamePlaying) {
        _pendingSeekAt = now;
        _quietUntil = now + _quietAfterEventMs;
        _excludeStatesUntil = now + _quietAfterEventMs;
      }
    }
    final seekAt = _pendingSeekAt;
    if (seekAt != null) {
      if ((input.gameMs - reported).abs() < metrics.seekMinJumpMs) {
        final ms = now - seekAt;
        seekMs.add(ms);
        events.add((type: 'seek', atMs: seekAt, valueMs: ms));
        _pendingSeekAt = null;
      } else if (now - seekAt > _pendingTimeoutMs) {
        seekUnresolved++;
        events.add((type: 'seekUnresolved', atMs: seekAt, valueMs: null));
        _pendingSeekAt = null;
      }
    }
    _resolveState(input);
    if (steady &&
        now >= _quietUntil &&
        _lastDistinctReported != null &&
        reported != _lastDistinctReported) {
      driftGame.add(input.gameMs);
      driftReference.add(reported);
    }
    if (reported != _lastDistinctReported) _lastDistinctReported = reported;
    _lastReported = reported;
    _lastProbeState = input.playerState;
  }

  PlayerState? _lastProbeState;

  double? _worst(List<double> values) =>
      values.isEmpty ? null : values.reduce(math.max);

  metrics.CriterionResult _reaction(String key, List<double> values) =>
      metrics.evaluateReaction(
        id: '1.7',
        key: key,
        reactionMs: _worst(values),
        limitMs: metrics.stateReactionLimitMs,
      );

  /// Results of criteria 1.3 to 1.9, same form as the viability report.
  List<metrics.CriterionResult> results() {
    final integrity = burst;
    return [
      metrics.evaluateKeyLatency(keyLatencies),
      integrity == null
          ? const metrics.CriterionResult(
              id: '1.4',
              outcome: metrics.Outcome.missing,
            )
          : metrics.evaluateBurst(
              integrity,
              sentCount: burstSent,
              durationMs: burstDurationMs,
            ),
      metrics.evaluateFrames(frameIntervals),
      metrics.evaluateDrift(driftGame, driftReference),
      metrics.mergeResults('1.7', [
        _reaction('pauseMs', pauseMs),
        _reaction('bufferingMs', bufferingMs),
        _reaction('resumeMs', resumeMs),
      ]),
      metrics.evaluateReaction(
        id: '1.8',
        key: 'seekMs',
        reactionMs: _worst(seekMs),
        limitMs: metrics.seekReactionLimitMs,
      ),
      metrics.evaluateReaction(
        id: '1.9',
        key: 'hiddenMs',
        reactionMs: _worst(hiddenMs),
        limitMs: metrics.hiddenTabLimitMs,
      ),
    ];
  }

  /// The JSON object to paste back: the metadata and the report.
  Map<String, Object?> toJson({
    required String browser,
    required String userAgent,
    required String fixtureVideoId,
    required String fixtureTitle,
    required String uiLocale,
    required String buildMode,
  }) {
    return {
      'task': '5.12',
      'build': {'mode': buildMode, 'measure': true},
      'fixture': {'videoId': fixtureVideoId, 'title': fixtureTitle},
      'uiLocale': uiLocale,
      'userAgent': userAgent,
      'playSeconds': double.parse(playSeconds.toStringAsFixed(1)),
      'report': {
        'browser': browser,
        'results': [for (final r in results()) r.toJson()],
      },
      'informational': {
        'keystrokesHandTyped': keyLatencies.length,
        'keystrokesDiscarded': keystrokesDiscarded,
        'frames': {
          'count': frameSpans.length,
          'intervalCount': frameIntervals.length,
          'spanMedianMs': metrics.median(frameSpans),
          'spanP95Ms': metrics.percentile(frameSpans, 95),
          'intervalAverageFps': metrics.averageFps(frameIntervals),
          'intervalSlowShare': metrics.slowFrameShare(frameIntervals),
          'intervalP95Ms': metrics.percentile(frameIntervals, 95),
        },
        'drift': {'samples': driftGame.length},
        'reactionsMs': {
          'pause': pauseMs,
          'buffering': bufferingMs,
          'resume': resumeMs,
          'seek': seekMs,
          'hidden': hiddenMs,
        },
        'unresolved': {
          'seek': seekUnresolved,
          'state': pauseUnresolved,
          'hiddenNotPaused': hiddenNotPaused,
        },
        'burst': burst == null
            ? null
            : {
                'sent': burstSent,
                'registered': burstSent - burst!.lost,
                'refused': burstRefused,
                'lost': burst!.lost,
                'duplicated': burst!.duplicated,
                'outOfOrder': burst!.outOfOrder,
                'unexpected': burst!.unexpected,
                'orderPreserved': burst!.outOfOrder == 0,
                'durationMs': burstDurationMs,
              },
        'events': [
          for (final e in events)
            {'type': e.type, 'atS': e.atMs / 1000, 'ms': e.valueMs},
        ],
      },
    };
  }
}
