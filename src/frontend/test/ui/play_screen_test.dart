import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/ui/app.dart';
import 'package:typeoke_frontend/ui/play_screen.dart';

import '../support/account_support.dart';
import '../support/play_support.dart';

const _link = 'https://youtu.be/abcdefghijk';
const _resolvePath = '/v1/songs/resolve';

Future<AccountRig> _open(
  WidgetTester tester, {
  void Function(AccountRig rig)? configure,
  AppSettings? settings,
  bool development = false,
  DateTime Function()? clock,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final rig = await AccountRig.create();
  configure?.call(rig);
  await tester.pumpWidget(
    playApp(rig, settings: settings, development: development, clock: clock),
  );
  await tester.pumpAndSettle();
  return rig;
}

Future<void> _check(WidgetTester tester, [String link = _link]) async {
  await tester.enterText(find.byType(TextField), link);
  await tester.tap(find.text('Check song'));
  await tester.pumpAndSettle();
}

ButtonStyleButton _button(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );

/// Holds the next answers back and lets the screen show the waiting state. The
/// spinner never settles, so a fixed number of frames is pumped.
Completer<void> _hold(AccountRig rig) {
  final gate = Completer<void>();
  rig.gate = gate.future;
  return gate;
}

void main() {
  testWidgets('shows the field with the focus, the new songs left and the '
      'empty recent songs, with no practice songs in a release build', (
    tester,
  ) async {
    await _open(tester);
    expect(find.text('YouTube link'), findsOneWidget);
    expect(find.text('New songs left today: 7 of 10'), findsOneWidget);
    expect(find.text('Songs you play appear here.'), findsOneWidget);
    expect(find.text('Practice songs'), findsNothing);
    expect(find.text('Typing Practice Walk'), findsNothing);
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets('a development build lists the practice songs', (tester) async {
    await _open(tester, development: true);
    expect(find.text('Practice songs'), findsOneWidget);
    expect(find.text('Typing Practice Walk'), findsOneWidget);
  });

  testWidgets('a ready song shows its card and plays left, and Check song '
      'becomes the secondary button', (tester) async {
    await _open(tester);
    await _check(tester);
    expect(find.text('A song'), findsOneWidget);
    expect(find.text('An artist'), findsOneWidget);
    expect(find.text('3:20  English'), findsOneWidget);
    expect(find.text('Plays left today: 2 of 3'), findsOneWidget);
    expect(find.text('A play counts when you press Start.'), findsOneWidget);
    expect(_button(tester, 'Play this song').enabled, isTrue);
    // A tonal button is a FilledButton with another color.
    final primary = Theme.of(tester.element(find.byKey(PlayScreen.screenKey)))
        .colorScheme
        .primary;
    Color? fill(String label) => tester
        .widget<Material>(
          find
              .ancestor(of: find.text(label), matching: find.byType(Material))
              .first,
        )
        .color;
    expect(fill('Play this song'), primary);
    expect(fill('Check song'), isNot(primary));
  });

  testWidgets('Play this song opens the game of the song', (tester) async {
    await _open(tester);
    await _check(tester);
    await tester.tap(find.text('Play this song'));
    await tester.pumpAndSettle();
    expect(find.byKey(songPageKey), findsOneWidget);
  });

  testWidgets('Enter checks the link and keeps the focus', (tester) async {
    final rig = await _open(tester);
    await tester.enterText(find.byType(TextField), _link);
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(rig.callsTo('POST', _resolvePath), hasLength(1));
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets('a link outside the allow-list is refused without a request', (
    tester,
  ) async {
    final rig = await _open(tester);
    await _check(tester, 'https://example.com/video');
    expect(
      find.textContaining('This is not a YouTube video link.'),
      findsOneWidget,
    );
    expect(rig.callsTo('POST', _resolvePath), isEmpty);
  });

  testWidgets('while checking, the button waits and a line says so', (
    tester,
  ) async {
    final rig = await _open(tester);
    final gate = _hold(rig);
    await tester.enterText(find.byType(TextField), _link);
    await tester.tap(find.text('Check song'));
    await tester.pump();
    expect(find.text('Checking…'), findsOneWidget);
    expect(
      find.text('Checking the song… A new song can take up to 15 seconds.'),
      findsOneWidget,
    );
    expect(_button(tester, 'Checking…').enabled, isFalse);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Play this song'), findsOneWidget);
    expect(rig.callsTo('POST', _resolvePath), hasLength(1));
  });

  testWidgets('editing the link hides the old answer', (tester) async {
    await _open(tester);
    await _check(tester);
    await tester.enterText(find.byType(TextField), '${_link}x');
    await tester.pump();
    expect(find.text('Play this song'), findsNothing);
  });

  testWidgets('with no plays left the button is disabled and the card says '
      'when to play again', (tester) async {
    await _open(
      tester,
      configure: (rig) =>
          rig.account = () => jsonReply(accountBody(used: 3, allowance: 3)),
    );
    await _check(tester);
    expect(_button(tester, 'Play this song').enabled, isFalse);
    expect(find.text('Plays left today: 0 of 3'), findsOneWidget);
    expect(
      find.text(
        'You used all 3 plays of your Free plan today. '
        'You can play again at ${DateFormat.jm('en').format(nextReset)}.',
      ),
      findsOneWidget,
    );
    expect(find.text('A play counts when you press Start.'), findsNothing);
  });

  testWidgets('the screen redraws when the reset time passes', (tester) async {
    var now = nextReset.subtract(const Duration(minutes: 1));
    final rig = await _open(
      tester,
      clock: () => now,
      configure: (rig) =>
          rig.account = () => jsonReply(accountBody(used: 3, allowance: 3)),
    );
    await _check(tester);
    expect(_button(tester, 'Play this song').enabled, isFalse);
    final before = rig.callsTo('GET', '/v1/me').length;
    now = nextReset.add(const Duration(seconds: 1));
    await tester.pump(const Duration(minutes: 1, seconds: 1));
    await tester.pumpAndSettle();
    expect(_button(tester, 'Play this song').enabled, isTrue);
    expect(find.textContaining('You used all'), findsNothing);
    expect(find.textContaining('Plays left today'), findsNothing);
    expect(rig.callsTo('GET', '/v1/me'), hasLength(before + 1));
  });

  final refusals = <(String, int, String)>[
    ('INVALID_URL', 400, 'This is not a YouTube video link.'),
    ('VIDEO_NOT_FOUND', 404, 'This video does not exist or is private.'),
    ('NOT_EMBEDDABLE', 422, 'does not allow playing it on other sites.'),
    ('TOO_LONG', 422, 'This video is longer than 5 minutes.'),
    ('NO_SYNCED_LYRICS', 422, 'No time-synced lyrics were found'),
    ('NOT_A_SONG', 422, 'This video does not look like a song.'),
    ('SONG_NOT_IDENTIFIED', 422, 'This song could not be identified.'),
    ('UNSUPPORTED_LANGUAGE', 422, 'not in English or Spanish'),
    ('RESOLVE_LIMIT', 429, 'You checked 10 new songs today'),
    ('UPSTREAM_UNAVAILABLE', 503, 'A service Typeoke needs is not answering'),
    ('RATE_LIMITED', 429, 'Too many requests in a short time.'),
    ('PLAN_UNAVAILABLE', 503, 'Your plan could not be checked right now.'),
    ('PLAN_REQUIRED', 403, 'Your plan does not include this.'),
    ('VALIDATION_ERROR', 400, 'Something in the request was not valid.'),
    ('INTERNAL_ERROR', 500, 'Something went wrong on the server.'),
  ];
  for (final (code, status, message) in refusals) {
    testWidgets('$code shows its message and keeps the link', (tester) async {
      await _open(
        tester,
        configure: (rig) => rig.resolve = () => errorReply(code, status),
      );
      await _check(tester);
      expect(find.textContaining(message), findsOneWidget);
      expect(find.text(_link), findsOneWidget);
      expect(find.text('Play this song'), findsNothing);
    });
  }

  testWidgets('a refusal is written in Spanish when asked', (tester) async {
    await _open(
      tester,
      settings: AppSettings()..language = AppLanguage.es,
      configure: (rig) =>
          rig.resolve = () => errorReply('NO_SYNCED_LYRICS', 422),
    );
    await tester.enterText(find.byType(TextField), _link);
    await tester.tap(find.text('Revisar canción'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No se encontró letra sincronizada'),
      findsOneWidget,
    );
  });

  testWidgets('a summary that cannot be loaded says why under the field', (
    tester,
  ) async {
    await _open(
      tester,
      configure: (rig) =>
          rig.account = () => errorReply('PLAN_UNAVAILABLE', 503),
    );
    expect(
      find.textContaining('Your plan could not be checked right now.'),
      findsOneWidget,
    );
    expect(find.textContaining('New songs left today'), findsNothing);
  });

  testWidgets('recent songs show title, artist and the score or how the play '
      'ended', (tester) async {
    await _open(
      tester,
      configure: (rig) => rig.plays = () => jsonReply(playsBody(threePlays())),
    );
    expect(find.text('Morning Road'), findsOneWidget);
    expect(find.text('An artist'), findsNWidgets(3));
    expect(find.text('3,480'), findsOneWidget);
    expect(find.text('Abandoned'), findsOneWidget);
  });

  testWidgets('a failed history shows Retry only in its section', (
    tester,
  ) async {
    final rig = await _open(
      tester,
      configure: (rig) => rig.plays = () => errorReply('INTERNAL_ERROR', 500),
    );
    expect(find.text('Could not load your recent songs.'), findsOneWidget);
    await _check(tester);
    expect(find.text('Play this song'), findsOneWidget);
    rig.plays = () => jsonReply(playsBody(threePlays()));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Morning Road'), findsOneWidget);
  });

  testWidgets('a recent row checks the song, showing progress on the row, and '
      'opens the game', (tester) async {
    final rig = await _open(
      tester,
      configure: (rig) => rig.plays = () => jsonReply(playsBody(threePlays())),
    );
    final gate = _hold(rig);
    await tester.tap(find.text('Morning Road'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.textContaining('Checking the song'), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(songPageKey), findsOneWidget);
    // Play checks the song of the row; the game page checks it again.
    expect(
      rig.callsTo('POST', _resolvePath).first.body['url'],
      'https://youtu.be/aaaaaaaaaaa',
    );
  });

  testWidgets('a recent row that answers after the player left Play opens '
      'nothing', (tester) async {
    final rig = await _open(
      tester,
      configure: (rig) => rig.plays = () => jsonReply(playsBody(threePlays())),
    );
    final gate = _hold(rig);
    await tester.tap(find.text('Morning Road'));
    await tester.pump();
    await tester.tap(find.text('Account'));
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(songPageKey), findsNothing);
  });

  testWidgets('a recent row is reached with Tab and opened with Enter', (
    tester,
  ) async {
    final rig = await _open(
      tester,
      configure: (rig) => rig.plays = () => jsonReply(playsBody(threePlays())),
    );
    // Field, Check song, first row.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(rig.callsTo('POST', _resolvePath), hasLength(2));
    expect(find.byKey(songPageKey), findsOneWidget);
  });

  testWidgets('a refusal from a lower recent row is scrolled into view', (
    tester,
  ) async {
    await _open(
      tester,
      configure: (rig) {
        rig.plays = () => jsonReply(
          playsBody([
            for (var i = 0; i < 10; i++) playEntry('song000000$i', 'Song $i'),
          ]),
        );
        rig.resolve = () => errorReply('VIDEO_NOT_FOUND', 404);
      },
    );
    await tester.ensureVisible(find.text('Song 9'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Song 9'));
    await tester.pumpAndSettle();
    final message = tester.getRect(
      find.text('This video does not exist or is private.'),
    );
    expect(message.top, greaterThanOrEqualTo(0));
    expect(message.bottom, lessThanOrEqualTo(800));
  });

  testWidgets('the other recent rows are disabled while a check runs', (
    tester,
  ) async {
    final rig = await _open(
      tester,
      configure: (rig) => rig.plays = () => jsonReply(playsBody(threePlays())),
    );
    bool enabled(String title) =>
        tester.widget<ListTile>(find.widgetWithText(ListTile, title)).enabled;
    final gate = _hold(rig);
    await tester.tap(find.text('Morning Road'));
    await tester.pump();
    expect(enabled('Morning Road'), isTrue);
    expect(enabled('Paper Boats'), isFalse);
    gate.complete();
    await tester.pumpAndSettle();
  });

  for (final width in <double>[412, 320]) {
    testWidgets('at ${width.toInt()} px and text scale 2 a recent row keeps '
        'the title wide, with the outcome under the artist', (tester) async {
      tester.view.physicalSize = Size(width, 915);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final rig = await AccountRig.create();
      rig.plays = () => jsonReply(
        playsBody([
          playEntry('aaaaaaaaaaa', 'Morning Road', status: 'rejected'),
        ]),
      );
      await tester.pumpWidget(
        playApp(rig, settings: AppSettings()..dismissDeviceNotice()),
      );
      await tester.pumpAndSettle();
      final title = tester.getRect(find.text('Morning Road'));
      expect(title.width, greaterThan(width / 3));
      expect(
        tester.getRect(find.text('Not counted')).top,
        greaterThan(tester.getRect(find.text('An artist')).top),
      );
    });
  }

  testWidgets('the daily limit of new songs is told without the summary', (
    tester,
  ) async {
    await _open(
      tester,
      configure: (rig) {
        rig.account = () => errorReply('INTERNAL_ERROR', 500);
        rig.resolve = () => errorReply('RESOLVE_LIMIT', 429);
      },
    );
    await _check(tester);
    expect(
      find.text(
        "You reached today's limit of new songs. Songs you already played "
        'still work.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('each return to Play loads the counters and recent songs again', (
    tester,
  ) async {
    final rig = await _open(tester);
    rig.plays = () => jsonReply(playsBody(threePlays()));
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    // Play, History and Play again.
    expect(rig.callsTo('GET', '/v1/me/plays'), hasLength(3));
    expect(find.text('Morning Road'), findsOneWidget);
  });

  testWidgets('the next account starts with an empty Play', (tester) async {
    final rig = await _open(
      tester,
      configure: (rig) => rig.plays = () => jsonReply(playsBody(threePlays())),
    );
    await _check(tester);
    rig.session.expire();
    await tester.pumpAndSettle();
    rig.plays = () => jsonReply(playsBody(const []));
    await rig.session.signIn('player@example.test', 'a password');
    await tester.pumpAndSettle();
    expect(find.byKey(PlayScreen.screenKey), findsOneWidget);
    expect(find.text(_link), findsNothing);
    expect(find.text('A song'), findsNothing);
    expect(find.text('Morning Road'), findsNothing);
  });
}
