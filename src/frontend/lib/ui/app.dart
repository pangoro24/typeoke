import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../app/app_session.dart';
import '../app/build_flags.dart';
import '../app/router.dart';
import '../auth/auth_controller.dart' show Clock;
import '../dev/simulated_server.dart';
import '../fixtures/fixture_loader.dart';
import '../game/app_settings.dart';
import '../game/recording_export.dart';
import '../game/server_session.dart';
import '../game/visibility.dart';
import '../l10n/app_localizations.dart';
import '../scoring/models.dart';
import 'account_screen.dart';
import 'api_error_text.dart';
import 'app_frame.dart';
import 'app_shell.dart';
import 'device_notice.dart';
import 'game_screen.dart';
import 'history_screen.dart';
import 'new_password_screen.dart';
import 'play_screen.dart';
import 'reset_password_screen.dart';
import 'sign_in_screen.dart';
import 'simulated_server_chip.dart';
import 'theme.dart';

/// Key of the page of the game of a resolved song.
const Key songPageKey = ValueKey<String>('screen-song');

/// Root of the application: theme (light or dark as the system asks), the two
/// languages, the addresses of the brief and the sign-in gate.
///
/// Signed out, only the sign-in screens exist; signed in, Play, History and
/// Account sit in the shell with the adaptive menu and the game opens on top of
/// Play. [fixtures] feeds the practice songs of a development build.
/// [nowMs] replaces the wall clock of the game (tests).
class TypeokeApp extends StatefulWidget {
  const TypeokeApp({
    required this.settings,
    required this.fixtures,
    required this.createPlayer,
    required this.visibility,
    required this.session,
    required this.api,
    this.clock = DateTime.now,
    this.toLocal,
    this.nowMs,
    this.recordingSaver,
    this.pointer = const FinePointer(),
    this.development = developmentBuild,
    this.simulatedServer,
    super.key,
  });

  final AppSettings settings;
  final Future<List<FixtureOutcome>> fixtures;
  final PlayerFactory createPlayer;
  final int Function()? nowMs;

  /// Page visibility handed to every game screen.
  final PageVisibility visibility;

  /// Saves the development export; null in a release build.
  final RecordingSaver? recordingSaver;

  /// The primary pointer, read for the device notice (A28).
  final PrimaryPointer pointer;

  /// Who is signed in.
  final AppSession session;

  /// The client of the Typeoke API, signed in as [session].
  final ApiClient api;

  /// The current time, for Play and Account (tests replace it).
  final Clock clock;

  /// Local time of a UTC time for Play and Account; the system zone when
  /// null (golden tests fix it).
  final DateTime Function(DateTime utc)? toLocal;

  /// True in a development build: the practice songs and their address exist.
  /// Defaults to the build flag; tests pass it to run both ways.
  final bool development;

  /// The simulated server of a development build; its chip and the
  /// "[Simulated] " tab title prefix show only when it is given. Null in a
  /// release build.
  final SimulatedServer? simulatedServer;

  @override
  State<TypeokeApp> createState() => _TypeokeAppState();
}

class _TypeokeAppState extends State<TypeokeApp> {
  late final AppNavigation _navigation;
  late final _AppRouterDelegate _delegate;
  late final AppRouteParser _parser;
  late final AppRouteInformationProvider _provider;

  @override
  void initState() {
    super.initState();
    _navigation = AppNavigation(session: widget.session);
    _parser = AppRouteParser(development: widget.development);
    _delegate = _AppRouterDelegate(app: widget, navigation: _navigation);
    _provider = AppRouteInformationProvider(
      initialRouteInformation: RouteInformation(
        uri: Uri.parse(
          WidgetsBinding.instance.platformDispatcher.defaultRouteName,
        ),
      ),
      shouldReplace: _navigation.takeReplaceFlag,
    );
    unawaited(widget.session.restore());
  }

  @override
  void dispose() {
    _delegate.dispose();
    _navigation.dispose();
    _provider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _delegate.app = widget;
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) => MaterialApp.router(
        onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
        debugShowCheckedModeBanner: false,
        theme: _withTransitions(AppTheme.light(), widget.settings),
        darkTheme: _withTransitions(AppTheme.dark(), widget.settings),
        themeMode: ThemeMode.system,
        locale: Locale(widget.settings.language.name),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: _localizationDelegates,
        routerDelegate: _delegate,
        routeInformationParser: _parser,
        routeInformationProvider: _provider,
      ),
    );
  }
}

final List<LocalizationsDelegate<Object?>> _localizationDelegates = [
  AppLocalizations.delegate,
  ...GlobalMaterialLocalizations.delegates,
];

