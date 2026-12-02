/// Browser implementation of [MeasureHost] (temporary, task 5.12).
library;

import '../viability/iframe_player.dart' as page;
import 'measure_host.dart';

/// Reads the clock and the user agent from the page.
class BrowserMeasureHost implements MeasureHost {
  @override
  double nowMs() => page.nowMs();

  @override
  String userAgent() => page.userAgent();

  @override
  String browser() => page.browserName();
}
