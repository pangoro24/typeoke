/// Whether the page is visible, behind an interface so the game logic and the
/// widget tests never touch the browser (requirement 14.4, A14).
///
/// The browser implementation lives in `player/browser_visibility.dart`
/// (`package:web`); tests use a fake.
library;

/// The visibility of the browser tab or window.
abstract interface class PageVisibility {
  /// True while the tab or window is hidden.
  bool get hidden;

  /// Every change: `true` when the page becomes hidden, `false` when it is
  /// shown again.
  Stream<bool> get changes;
}