/// The page change is instant when reduced motion is on (ui-brief "Motion").
ThemeData _withTransitions(ThemeData theme, AppSettings settings) =>
    theme.copyWith(
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          for (final platform in TargetPlatform.values)
            platform: _MotionAwareTransitions(settings),
        },
      ),
    );

/// The plain screen of a build whose configuration is missing or not valid: no
/// menu, no sign-in, and no request is ever made (task 7.1).
class ConfigurationErrorApp extends StatelessWidget {
  const ConfigurationErrorApp({required this.settings, super.key});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) => MaterialApp(
        onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: ThemeMode.system,
        locale: Locale(settings.language.name),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: _localizationDelegates,
        home: const _ConfigurationErrorScreen(),
      ),
    );
  }
}

class _ConfigurationErrorScreen extends StatelessWidget {
  const _ConfigurationErrorScreen();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    l10n.configurationErrorTitle,
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Semantics(
                  liveRegion: true,
                  child: Text(l10n.configurationErrorBody),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const ValueKey<String> _signInKey = ValueKey<String>('sign-in');
const ValueKey<String> _newPasswordKey = ValueKey<String>('new-password');
const ValueKey<String> _resetKey = ValueKey<String>('reset-password');
const ValueKey<String> _shellKey = ValueKey<String>('shell');
const ValueKey<String> _loadingKey = ValueKey<String>('loading');

/// Builds the pages of the current route and answers the browser.
class _AppRouterDelegate extends RouterDelegate<AppRoute>
    with ChangeNotifier, PopNavigatorRouterDelegateMixin<AppRoute> {
  _AppRouterDelegate({required this.app, required this.navigation}) {
    navigation.addListener(notifyListeners);
    app.session.addListener(notifyListeners);
  }

  /// The widget of the app, replaced on every rebuild of its state.
  TypeokeApp app;
  final AppNavigation navigation;

  @override
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  @override
  AppRoute get currentConfiguration => navigation.current;

  @override
  Future<void> setNewRoutePath(AppRoute configuration) {
    navigation.received(configuration);
    return SynchronousFuture<void>(null);
  }

  @override
  Future<bool> popRoute() async {
    if (await super.popRoute()) return true;
    // The system Back button of History and Account goes to Play.
    final kind = navigation.current.kind;
    if (kind == RouteKind.history || kind == RouteKind.account) {
      navigation.navigate(AppRoute.play);
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    navigation.removeListener(notifyListeners);
    app.session.removeListener(notifyListeners);
    super.dispose();
  }

  void _onRemoved(Page<Object?> page) {
    // A page the player closed (Back, or the browser Back button).
    if (page.key == _newPasswordKey || page.key == _resetKey) {
      navigation.navigate(AppRoute.signIn);
    } else if (page.key != _shellKey && page.key != _signInKey) {
      navigation.navigate(AppRoute.play);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: navigatorKey,
      pages: _pages(navigation.current),
      onDidRemovePage: _onRemoved,
    );
  }

  List<Page<void>> _pages(AppRoute route) {
    if (app.session.status == SessionStatus.restoring) {
      return [_page(_loadingKey, const _LoadingScreen())];
    }
    return switch (route.kind) {
      RouteKind.signIn => [_signIn()],
      RouteKind.newPassword => [
        _signIn(),
        _page(
          _newPasswordKey,
          _signedOut(
            RouteKind.newPassword,
            NewPasswordScreen(
              session: app.session,
              settings: app.settings,
              onBack: () => navigation.navigate(AppRoute.signIn),
            ),
          ),
        ),
      ],
      RouteKind.resetPassword => [
        _signIn(),
        _page(
          _resetKey,
          _signedOut(
            RouteKind.resetPassword,
            ResetPasswordScreen(
              session: app.session,
              settings: app.settings,
              onBackToSignIn: () => navigation.navigate(AppRoute.signIn),
              onDone: () => navigation.navigate(AppRoute.signIn),
            ),
          ),
        ),
      ],
      RouteKind.play ||
      RouteKind.history ||
      RouteKind.account => [_shell(route)],
      RouteKind.game => [
        _shell(AppRoute.play, top: false),
        _page(
          ValueKey<String>(route.location),
          _Titled(
            name: (l10n) => l10n.navPlay,
            top: true,
            simulated: app.simulatedServer != null,
            child: _ServerGame(
              key: songPageKey,
              videoId: route.argument!,
              app: app,
              leaveGuard: navigation.leaveGuard,
              onBack: () => navigation.navigate(AppRoute.play),
            ),
          ),
        ),
      ],
      RouteKind.practice => [
        _shell(AppRoute.play, top: false),
        _page(
          ValueKey<String>(route.location),
          _PracticeGame(
            fixtureId: route.argument!,
            app: app,
            onMissing: () => navigation.navigate(AppRoute.play),
          ),
        ),
      ],
      RouteKind.unknown => [_page(_loadingKey, const _LoadingScreen())],
    };
  }

  Page<void> _page(LocalKey key, Widget child) =>
      MaterialPage<void>(key: key, child: child);

  Page<void> _signIn() => _page(
    _signInKey,
    _signedOut(
      RouteKind.signIn,
      SignInScreen(
        session: app.session,
        settings: app.settings,
        exampleEmail: app.simulatedServer?.exampleEmail,
        onForgotPassword: () => navigation.navigate(AppRoute.resetPassword),
      ),
    ),
  );

  Widget _signedOut(RouteKind kind, Widget screen) => Builder(
    builder: (context) {
      final l10n = AppLocalizations.of(context);
      return _Titled(
        top: navigation.current.kind == kind,
        name: (l10n) => switch (kind) {
          RouteKind.newPassword => l10n.newPasswordTitle,
          RouteKind.resetPassword => l10n.resetTitle,
          _ => l10n.signInTitle,
        },
        simulated: app.simulatedServer != null,
        child: AppFrame(
          title: l10n.appTitle,
          settings: app.settings,
          pointer: app.pointer,
          simulatedServer: app.simulatedServer,
          child: screen,
        ),
      );
    },
  );

  Page<void> _shell(AppRoute route, {bool top = true}) {
    final destination = switch (route.kind) {
      RouteKind.history => Destination.history,
      RouteKind.account => Destination.account,
      _ => Destination.play,
    };
    return _page(
      _shellKey,
      _Titled(
        top: top,
        name: (l10n) => switch (destination) {
          Destination.play => l10n.navPlay,
          Destination.history => l10n.navHistory,
          Destination.account => l10n.navAccount,
        },
        simulated: app.simulatedServer != null,
        child: AppShell(
          destination: destination,
          onSelect: (next) => navigation.navigate(switch (next) {
            Destination.play => AppRoute.play,
            Destination.history => AppRoute.history,
            Destination.account => AppRoute.account,
          }),
          settings: app.settings,
          pointer: app.pointer,
          simulatedServer: app.simulatedServer,
          builder: (context, shown) => switch (shown) {
            Destination.play => PlayScreen(
              api: app.api,
              session: app.session,
              settings: app.settings,
              clock: app.clock,
              fixtures: app.fixtures,
              development: app.development,
              invalidLink: route.invalidLink,
              active: top && shown == destination,
              toLocal: app.toLocal,
              autofocusField: !app.pointer.isCoarse,
              onOpenSong: (videoId) =>
                  navigation.navigate(AppRoute.game(videoId)),
              onOpenPractice: (id) =>
                  navigation.navigate(AppRoute.practice(id)),
            ),
            Destination.history => HistoryScreen(
              api: app.api,
              session: app.session,
              settings: app.settings,
              active: shown == destination,
              toLocal: app.toLocal,
              onGoToPlay: () => navigation.navigate(AppRoute.play),
            ),
            Destination.account => AccountScreen(
              api: app.api,
              session: app.session,
              settings: app.settings,
              clock: app.clock,
              active: shown == destination,
              toLocal: app.toLocal,
              autofocusField: !app.pointer.isCoarse,
            ),
          },
        ),
      ),
    );
  }
}

/// Sets the browser tab title: "{name} - Typeoke", with the "[Simulated] "
/// prefix when the simulated server is in use.
class _Titled extends StatefulWidget {
  const _Titled({
    required this.name,
    required this.simulated,
    required this.top,
    required this.child,
  });

  final String Function(AppLocalizations l10n) name;
  final bool simulated;

  /// True while this page is the one in view. A page that becomes the top again
  /// (the page above it was closed) sets its title again, since its own title
  /// did not change.
  final bool top;
  final Widget child;

  @override
  State<_Titled> createState() => _TitledState();
}

class _TitledState extends State<_Titled> {
  String _title(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final prefix = developmentTexts && widget.simulated
        ? l10n.simulatedTitlePrefix
        : '';
    return '$prefix${l10n.pageTitle(widget.name(l10n))}';
  }

  @override
  void didUpdateWidget(_Titled oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.top && !oldWidget.top) {
      final color = Theme.of(context).colorScheme.primary;
      unawaited(
        SystemChrome.setApplicationSwitcherDescription(
          ApplicationSwitcherDescription(
            label: _title(context),
            primaryColor: color.toARGB32(),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Title(
    title: _title(context),
    color: Theme.of(context).colorScheme.primary,
    child: widget.child,
  );
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Semantics(
          liveRegion: true,
          child: Text(AppLocalizations.of(context).loading),
        ),
      ),
    );
  }
}

/// The game with a practice song (development builds only): finds the song of
/// the address among the fixtures; an unknown id goes back to Play.
class _PracticeGame extends StatelessWidget {
  const _PracticeGame({
    required this.fixtureId,
    required this.app,
    required this.onMissing,
  });

  final String fixtureId;
  final TypeokeApp app;
  final VoidCallback onMissing;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<FixtureOutcome>>(
      future: app.fixtures,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _LoadingScreen();
        }
        final song = _find(snapshot.data ?? const []);
        if (song == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => onMissing());
          return const _LoadingScreen();
        }
        final server = app.simulatedServer;
        final l10n = AppLocalizations.of(context);
        final prefix = developmentTexts && server != null
            ? l10n.simulatedTitlePrefix
            : '';
        return GameScreen(
          song: song,
          settings: app.settings,
          createPlayer: app.createPlayer,
          nowMs: app.nowMs,
          visibility: app.visibility,
          recordingSaver: app.recordingSaver,
          pointer: app.pointer,
          titlePrefix: prefix,
          restoreTitle: '$prefix${l10n.pageTitle(l10n.navPlay)}',
          headerTrailing: server == null
              ? null
              : SimulatedServerChip(server: server),
        );
      },
    );
  }

