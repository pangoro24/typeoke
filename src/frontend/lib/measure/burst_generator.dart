/// Burst schedule of the measurement build (temporary, task 5.12): the same
/// schedule and id encoding as `viability/keystroke_generator.dart`, without its
/// DOM dispatch (that file imports `package:web`, which VM tests cannot load).
library;

import 'dart:async';

const int _baseCodePoint = 0x4E00;

/// The character that encodes keystroke [id] (same as the viability check).
String charForId(int id) => String.fromCharCode(_baseCodePoint + id);

/// Sends a fixed number of keystrokes at a fixed rate; late ones go together.
class BurstGenerator {
  BurstGenerator({required this.dispatch, required this.nowMs});

  final void Function(int id) dispatch;
  final double Function() nowMs;

  /// Ids sent so far, in order.
  final List<int> sent = [];
  double startedAtMs = 0;
  double? finishedAtMs;
  Timer? _timer;

  void start({
    required int count,
    required int perSecond,
    required void Function() onDone,
  }) {
    sent.clear();
    finishedAtMs = null;
    startedAtMs = nowMs();
    _timer = Timer.periodic(const Duration(milliseconds: 5), (timer) {
      final due = ((nowMs() - startedAtMs) / 1000 * perSecond).floor();
      while (sent.length < count && sent.length < due) {
        final id = sent.length;
        sent.add(id);
        dispatch(id);
      }
      if (sent.length == count) {
        timer.cancel();
        _timer = null;
        finishedAtMs = nowMs();
        onDone();
      }
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
