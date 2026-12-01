/// The primary pointer of the browser (`(pointer: coarse)` media query).
///
/// Browser only (`package:web`); the app receives it through the
/// `PrimaryPointer` interface, so no test imports this file.
library;

import 'package:web/web.dart' as web;

import '../ui/device_notice.dart';

/// Reads the primary pointer from the browser each time it is asked.
class BrowserPrimaryPointer implements PrimaryPointer {
  @override
  bool get isCoarse => web.window.matchMedia('(pointer: coarse)').matches;
}
