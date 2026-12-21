/// Addresses, the sign-in gate and browser history of the app (ui-brief
/// "Routes, back and web addresses", requirements 14.1, 14.3).
///
/// Flutter's own `Router` is used with the default hash addresses
/// (`/#/play`); no routing package. [AppRouteParser] turns an address into an
/// [AppRoute], [AppNavigation] decides which route is shown for the current
/// session (the gate), and [AppRouteInformationProvider] tells the browser
/// whether a change adds a history entry or replaces the current one.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'app_session.dart';

/// The kind of screen an address leads to.
enum RouteKind {
  signIn,
  newPassword,
  resetPassword,
  play,
  game,
  practice,
  history,
  account,

  /// An address that is not in the table.
  unknown,
}

final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');
final RegExp _fixtureIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// One address of the app.
@immutable
final class AppRoute {
  const AppRoute._(this.kind, [this.argument, this.invalidLink = false]);

  static const AppRoute signIn = AppRoute._(RouteKind.signIn);
  static const AppRoute newPassword = AppRoute._(RouteKind.newPassword);
  static const AppRoute resetPassword = AppRoute._(RouteKind.resetPassword);
  static const AppRoute play = AppRoute._(RouteKind.play);
  static const AppRoute history = AppRoute._(RouteKind.history);
  static const AppRoute account = AppRoute._(RouteKind.account);
  static const AppRoute unknown = AppRoute._(RouteKind.unknown);

  /// Play, carrying the fact that the address asked for a song with an invalid
  /// video id: the screen shows the INVALID_URL message and no request is made.
  static const AppRoute playWithInvalidLink = AppRoute._(
    RouteKind.play,
    null,
    true,
  );

  /// The game of the song [videoId] (11 characters of `[A-Za-z0-9_-]`).
  factory AppRoute.game(String videoId) => _videoIdPattern.hasMatch(videoId)
      ? AppRoute._(RouteKind.game, videoId)
      : playWithInvalidLink;

  /// The game with the practice song [fixtureId] (development builds only).
  factory AppRoute.practice(String fixtureId) =>
      _fixtureIdPattern.hasMatch(fixtureId)
      ? AppRoute._(RouteKind.practice, fixtureId)
      : unknown;

  final RouteKind kind;

  /// The video id of a game or the fixture id of a practice game.
  final String? argument;

  /// See [playWithInvalidLink].
  final bool invalidLink;

  /// True for the screens a signed-out player may see.
  bool get isAuthScreen =>
      kind == RouteKind.signIn ||
      kind == RouteKind.newPassword ||
      kind == RouteKind.resetPassword;

  /// True for the screens that need a signed-in player; the player returns to
  /// them after signing in.
  bool get requiresSignIn =>
      kind == RouteKind.play ||
      kind == RouteKind.game ||
      kind == RouteKind.practice ||
      kind == RouteKind.history ||
      kind == RouteKind.account;

  /// The address, without the hash.
  String get location => switch (kind) {
    RouteKind.signIn => '/sign-in',
    RouteKind.newPassword => '/sign-in/new-password',
    RouteKind.resetPassword => '/reset-password',
    RouteKind.play => '/play',
    RouteKind.game => '/play/song/$argument',
    RouteKind.practice => '/play/practice/$argument',
    RouteKind.history => '/history',
    RouteKind.account => '/account',
    RouteKind.unknown => '/',
  };

  @override
  bool operator ==(Object other) =>
      other is AppRoute &&
      other.kind == kind &&
      other.argument == argument &&
      other.invalidLink == invalidLink;

  @override
  int get hashCode => Object.hash(kind, argument, invalidLink);

  @override
  String toString() => 'AppRoute($location)';
}

/// The id of a practice song in its address: the file name without folder or
/// extension.
String practiceIdOf(String assetPath) {
  final file = assetPath.split('/').last;
  final dot = file.lastIndexOf('.');
  return dot > 0 ? file.substring(0, dot) : file;
}

/// Reads and writes the addresses of the table.
class AppRouteParser extends RouteInformationParser<AppRoute> {
  /// [development] says whether the practice address exists; it is false in a
  /// release build, where that address is "anything else".
  const AppRouteParser({required this.development});

  final bool development;

  @override
  Future<AppRoute> parseRouteInformation(RouteInformation routeInformation) =>
      SynchronousFuture(parse(routeInformation.uri));

  /// The route of [uri]; an address that is not in the table is
  /// [AppRoute.unknown].
  AppRoute parse(Uri uri) {
    final parts = [...uri.pathSegments];
    while (parts.isNotEmpty && parts.last.isEmpty) {
      parts.removeLast();
    }
    return switch (parts) {
      ['sign-in'] => AppRoute.signIn,
      ['sign-in', 'new-password'] => AppRoute.newPassword,
      ['reset-password'] => AppRoute.resetPassword,
      ['play'] => AppRoute.play,
      ['play', 'song', final id] => AppRoute.game(id),
      ['play', 'practice', final id] when development => AppRoute.practice(id),
      ['history'] => AppRoute.history,
      ['account'] => AppRoute.account,
      _ => AppRoute.unknown,
    };
  }