  Song? _find(List<FixtureOutcome> outcomes) {
    for (final outcome in outcomes) {
      if (outcome is FixtureSong &&
          practiceIdOf(outcome.assetPath) == fixtureId) {
        return outcome.song;
      }
    }
    return null;
  }
}

/// The game of the resolved song of an address: checks the song, then shows
/// the game in the ready state. A song that cannot be opened says why.
class _ServerGame extends StatefulWidget {
  const _ServerGame({
    required this.videoId,
    required this.app,
    required this.leaveGuard,
    required this.onBack,
    super.key,
  });

  final String videoId;
  final TypeokeApp app;
  final LeaveGuard leaveGuard;
  final VoidCallback onBack;

  @override
  State<_ServerGame> createState() => _ServerGameState();
}

class _ServerGameState extends State<_ServerGame> {
  late final ServerSession _server;
  Song? _song;

  @override
  void initState() {
    super.initState();
    _server = ServerSession(
      api: widget.app.api,
      session: widget.app.session,
      clock: widget.app.clock,
      videoId: widget.videoId,
      toLocal: widget.app.toLocal ?? (utc) => utc.toLocal(),
    );
    _server.addListener(_onServer);
    unawaited(_server.open());
  }

  /// Rebuilds only while there is no game yet; the game listens on its own.
  void _onServer() {
    if (_song == null) setState(() {});
  }

