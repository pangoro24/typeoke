import 'dart:async';

import 'package:typeoke_frontend/game/visibility.dart';

/// A page visibility the test turns on and off.
class FakeVisibility implements PageVisibility {
  final StreamController<bool> _changes = StreamController<bool>.broadcast(
    sync: true,
  );
  bool _hidden = false;

  @override
  bool get hidden => _hidden;

  @override
  Stream<bool> get changes => _changes.stream;

  /// Hides or shows the page and tells the listeners.
  void setHidden(bool value) {
    _hidden = value;
    _changes.add(value);
  }
}
