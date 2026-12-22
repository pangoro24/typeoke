import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/ui/play_screen.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/ui/account_screen.dart';
import 'package:typeoke_frontend/ui/delete_account_dialog.dart';
import 'package:typeoke_frontend/ui/device_notice.dart';
import 'package:typeoke_frontend/ui/sign_in_screen.dart';
import 'package:typeoke_frontend/ui/switch_plan_dialog.dart';

import '../auth/auth_support.dart';
import '../support/account_support.dart';
import '../support/auth_screens_support.dart';

const Size _phone = Size(412, 915);

final Finder _account = find.byKey(AccountScreen.screenKey);
final Finder _redeem = find.widgetWithText(FilledButton, 'Redeem code');
final Finder _signOut = find.widgetWithText(OutlinedButton, 'Sign out');
final Finder _deleteEllipsis = find.widgetWithText(
  OutlinedButton,
  'Delete account…',
);
final Finder _switchDialog = find.byKey(SwitchPlanDialog.dialogKey);
final Finder _deleteDialog = find.byKey(DeleteAccountDialog.dialogKey);
final Finder _cancel = find.widgetWithText(TextButton, 'Cancel');

Future<void> _open(
  WidgetTester tester,
  AccountRig rig, {
  Size size = const Size(1280, 800),
  double textScale = 1,
  AppSettings? settings,
}) => pumpAuthApp(
  tester,
  session: rig.session,
  route: '/account',
  api: rig.env.client,
  clock: () => start,
  size: size,
  textScale: textScale,
  settings: settings,
);

AppSettings _quietSettings() => AppSettings()..reduceMotion = true;

/// Settings of a player who pressed "Continue anyway", as when the bottom bar
/// is in use.
AppSettings _phoneSettings() => AppSettings()..dismissDeviceNotice();

Future<void> _enterCode(WidgetTester tester, String code) =>
    typeIn(tester, 'Code', code);

/// True when the keyboard focus is on [finder] or inside it.
bool _focusIn(WidgetTester tester, Finder finder) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final target = tester.element(finder);
  if (identical(context, target)) return true;
  var found = false;
  context.visitAncestorElements((element) {
    found = identical(element, target);
    return !found;
  });
  return found;
}