  @override
  void dispose() {
    _server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final found = _server.song;
    if (found != null) {
      _song ??= Song(
        title: found.title,
        language: found.language,
        durationS: found.durationSeconds,
        videoId: found.videoId,
        timeline: const Timeline([]),
      );
    }
    final song = _song;
    if (song == null) {
      final problem = _server.songProblem;
      return problem == null
          ? const _LoadingScreen()
          : _SongProblem(
              text: apiErrorText(
                AppLocalizations.of(context),
                problem,
                account: _server.account,
                resetsAt: _server.resetsAt,
              ),
              onBack: widget.onBack,
            );
    }
    final app = widget.app;
    final server = app.simulatedServer;
    final l10n = AppLocalizations.of(context);
    final prefix = developmentTexts && server != null
        ? l10n.simulatedTitlePrefix
        : '';
    return GameScreen(
      song: song,
      server: _server,
      leaveGuard: widget.leaveGuard,
      settings: app.settings,
      createPlayer: app.createPlayer,
      nowMs: app.nowMs,
      visibility: app.visibility,
      recordingSaver: app.recordingSaver,
      pointer: app.pointer,
      titlePrefix: prefix,
      restoreTitle: '$prefix${l10n.pageTitle(l10n.navPlay)}',
      headerTrailing: server == null
          ? null
          : SimulatedServerChip(server: server),
    );
  }
}

class _SongProblem extends StatelessWidget {
  const _SongProblem({required this.text, required this.onBack});

  final String text;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(liveRegion: true, child: Text(text)),
                const SizedBox(height: AppSpacing.md),
                FocusRing(
                  child: FilledButton.icon(
                    autofocus: true,
                    onPressed: onBack,
                    icon: const Icon(Icons.arrow_back),
                    label: Text(AppLocalizations.of(context).backToSongs),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The default page transition, or none when reduced motion is on.
class _MotionAwareTransitions extends PageTransitionsBuilder {
  const _MotionAwareTransitions(this.settings);

  final AppSettings settings;

  static const PageTransitionsBuilder _standard = ZoomPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reducedMotion(context, settings)) return child;
    return _standard.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}
