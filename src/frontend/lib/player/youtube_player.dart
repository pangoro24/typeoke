/// The only file that talks to the YouTube IFrame Player API.
///
/// Browser only (`package:web`, `dart:js_interop`). It loads the official player
/// script from the YouTube origin, shows the player as a platform view and
/// forwards the documented API: `new YT.Player`, `getCurrentTime`, `playVideo`,
/// `pauseVideo`, `cueVideoById`, `getPlaybackRate`, `setPlaybackRate`, `destroy`
/// and the `onReady`,
/// `onStateChange` and `onError` events. It never touches audio or video data
/// and never hides the controls.
/// It holds no game logic: the mappings are in `game/player_clock.dart`, the
/// readiness, timeout and disposal rules in `game/player_load_gate.dart`, and the
/// file is excluded from the coverage figure (`lib/player/*`).
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../game/player_clock.dart';
import '../game/player_load_gate.dart';

const String _apiScriptUrl = 'https://www.youtube.com/iframe_api';

@JS('YT.Player')
extension type _YtPlayer._(JSObject _) implements JSObject {
  external _YtPlayer(web.Element element, JSObject options);
  external double getCurrentTime();
  external void pauseVideo();
  external void playVideo();
  external void cueVideoById(String videoId);
  external double getPlaybackRate();
  external void setPlaybackRate(double rate);
  external void destroy();
}

Completer<void>? _apiLoad;

bool _apiPresent() {
  final yt = web.window.getProperty<JSAny?>('YT'.toJS);
  return yt != null && !yt.isUndefinedOrNull && (yt as JSObject).has('Player');
}

Future<void> _loadApi() {
  if (_apiPresent()) return Future<void>.value();
  final existing = _apiLoad;
  if (existing != null) return existing.future;
  final completer = Completer<void>();
  _apiLoad = completer;
  final previous = web.window.getProperty<JSAny?>(
    'onYouTubeIframeAPIReady'.toJS,
  );
  web.window.setProperty(
    'onYouTubeIframeAPIReady'.toJS,
    (() {
      if (previous != null && previous.typeofEquals('function')) {
        (previous as JSFunction).callAsFunction();
      }
      completer.complete();
    }).toJS,
  );
  final script = web.HTMLScriptElement()
    ..src = _apiScriptUrl
    ..async = true;
  script.addEventListener(
    'error',
    ((web.Event _) {
      _apiLoad = null;
      script.remove();
      completer.completeError(StateError('script'));
    }).toJS,
  );
  web.document.head!.append(script);
  return completer.future;
}

/// The official YouTube player of one video, as a [PlayerClock].
class YoutubePlayer implements PlayerClock {
  /// Creates the player of [videoId] (already format-checked by the loader).
  /// The load timeout of A29 starts now.
  YoutubePlayer(this.videoId) {
    // The embed host must stay inside the frame-src of web/index.html (task 5.11).
    _iframe = web.HTMLIFrameElement()
      ..src =
          'https://www.youtube.com/embed/$videoId?enablejsapi=1&playsinline=1'
          '&origin=${Uri.encodeComponent(web.window.location.origin)}'
      ..allow = 'autoplay; encrypted-media; picture-in-picture; fullscreen'
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%';
    _viewType = 'typeoke-youtube-${_nextView++}';
    ui_web.platformViewRegistry.registerViewFactory(
      _viewType,
      (int _) => _iframe,
    );
    _gate = PlayerLoadGate(
      readTime: () => ((_player?.getCurrentTime() ?? 0) * 1000).round(),
      playCall: () => _player?.playVideo(),
      pauseCall: () => _player?.pauseVideo(),
      cueCall: () => _player?.cueVideoById(videoId),
      destroyCall: () => _player?.destroy(),
      readRate: () => ((_player?.getPlaybackRate() ?? 1) * 100).round(),
      rateCall: (pct) => _player?.setPlaybackRate(pct / 100),
    );
  }

  static int _nextView = 0;

  /// The video shown by this player.
  final String videoId;

  late final web.HTMLIFrameElement _iframe;
  late final String _viewType;
  late final PlayerLoadGate _gate;
  _YtPlayer? _player;

  /// The platform view; the player script is attached once it is in the page.
  Widget buildView() => HtmlElementView(
    viewType: _viewType,
    onPlatformViewCreated: (_) => WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_attach()),
    ),
  );

  Future<void> _attach() async {
    try {
      await _loadApi();
    } on StateError {
      _gate.reportNotLoaded();
      return;
    }
    if (_gate.disposed) return;
    final events = JSObject()
      ..setProperty('onReady'.toJS, ((JSAny? _) => _gate.reportReady()).toJS)
      ..setProperty(
        'onStateChange'.toJS,
        ((JSObject e) => _gate.reportState(_code(e))).toJS,
      )
      ..setProperty(
        'onError'.toJS,
        ((JSObject e) => _gate.reportError(_code(e))).toJS,
      );
    _player = _YtPlayer(
      _iframe,
      JSObject()..setProperty('events'.toJS, events),
    );
  }

  int _code(JSObject event) =>
      event.getProperty<JSNumber>('data'.toJS).toDartInt;

  @override
  int get currentTimeMs => _gate.currentTimeMs;

  @override
  PlayerState get state => _gate.state;

  @override
  Stream<PlayerState> get states => _gate.states;

  @override
  Stream<PlayerErrorReason> get errors => _gate.errors;

  @override
  Future<void> get whenReady => _gate.whenReady;

  @override
  int get playbackRatePct => _gate.playbackRatePct;

  @override
  void setPlaybackRate(int pct) => _gate.setPlaybackRate(pct);

  @override
  void play() => _gate.play();

  @override
  void pause() => _gate.pause();

  @override
  void cue() => _gate.cue();

  @override
  void dispose() => _gate.dispose();
}