  @override
  RouteInformation? restoreRouteInformation(AppRoute configuration) =>
      RouteInformation(uri: Uri(path: configuration.location));
}

/// Lets the screen in view hold back an address change the browser asks for,
/// such as its Back button.
class LeaveGuard {
  /// Asked before the shown route changes; true keeps it.
  bool Function()? holds;
}

/// Decides which route is shown for the session and remembers where to go
/// after sign-in.
///
/// Signed out, every screen but the three sign-in ones becomes Sign in, and the
/// player returns to the one they asked for after signing in. Signed in, the
/// sign-in screens and unknown addresses become Play. While a reloaded tab
/// checks its refresh token ([SessionStatus.restoring]) the requested route is
/// held and the shell shows no content.
class AppNavigation extends ChangeNotifier {
  AppNavigation({required this.session, AppRoute initial = AppRoute.play})
    : _requested = initial {
    _wasSignedIn = session.signedIn;
    _current = _compute();
    session.addListener(_onSession);
  }

  /// The session the gate follows.
  final AppSession session;

  /// Set by the screen that must confirm before it is left. A sign-out or an
  /// expired session is not held.
  final LeaveGuard leaveGuard = LeaveGuard();

  AppRoute _requested;
  AppRoute? _returnTo;
  late AppRoute _current;
  late bool _wasSignedIn;
  bool _replaceNextReport = false;

  /// The route to show.
  AppRoute get current => _current;

  /// True once after a change the player did not make (a redirect, or a
  /// sign-in or sign-out): the browser then replaces its history entry instead
  /// of adding one, so Back never returns to an address that redirects.
  bool takeReplaceFlag() {
    final value = _replaceNextReport;
    _replaceNextReport = false;
    return value;
  }

  /// An address arrived from the browser (first load, Back, Forward).
  void received(AppRoute route) => _request(route);

  /// The player went to [route] inside the app.
  void navigate(AppRoute route) => _request(route);

  void _request(AppRoute route) {
    if (route != _current && (leaveGuard.holds?.call() ?? false)) {
      // The listeners report the unchanged route, so the browser gets its
      // address back.
      notifyListeners();
      return;
    }
    _requested = route;
    if (route.kind != RouteKind.newPassword) {
      // Going anywhere else discards the temporary-password step (it lives in
      // memory only).
      session.discardNewPasswordStep();
    }
    _resolve();
  }

  void _onSession() {
    final signedIn = session.signedIn;
    if (_wasSignedIn && session.status == SessionStatus.signedOut) {
      // A sign-in over another screen can end asking for a password reset.
      _requested = session.resetPending
          ? AppRoute.resetPassword
          : AppRoute.signIn;
      _returnTo = null;
    }
    _wasSignedIn = signedIn;
    if (session.status == SessionStatus.signedOut) {
      if (session.newPasswordPending && _current.kind == RouteKind.signIn) {
        _requested = AppRoute.newPassword;
      } else if (!session.newPasswordPending &&
          _current.kind == RouteKind.newPassword) {
        _requested = AppRoute.signIn;
      }
    }
    _replaceNextReport = true;
    _resolve();
  }

  void _resolve() {
    final next = _compute();
    if (next == _current) return;
    _current = next;
    notifyListeners();
  }

  /// The route to show for the request and the session; also keeps the
  /// request and the return address up to date.
  AppRoute _compute() {
    final asked = _requested;
    final AppRoute next;
    switch (session.status) {
      case SessionStatus.restoring:
        next = asked;
      case SessionStatus.signedIn:
        _requested = asked.isAuthScreen || asked.kind == RouteKind.unknown
            ? (_returnTo ?? AppRoute.play)
            : asked;
        _returnTo = null;
        next = _requested;
      case SessionStatus.signedOut:
        if (asked.requiresSignIn) _returnTo = asked;
        next = switch (asked.kind) {
          RouteKind.signIn || RouteKind.resetPassword => asked,
          RouteKind.newPassword =>
            session.newPasswordPending ? asked : AppRoute.signIn,
          _ => AppRoute.signIn,
        };
    }
    if (next != asked) _replaceNextReport = true;
    return next;
  }

  @override
  void dispose() {
    session.removeListener(_onSession);
    super.dispose();
  }
}

/// A route information provider that replaces the browser history entry when
/// [AppNavigation.takeReplaceFlag] says the change was a redirect, and adds an
/// entry for every change the player made.
class AppRouteInformationProvider extends PlatformRouteInformationProvider {
  AppRouteInformationProvider({
    required super.initialRouteInformation,
    required this.shouldReplace,
  });

  /// Asked for every report; true replaces the current history entry.
  final bool Function() shouldReplace;

  @override
  void routerReportsNewRouteInformation(
    RouteInformation routeInformation, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    super.routerReportsNewRouteInformation(
      routeInformation,
      type: shouldReplace() ? RouteInformationReportingType.neglect : type,
    );
  }
}