/// Tabs until the focus is on [finder] (at most 40 presses).
Future<void> _focusByKeyboard(WidgetTester tester, Finder finder) async {
  for (var presses = 0; presses < 40 && !_focusIn(tester, finder); presses++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(_focusIn(tester, finder), isTrue);
}

bool _fieldFocused(WidgetTester tester, String label) => tester
    .widget<EditableText>(
      find.descendant(
        of: fieldLabelled(label),
        matching: find.byType(EditableText),
      ),
    )
    .focusNode
    .hasPrimaryFocus;

String _plays(int used, int allowance, int left) =>
    'Plays: $used of $allowance used, $left left';

void main() {
  group('the summary', () {
    testWidgets('a free plan: no end date, plays, new songs and the reset in '
        'local time', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      expect(_account, findsOneWidget);
      expect(find.text('Free'), findsOneWidget);
      expect(find.text('No end date'), findsOneWidget);
      expect(find.text(_plays(1, 3, 2)), findsOneWidget);
      expect(find.text('New songs: 7 of 10 left'), findsOneWidget);
      expect(
        find.text('Resets at ${clockText(nextReset)} (00:00 UTC)'),
        findsOneWidget,
      );
      expect(find.text('Plan'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(_signOut, findsOneWidget);
      expect(_deleteEllipsis, findsOneWidget);
    });

    testWidgets('a paid plan shows its end date and the days left', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      rig.account = () => jsonReply(
        accountBody(plan: 'pro', expiresAt: planEnd, used: 4, allowance: 10),
      );
      await _open(tester, rig);
      expect(find.text('Pro'), findsOneWidget);
      expect(
        find.text('Until ${dateText(planEnd)} (30 days left)'),
        findsOneWidget,
      );
      expect(find.text(_plays(4, 10, 6)), findsOneWidget);
    });

    testWidgets('the max plan shows the daily ceiling as its allowance', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      rig.account = () => jsonReply(
        accountBody(plan: 'max', expiresAt: planEnd, used: 98, allowance: 100),
      );
      await _open(tester, rig);
      expect(find.text('Max'), findsOneWidget);
      expect(find.text(_plays(98, 100, 2)), findsOneWidget);
    });

    testWidgets('the headings are headers and loading is announced', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      final release = Completer<void>();
      rig.gate = release.future;
      await _open(tester, rig, settings: _quietSettings());
      expect(find.text('Loading…'), findsOneWidget);
      expect(find.text('Plan'), findsNothing);
      final live = find.ancestor(
        of: find.text('Loading…'),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.liveRegion == true,
        ),
      );
      expect(live, findsOneWidget);
      release.complete();
      await tester.pumpAndSettle();
      final header = find.ancestor(
        of: find.text('Today'),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.header == true,
        ),
      );
      expect(header, findsOneWidget);
    });

    testWidgets('a failure says why, offers Retry and keeps Sign out and '
        'Delete account', (tester) async {
      final rig = await AccountRig.create();
      rig.account = () => errorReply('PLAN_UNAVAILABLE', 503);
      await _open(tester, rig);
      expect(
        find.text(
          'Your plan could not be checked right now. Try again in a few '
          'minutes.',
        ),
        findsOneWidget,
      );
      expect(find.text('Plan'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(_signOut, findsOneWidget);
      expect(_deleteEllipsis, findsOneWidget);

      rig.account = () => jsonReply(accountBody());
      await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Free'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('a network failure uses the network message', (tester) async {
      final rig = await AccountRig.create();
      rig.env.respond = (_) => throw http.ClientException('connection lost');
      await _open(tester, rig);
      expect(
        find.text(
          'Could not reach the server. Check your connection and try again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the summary is fetched again when the destination returns', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      expect(rig.callsTo('GET', '/v1/me'), hasLength(1));
      rig.account = () => jsonReply(accountBody(used: 2));
      await tester.tap(find.text('Play').last);
      await tester.pumpAndSettle();
      expect(find.byKey(PlayScreen.screenKey), findsOneWidget);
      await tester.tap(find.text('Account').last);
      await tester.pumpAndSettle();
      // Account, Play (which shows the new songs left) and Account again.
      expect(rig.callsTo('GET', '/v1/me'), hasLength(3));
      expect(find.text(_plays(2, 3, 1)), findsOneWidget);
    });

    testWidgets('it is written in Spanish when asked', (tester) async {
      final rig = await AccountRig.create();
      await _open(
        tester,
        rig,
        settings: AppSettings()..language = AppLanguage.es,
      );
      expect(find.text('Hoy'), findsOneWidget);
      expect(find.text('Sin fecha de fin'), findsOneWidget);
      expect(find.text('Partidas: 1 de 3 usadas, quedan 2'), findsOneWidget);
      expect(find.text('Canciones nuevas: quedan 7 de 10'), findsOneWidget);
      expect(find.textContaining('Se reinicia a las'), findsOneWidget);
      expect(find.text('Canjear código'), findsOneWidget);
      expect(find.text('Cerrar sesión'), findsOneWidget);
      expect(find.text('Eliminar cuenta…'), findsOneWidget);
    });
  });

  group('the voucher code', () {
    testWidgets('the field starts focused and takes up to 64 characters', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      expect(_fieldFocused(tester, 'Code'), isTrue);
      await _enterCode(tester, 'A' * 80);
      expect(textOf(tester, 'Code'), hasLength(64));
    });

    testWidgets('success: the plan and the counters change without a reload '
        'and a snack bar says so', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      rig.account = () => jsonReply(
        accountBody(plan: 'pro', expiresAt: planEnd, used: 1, allowance: 10),
      );
      await _enterCode(tester, ' pro-1234 ');
      await tester.tap(_redeem);
      await tester.pumpAndSettle();

      expect(rig.callsTo('POST', '/v1/me/vouchers').single.body, {
        'code': 'pro-1234',
      });
      expect(find.text('Pro'), findsOneWidget);
      expect(
        find.text('Until ${dateText(planEnd)} (30 days left)'),
        findsOneWidget,
      );
      expect(find.text(_plays(1, 10, 9)), findsOneWidget);
      expect(
        find.text(
          'Code redeemed. Your plan is Pro until ${dateText(planEnd)}.',
        ),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsOneWidget);
      expect(textOf(tester, 'Code'), isEmpty);
      expect(_fieldFocused(tester, 'Code'), isTrue);
    });

    testWidgets('Enter in the field redeems too', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      await _enterCode(tester, 'PRO-1234');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(rig.callsTo('POST', '/v1/me/vouchers'), hasLength(1));
    });

    testWidgets('an empty field says so and sends nothing', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      await tester.tap(_redeem);
      await tester.pumpAndSettle();
      expect(find.text('Enter your voucher code.'), findsOneWidget);
      expect(rig.callsTo('POST', '/v1/me/vouchers'), isEmpty);
      expect(_fieldFocused(tester, 'Code'), isTrue);
      await _enterCode(tester, 'P');
      await tester.pump();
      expect(find.text('Enter your voucher code.'), findsNothing);
    });

    testWidgets('an invalid code is told under the field, announced, and the '
        'text stays', (tester) async {
      final rig = await AccountRig.create();
      rig.voucher = (_) => errorReply('VOUCHER_INVALID', 400);
      await _open(tester, rig);
      await _enterCode(tester, 'WRONG-CODE');
      await tester.tap(_redeem);
      await tester.pumpAndSettle();
      const message = 'This code is not valid. Check it and try again.';
      expect(find.text(message), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text(message),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      expect(textOf(tester, 'Code'), 'WRONG-CODE');
      expect(_fieldFocused(tester, 'Code'), isTrue);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('Free'), findsOneWidget);

      await _enterCode(tester, 'WRONG-CODE2');
      await tester.pump();
      expect(find.text(message), findsNothing);
    });

    testWidgets('too many wrong codes tells the time the player can try '
        'again', (tester) async {
      final rig = await AccountRig.create();
      rig.voucher = (_) => errorReply('VOUCHER_ATTEMPTS', 429);
      await _open(tester, rig);
      await _enterCode(tester, 'WRONG-CODE');
      await tester.tap(_redeem);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Too many wrong codes today. You can try again at '
          '${clockText(nextReset)}.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a redeem that got no answer shows the plan if the server took '
        'the code', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      rig.voucher = (_) => throw http.ClientException('timeout');
      rig.account = () => jsonReply(
        accountBody(plan: 'pro', expiresAt: planEnd, allowance: 10),
      );
      await _enterCode(tester, 'PRO-1');
      await tester.tap(_redeem);
      await tester.pumpAndSettle();
      expect(find.text('Pro'), findsOneWidget);
      expect(find.textContaining('Could not reach the server'), findsNothing);
    });

    testWidgets('when the counters cannot be fetched after a redeem Today is '
        'hidden, not stale', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      rig.account = () => errorReply('INTERNAL_ERROR', 500);
      await _enterCode(tester, 'PRO-1');
      await tester.tap(_redeem);
      await tester.pumpAndSettle();
      expect(find.text('Pro'), findsOneWidget);
      expect(find.text('Today'), findsNothing);
      expect(find.textContaining('Plays:'), findsNothing);
    });

    testWidgets('a network failure is told under the field', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      rig.env.respond = (_) => throw http.ClientException('connection lost');
      await _enterCode(tester, 'PRO-1');
      await tester.tap(_redeem);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Could not reach the server. Check your connection and try again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('while it runs the button says so and a second press sends '
        'nothing', (tester) async {
      final rig = await AccountRig.create();
      final release = Completer<void>();
      await _open(tester, rig, settings: _quietSettings());
      await _enterCode(tester, 'PRO-1');
      rig.gate = release.future;
      await tester.tap(_redeem);
      await tester.pump();
      expect(find.text('Redeeming…'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton).first).onPressed,
        isNull,
      );
      expect(tester.widget<TextField>(fieldLabelled('Code')).enabled, isFalse);
      release.complete();
      await tester.pumpAndSettle();
      expect(rig.callsTo('POST', '/v1/me/vouchers'), hasLength(1));
    });
  });

  group('the switch plan dialog', () {
    Future<AccountRig> askedFor(WidgetTester tester) async {
      final rig = await AccountRig.create();
      rig.account = () => jsonReply(
        accountBody(plan: 'pro', expiresAt: planEnd, used: 4, allowance: 10),
      );
      rig.voucher = (call) => call.body['confirmSwitch'] == true
          ? jsonReply({'plan': 'max', 'expiresAt': planEnd.toIso8601String()})
          : jsonReply(confirmationBody(), 409);
      await _open(tester, rig);
      await _enterCode(tester, 'max-code');
      await tester.tap(_redeem);
      await tester.pumpAndSettle();
      return rig;
    }

    testWidgets('names the current plan, its days, the new plan and the '
        'voucher days; Cancel has the focus', (tester) async {
      await askedFor(tester);
      expect(_switchDialog, findsOneWidget);
      expect(find.text('Switch to Max?'), findsOneWidget);
      expect(
        find.text(
          'You have Pro until ${dateText(start.add(const Duration(days: 12)))} '
          '(12 days left).',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'If you redeem this code, Max starts now for 30 days and the 12 '
          'days left of Pro are lost.',
        ),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilledButton, 'Switch to Max'),
        findsOneWidget,
      );
      expect(_focusIn(tester, _cancel), isTrue);
    });

    testWidgets('Cancel sends nothing more and the summary does not change', (
      tester,
    ) async {
      final rig = await askedFor(tester);
      await tester.tap(_cancel);
      await tester.pumpAndSettle();
      expect(_switchDialog, findsNothing);
      expect(rig.callsTo('POST', '/v1/me/vouchers'), hasLength(1));
      expect(find.text('Pro'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      expect(_fieldFocused(tester, 'Code'), isTrue);
    });

    testWidgets('Esc is Cancel', (tester) async {
      final rig = await askedFor(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_switchDialog, findsNothing);
      expect(rig.callsTo('POST', '/v1/me/vouchers'), hasLength(1));
    });

    testWidgets('Switch sends the code again with the confirmation and the '
        'summary shows the new plan', (tester) async {
      final rig = await askedFor(tester);
      rig.account = () => jsonReply(
        accountBody(plan: 'max', expiresAt: planEnd, used: 4, allowance: 100),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Switch to Max'));
      await tester.pumpAndSettle();
      final calls = rig.callsTo('POST', '/v1/me/vouchers');
      expect(calls, hasLength(2));
      expect(calls.last.body, {'code': 'max-code', 'confirmSwitch': true});
      expect(_switchDialog, findsNothing);
      expect(find.text('Max'), findsOneWidget);
      expect(find.text(_plays(4, 100, 96)), findsOneWidget);
      expect(
        find.text(
          'Code redeemed. Your plan is Max until ${dateText(planEnd)}.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('it cannot be closed while the redemption runs', (
      tester,
    ) async {
      final rig = await askedFor(tester);
      final release = Completer<void>();
      rig.gate = release.future;
      await tester.tap(find.widgetWithText(FilledButton, 'Switch to Max'));
      await tester.pump();
      expect(
        find.descendant(of: _switchDialog, matching: find.text('Redeeming…')),
        findsOneWidget,
      );
      expect(tester.widget<TextButton>(_cancel).onPressed, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_switchDialog, findsOneWidget);
      release.complete();
      await tester.pumpAndSettle();
      expect(_switchDialog, findsNothing);
    });

    testWidgets('a failure stays in the dialog with its message and can be '
        'tried again', (tester) async {
      final rig = await askedFor(tester);
      rig.voucher = (_) => errorReply('INTERNAL_ERROR', 500);
      await tester.tap(find.widgetWithText(FilledButton, 'Switch to Max'));
      await tester.pumpAndSettle();
      expect(_switchDialog, findsOneWidget);
      expect(
        find.text(
          'Something went wrong on the server. Try again in a few minutes.',
        ),
        findsOneWidget,
      );
      rig.voucher = (_) =>
          jsonReply({'plan': 'max', 'expiresAt': planEnd.toIso8601String()});
      await tester.tap(find.widgetWithText(FilledButton, 'Switch to Max'));
      await tester.pumpAndSettle();
      expect(_switchDialog, findsNothing);
    });
  });

  group('sign out', () {
    testWidgets('returns to Sign in with its banner, revokes the token and '
        'asks nothing', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      await tester.tap(_signOut);
      await tester.pumpAndSettle();
      expect(find.byKey(SignInScreen.screenKey), findsOneWidget);
      expect(find.text('You signed out.'), findsOneWidget);
      expect(rig.env.service.targets, contains('RevokeToken'));
      expect(_account, findsNothing);
    });
  });

  group('delete account', () {
    testWidgets('the dialog lists what is lost, starts on Cancel and a '
        'wrong word is refused', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      await tester.tap(_deleteEllipsis);
      await tester.pumpAndSettle();
      expect(find.text('Delete your account?'), findsOneWidget);
      expect(find.text('Your plan and any paid days left'), findsOneWidget);
      expect(find.text('Every play in your history'), findsOneWidget);
      expect(find.text('Your lifetime total'), findsOneWidget);
      expect(find.text('This cannot be undone.'), findsOneWidget);
      expect(_focusIn(tester, _cancel), isTrue);

      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();
      expect(find.text('Type DELETE to confirm.'), findsOneWidget);
      await typeIn(tester, 'Type DELETE to confirm', 'delet');
      await tester.pump();
      expect(find.text('Type DELETE to confirm.'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();
      expect(find.text('Type DELETE to confirm.'), findsOneWidget);
      expect(rig.callsTo('DELETE', '/v1/me'), isEmpty);
    });

    testWidgets('Cancel closes it and gives the focus back to the button', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      await _focusByKeyboard(tester, _deleteEllipsis);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(_deleteDialog, findsOneWidget);
      await tester.tap(_cancel);
      await tester.pumpAndSettle();
      expect(_deleteDialog, findsNothing);
      expect(rig.callsTo('DELETE', '/v1/me'), isEmpty);
      expect(_focusIn(tester, _deleteEllipsis), isTrue);
    });

    testWidgets('the word, trimmed and in any case, deletes and signs out '
        'with the banner', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      await tester.tap(_deleteEllipsis);
      await tester.pumpAndSettle();
      await typeIn(tester, 'Type DELETE to confirm', '  Delete ');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();
      expect(rig.callsTo('DELETE', '/v1/me'), hasLength(1));
      expect(_deleteDialog, findsNothing);
      expect(find.byKey(SignInScreen.screenKey), findsOneWidget);
      expect(find.text('Your account was deleted.'), findsOneWidget);
      expect(rig.env.service.targets, contains('RevokeToken'));
    });

    testWidgets('in Spanish the word is ELIMINAR', (tester) async {
      final rig = await AccountRig.create();
      await _open(
        tester,
        rig,
        settings: AppSettings()..language = AppLanguage.es,
      );
      await tester.tap(find.text('Eliminar cuenta…'));
      await tester.pumpAndSettle();
      expect(find.text('Escribe ELIMINAR para confirmar'), findsOneWidget);
      await typeIn(tester, 'Escribe ELIMINAR para confirmar', 'DELETE');
      await tester.tap(find.widgetWithText(FilledButton, 'Eliminar cuenta'));
      await tester.pumpAndSettle();
      expect(find.text('Escribe ELIMINAR para confirmar.'), findsOneWidget);
      await typeIn(tester, 'Escribe ELIMINAR para confirmar', 'eliminar');
      await tester.tap(find.widgetWithText(FilledButton, 'Eliminar cuenta'));
      await tester.pumpAndSettle();
      expect(rig.callsTo('DELETE', '/v1/me'), hasLength(1));
      expect(find.text('Tu cuenta se eliminó.'), findsOneWidget);
    });

    testWidgets('it cannot be closed while it runs', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig, settings: _quietSettings());
      await tester.tap(_deleteEllipsis);
      await tester.pumpAndSettle();
      await typeIn(tester, 'Type DELETE to confirm', 'DELETE');
      final release = Completer<void>();
      rig.gate = release.future;
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pump();
      expect(find.text('Deleting your account…'), findsOneWidget);
      expect(tester.widget<TextButton>(_cancel).onPressed, isNull);
      expect(
        tester
            .widget<TextField>(fieldLabelled('Type DELETE to confirm'))
            .enabled,
        isFalse,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_deleteDialog, findsOneWidget);
      release.complete();
      await tester.pumpAndSettle();
      expect(_deleteDialog, findsNothing);
    });

    testWidgets('a deletion that got no answer says so in network words', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      await tester.tap(_deleteEllipsis);
      await tester.pumpAndSettle();
      await typeIn(tester, 'Type DELETE to confirm', 'DELETE');
      rig.env.respond = (_) => throw http.ClientException('connection lost');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Could not reach the server. Check your connection and try again.',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
    });

    testWidgets('a failure keeps the dialog, says so, and Try again finishes '
        'it', (tester) async {
      final rig = await AccountRig.create();
      rig.delete = () => errorReply('DELETION_INCOMPLETE', 500);
      await _open(tester, rig);
      await tester.tap(_deleteEllipsis);
      await tester.pumpAndSettle();
      await typeIn(tester, 'Type DELETE to confirm', 'DELETE');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();

      const message =
          'Your account was not fully deleted. Try again to finish.';
      expect(_deleteDialog, findsOneWidget);
      expect(find.text(message), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text(message),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.byKey(SignInScreen.screenKey), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Delete account'), findsNothing);
      const wait =
          'If you close this dialog, you may not be able to sign in again for '
          'up to one hour while the deletion finishes. Try again here to '
          'finish it now.';
      expect(find.text(wait), findsOneWidget);
      expect(
        find.ancestor(
          of: find.text(wait),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
        ),
        findsOneWidget,
      );

      rig.delete = () => jsonReply(<String, Object?>{});
      await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
      await tester.pumpAndSettle();
      expect(rig.callsTo('DELETE', '/v1/me'), hasLength(2));
      expect(find.byKey(SignInScreen.screenKey), findsOneWidget);
      expect(find.text('Your account was deleted.'), findsOneWidget);
    });

    testWidgets(
      'after a failed deletion and a closed dialog, a refused session '
      'goes to Sign in saying the account is being deleted',
      (tester) async {
        final rig = await AccountRig.create();
        rig.delete = () => errorReply('DELETION_INCOMPLETE', 500);
        await _open(tester, rig);
        await tester.tap(_deleteEllipsis);
        await tester.pumpAndSettle();
        await typeIn(tester, 'Type DELETE to confirm', 'DELETE');
        await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
        await tester.pumpAndSettle();
        await tester.tap(_cancel);
        await tester.pumpAndSettle();
        rig.env.refuseRefresh = true;
        rig.env.clock.advance(const Duration(minutes: 10));
        // Play asks for its data first, so the refusal reaches it.
        await tester.tap(find.text('Play').last);
        await tester.pumpAndSettle();
        expect(find.byKey(SignInScreen.screenKey), findsOneWidget);
        expect(
          find.text('Your account is being deleted. Try again later.'),
          findsOneWidget,
        );
        expect(find.textContaining('sign-in expired'), findsNothing);
      },
    );

    testWidgets('a session that ends during the deletion closes the dialog '
        'and goes to Sign in', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig);
      await tester.tap(_deleteEllipsis);
      await tester.pumpAndSettle();
      await typeIn(tester, 'Type DELETE to confirm', 'DELETE');
      rig.env.refuseRefresh = true;
      rig.env.clock.advance(const Duration(minutes: 10));
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();
      expect(_deleteDialog, findsNothing);
      expect(find.byKey(SignInScreen.screenKey), findsOneWidget);
      expect(find.text('Your sign-in expired. Sign in again.'), findsOneWidget);
      expect(rig.session.status, SessionStatus.signedOut);
    });
  });

  group('a session that ends', () {
    testWidgets('while the summary loads goes to Sign in with the expired '
        'banner', (tester) async {
      final rig = await AccountRig.create();
      rig.env.refuseRefresh = true;
      rig.env.clock.advance(const Duration(minutes: 10));
      await _open(tester, rig);
      expect(find.byKey(SignInScreen.screenKey), findsOneWidget);
      expect(find.text('Your sign-in expired. Sign in again.'), findsOneWidget);
    });
  });

  group('narrow windows and large text', () {
    testWidgets('412 x 915 at 200 % with the device notice: the content keeps '
        'room and the voucher field is reachable', (tester) async {
      final rig = await AccountRig.create();
      await _open(tester, rig, size: _phone, textScale: 2);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('works best on a computer'), findsWidgets);
      final view = tester.getRect(find.byType(SingleChildScrollView).last);
      expect(view.height, greaterThan(300));
      await tester.ensureVisible(_redeem);
      await tester.tap(_redeem);
      await tester.pumpAndSettle();
      expect(find.text('Enter your voucher code.'), findsOneWidget);
    });

    testWidgets('Tab reaches Continue anyway inside the capped notice', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      await _open(tester, rig, size: _phone, textScale: 2);
      await _focusByKeyboard(
        tester,
        find.widgetWithText(FilledButton, 'Continue anyway'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Continue anyway'), findsNothing);
    });

    testWidgets('a touch device does not get the keyboard on opening', (
      tester,
    ) async {
      final rig = await AccountRig.create();
      await pumpAuthApp(
        tester,
        session: rig.session,
        route: '/account',
        api: rig.env.client,
        clock: () => start,
        pointer: const _Touch(),
      );
      expect(_fieldFocused(tester, 'Code'), isFalse);
    });

    testWidgets('412 x 915 at 200 % text: the voucher row stacks and nothing '
        'overflows', (tester) async {
      final rig = await AccountRig.create();
      rig.account = () => jsonReply(
        accountBody(plan: 'pro', expiresAt: planEnd, used: 4, allowance: 10),
      );
      rig.voucher = (_) => jsonReply(confirmationBody(), 409);
      await _open(
        tester,
        rig,
        size: _phone,
        textScale: 2,
        settings: _phoneSettings(),
      );
      expect(tester.takeException(), isNull);
      final field = tester.getRect(fieldLabelled('Code'));
      expect(tester.getRect(_redeem).top, greaterThanOrEqualTo(field.bottom));

      await _enterCode(tester, 'max-code');
      await tester.ensureVisible(_redeem);
      await tester.tap(_redeem);
      await tester.pumpAndSettle();
      expect(_switchDialog, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(_cancel);
      await tester.pumpAndSettle();

      await tester.ensureVisible(_deleteEllipsis);
      await tester.tap(_deleteEllipsis);
      await tester.pumpAndSettle();
      expect(_deleteDialog, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _Touch implements PrimaryPointer {
  const _Touch();

  @override
  bool get isCoarse => true;
}
