/// The page visibility of the browser (`document.hidden`, `visibilitychange`).
///
/// Browser only (`package:web`); the game screen receives it through the
/// `PageVisibility` interface, so no test imports this file.
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../game/visibility.dart';

/// Reports `visibilitychange` events of the page document.
class BrowserPageVisibility implements PageVisibility {
  BrowserPageVisibility() {
    web.document.addEventListener(
      'visibilitychange',
      ((web.Event _) => _changes.add(web.document.hidden)).toJS,
    );
  }

  final StreamController<bool> _changes = StreamController<bool>.broadcast();

  @override
  bool get hidden => web.document.hidden;

  @override
  Stream<bool> get changes => _changes.stream;
}
