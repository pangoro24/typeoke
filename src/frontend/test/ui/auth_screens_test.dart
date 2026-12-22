import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:typeoke_frontend/ui/play_screen.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/dev/simulated_scenarios.dart';
import 'package:typeoke_frontend/dev/simulated_server.dart';
import 'package:typeoke_frontend/game/app_settings.dart';
import 'package:typeoke_frontend/ui/new_password_screen.dart';
import 'package:typeoke_frontend/ui/reset_password_screen.dart';
import 'package:typeoke_frontend/ui/sign_in_screen.dart';

import '../auth/auth_support.dart';
import '../support/auth_screens_support.dart';

const String _strongPassword = 'Correct-Horse-9';
const String _wrongCredentials = 'Email or password is incorrect.';
const String _tooMany = 'Too many attempts. Wait a few minutes and try again.';
const String _policy =
    'Use at least 12 characters, with upper and lower case letters, a number '
    'and a symbol.';

final Finder _signIn = find.byKey(SignInScreen.screenKey);
final Finder _newPassword = find.byKey(NewPasswordScreen.screenKey);
final Finder _reset = find.byKey(ResetPasswordScreen.screenKey);
final Finder _play = find.byKey(PlayScreen.screenKey);
final Finder _mainButton = find.byType(FilledButton);

Future<void> _signInWith(
  WidgetTester tester, {
  String email = 'a@example.test',
  String password = 'pw',
}) async {
  await typeIn(tester, 'Email', email);
  await typeIn(tester, 'Password', password);
  await tester.tap(_mainButton);
  await tester.pumpAndSettle();
}

bool _obscured(WidgetTester tester, String label) =>
    tester.widget<TextField>(fieldLabelled(label)).obscureText;

Finder _liveRegionOf(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.liveRegion == true,
  ),
);

void main() {
  group('Sign in', () {
    testWidgets('empty: invitation text, both fields, one main action, no '
        'banner', (tester) async {
      final rig = AuthRig();
      await pumpAuthApp(tester, session: rig.session);
      expect(_signIn, findsOneWidget);
      expect(find.text('Sign in'), findsNWidgets(2)); // title and button
      expect(find.text('Accounts are by invitation only.'), findsOneWidget);
      expect(fieldLabelled('Email'), findsOneWidget);
      expect(fieldLabelled('Password'), findsOneWidget);
      expect(find.text('Forgot password?'), findsOneWidget);
      expect(find.text('You signed out.'), findsNothing);
      expect(find.textContaining('Simulated server:'), findsNothing);
      expect(rig.service.calls, isEmpty);
      // Sign in is the only main (filled) action and there is no menu.
      expect(_mainButton, findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      // Initial focus: the email field.
      expect(
        tester.widget<TextField>(fieldLabelled('Email')).focusNode!.hasFocus,
        isTrue,
      );
    });

    testWidgets('the fields carry the email and password autofill hints and '
        'the email keyboard', (tester) async {
      await pumpAuthApp(tester, session: AuthRig().session);
      final email = tester.widget<TextField>(fieldLabelled('Email'));
      final password = tester.widget<TextField>(fieldLabelled('Password'));
      expect(email.autofillHints, [
        AutofillHints.username,
        AutofillHints.email,
      ]);
      expect(email.keyboardType, TextInputType.emailAddress);
      expect(password.autofillHints, [AutofillHints.password]);
    });

    testWidgets('the password is hidden and the button shows and hides it', (
      tester,
    ) async {
      await pumpAuthApp(tester, session: AuthRig().session);
      expect(_obscured(tester, 'Password'), isTrue);
      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(_obscured(tester, 'Password'), isFalse);
      await tester.tap(find.byTooltip('Hide password'));
      await tester.pump();
      expect(_obscured(tester, 'Password'), isTrue);
    });

    testWidgets('empty fields send nothing and say so, announced', (
      tester,
    ) async {
      const message = 'Fill in every field to continue.';
      final rig = AuthRig();
      await pumpAuthApp(tester, session: rig.session);
      await tester.tap(_mainButton);
      await tester.pumpAndSettle();
      expect(rig.service.calls, isEmpty);
      expect(find.text(message), findsOneWidget);
      expect(_liveRegionOf(message), findsOneWidget);
      await typeIn(tester, 'Email', 'a@example.test');
      await tester.tap(_mainButton);
      await tester.pumpAndSettle();
      expect(rig.service.calls, isEmpty);
      expect(find.text(message), findsOneWidget);
      expect(
        tester.widget<TextField>(fieldLabelled('Password')).focusNode!.hasFocus,
        isTrue,
      );
    });

    testWidgets('Enter in the email moves to the password, Enter there '
        'signs in', (tester) async {
      final rig = AuthRig()..signInWorks();
      await pumpAuthApp(tester, session: rig.session);
      await typeIn(tester, 'Email', 'a@example.test');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(
        tester.widget<TextField>(fieldLabelled('Password')).focusNode!.hasFocus,
        isTrue,
      );
      await typeIn(tester, 'Password', 'pw');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(rig.service.targets, ['InitiateAuth']);
      expect(_play, findsOneWidget);
    });

    testWidgets('wrong email or password: one message, announced; the email '
        'stays and the password is cleared', (tester) async {
      final rig = AuthRig()..failsWith('NotAuthorizedException');
      await pumpAuthApp(tester, session: rig.session);
      await _signInWith(tester);
      expect(find.text(_wrongCredentials), findsOneWidget);
      expect(_liveRegionOf(_wrongCredentials), findsOneWidget);
      expect(textOf(tester, 'Email'), 'a@example.test');
      expect(textOf(tester, 'Password'), isEmpty);
      expect(_signIn, findsOneWidget);
    });

    testWidgets('an unknown email gets the same message', (tester) async {
      final rig = AuthRig()..failsWith('UserNotFoundException');
      await pumpAuthApp(tester, session: rig.session);
      await _signInWith(tester);
      expect(find.text(_wrongCredentials), findsOneWidget);
    });

    testWidgets('too many attempts has its own message', (tester) async {
      final rig = AuthRig()..failsWith('TooManyRequestsException');
      await pumpAuthApp(tester, session: rig.session);
      await _signInWith(tester);
      expect(find.text(_tooMany), findsOneWidget);
      expect(find.text(_wrongCredentials), findsNothing);
    });

    testWidgets('an expired temporary password has its own message', (
      tester,
    ) async {
      final rig = AuthRig()
        ..failsWith('NotAuthorizedException', 'Temporary password has expired');
      await pumpAuthApp(tester, session: rig.session);
      await _signInWith(tester);
      expect(
        find.text(
          'Your temporary password expired. Ask the person who invited you '
          'for a new one.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('service not reachable', (tester) async {
      final rig = AuthRig()
        ..service.beforeAnswer = (_) => throw http.ClientException('down');
      await pumpAuthApp(tester, session: rig.session);
      await _signInWith(tester);
      expect(
        find.text(
          'Could not reach the sign-in service. Check your connection and '
          'try again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('any other answer is the generic server message', (
      tester,
    ) async {
      final rig = AuthRig()..failsWith('InternalErrorException');
      await pumpAuthApp(tester, session: rig.session);
      await _signInWith(tester);
      expect(
        find.text(
          'Something went wrong on the server. Try again in a few '
          'minutes.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('signing in: the action says so, cannot be pressed twice and '
        'the fields lock', (tester) async {
      final hold = Completer<void>();
      final rig = AuthRig()..signInWorks();
      rig.service.beforeAnswer = (_) => hold.future;
      await pumpAuthApp(tester, session: rig.session);
      await typeIn(tester, 'Email', 'a@example.test');
      await typeIn(tester, 'Password', 'pw');
      await tester.tap(_mainButton);
      await tester.pump();
      expect(find.text('Signing in…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(tester.widget<FilledButton>(_mainButton).onPressed, isNull);
      expect(tester.widget<TextField>(fieldLabelled('Email')).enabled, isFalse);
      hold.complete();
      await tester.pumpAndSettle();
      expect(rig.service.calls, hasLength(1));
      expect(_play, findsOneWidget);
    });

    testWidgets('with reduced motion the busy action has no spinner', (
      tester,
    ) async {
      final hold = Completer<void>();
      final rig = AuthRig()..signInWorks();
      rig.service.beforeAnswer = (_) => hold.future;
      await pumpAuthApp(
        tester,
        session: rig.session,
        settings: AppSettings()..reduceMotion = true,
      );
      await typeIn(tester, 'Email', 'a@example.test');
      await typeIn(tester, 'Password', 'pw');
      await tester.tap(_mainButton);
      await tester.pump();
      expect(find.text('Signing in…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      hold.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('signing in with a temporary password opens the new-password '
        'step', (tester) async {
      final rig = AuthRig()..challenge();
      await pumpAuthApp(tester, session: rig.session);
      await _signInWith(tester);
      expect(_newPassword, findsOneWidget);
      expect(textOf(tester, 'New password'), isEmpty);
    });

    testWidgets('Forgot password? opens Reset password', (tester) async {
      await pumpAuthApp(tester, session: AuthRig().session);
      await tester.tap(find.text('Forgot password?'));
      await tester.pumpAndSettle();
      expect(_reset, findsOneWidget);
    });

    testWidgets('the service asking for a reset sends the code and opens '
        'step 2', (tester) async {
      final rig = AuthRig()
        ..handler = (call) => call.target == 'InitiateAuth'
            ? failure('PasswordResetRequiredException')
            : json(<String, Object?>{});
      await pumpAuthApp(tester, session: rig.session);
      await _signInWith(tester);
      expect(rig.service.targets, ['InitiateAuth', 'ForgotPassword']);
      expect(_reset, findsOneWidget);
      expect(
        find.text(
          'You need to choose a new password. We sent a code to your email.',
        ),
        findsOneWidget,
      );
      expect(fieldLabelled('Code from the email'), findsOneWidget);
      // The reset-required answer is not shown as a sign-in error.
      expect(find.text(_wrongCredentials), findsNothing);
    });

    group('banners', () {
      testWidgets('You signed out.', (tester) async {
        final rig = AuthRig()..signInWorks();
        await pumpAuthApp(tester, session: rig.session);
        await _signInWith(tester);
        await rig.session.signOut();
        await tester.pumpAndSettle();
        expect(find.text('You signed out.'), findsOneWidget);
        expect(_liveRegionOf('You signed out.'), findsOneWidget);
      });

      testWidgets('Your account was deleted.', (tester) async {
        final rig = AuthRig()..signInWorks();
        await pumpAuthApp(tester, session: rig.session);
        await _signInWith(tester);
        await rig.session.accountDeleted();
        await tester.pumpAndSettle();
        expect(find.text('Your account was deleted.'), findsOneWidget);
      });

      testWidgets('Your sign-in expired. Sign in again.', (tester) async {
        final rig = AuthRig(
          status: SessionStatus.restoring,
          storedRefreshToken: 'refresh-1',
        )..failsWith('NotAuthorizedException');
        await pumpAuthApp(tester, session: rig.session, route: '/account');
        expect(_signIn, findsOneWidget);
        expect(
          find.text('Your sign-in expired. Sign in again.'),
          findsOneWidget,
        );
      });

      testWidgets('a tab with no stored session shows no banner', (
        tester,
      ) async {
        final rig = AuthRig(status: SessionStatus.restoring);
        await pumpAuthApp(tester, session: rig.session);
        expect(_signIn, findsOneWidget);
        expect(find.textContaining('expired'), findsNothing);
      });

      testWidgets('the banner goes when the next attempt starts', (
        tester,
      ) async {
        final rig = AuthRig()..signInWorks();
        await pumpAuthApp(tester, session: rig.session);
        await _signInWith(tester);
        await rig.session.signOut();
        await tester.pumpAndSettle();
        rig.failsWith('NotAuthorizedException');
        await _signInWith(tester);
        expect(find.text('You signed out.'), findsNothing);
        expect(find.text(_wrongCredentials), findsOneWidget);
      });
    });

    group('development hint and example email', () {
      SimulatedServer server() =>
          SimulatedServer(songs: const [], clock: () => start);

      testWidgets('shown with the simulated server: hint and prefilled email, '
          'focus on the password', (tester) async {
        await pumpAuthApp(
          tester,
          session: AuthRig().session,
          simulatedServer: server(),
        );
        expect(
          find.text(
            'Simulated server: use the example account of the selected '
            'scenario.',
          ),
          findsOneWidget,
        );
        expect(textOf(tester, 'Email'), simulatedEmail);
        expect(
          tester
              .widget<TextField>(fieldLabelled('Password'))
              .focusNode!
              .hasFocus,
          isTrue,
        );
      });

      testWidgets('absent without the simulated server (release build)', (
        tester,
      ) async {
        await pumpAuthApp(tester, session: AuthRig().session);
        expect(find.textContaining('Simulated server:'), findsNothing);
        expect(find.textContaining('example.com'), findsNothing);
        expect(textOf(tester, 'Email'), isEmpty);
      });
    });

    testWidgets('texts are in Spanish when the language is Spanish', (
      tester,
    ) async {
      final rig = AuthRig()..failsWith('NotAuthorizedException');
      await pumpAuthApp(
        tester,
        session: rig.session,
        settings: AppSettings()..language = AppLanguage.es,
      );
      expect(find.text('Las cuentas son solo por invitación.'), findsOneWidget);
      expect(find.text('¿Olvidaste tu contraseña?'), findsOneWidget);
      await typeIn(tester, 'Correo', 'a@example.test');
      await typeIn(tester, 'Contraseña', 'pw');
      await tester.tap(_mainButton);
      await tester.pumpAndSettle();
      expect(
        find.text('El correo o la contraseña no son correctos.'),
        findsOneWidget,
      );
      expect(find.byTooltip('Mostrar contraseña'), findsOneWidget);
    });

    testWidgets('the card is capped at 400 px and the form scrolls at 200 % '
        'text', (tester) async {
      await pumpAuthApp(
        tester,
        session: AuthRig().session,
        size: const Size(1280, 420),
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(Card).first).width,
        lessThanOrEqualTo(400),
      );
      await tester.drag(find.byType(Card).first, const Offset(0, -300));
      await tester.pump();
      expect(find.text('Forgot password?').hitTestable(), findsOneWidget);
    });
  });

  testWidgets('the frame fits a 412 x 915 phone at 200 % text', (tester) async {
    await pumpAuthApp(
      tester,
      session: AuthRig().session,
      size: const Size(412, 915),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('Reduce motion'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
  });

  group('Choose your password', () {
    Future<AuthRig> open(WidgetTester tester) async {
      final rig = AuthRig()..challenge();
      await pumpAuthApp(tester, session: rig.session);
      await _signInWith(tester);
      expect(_newPassword, findsOneWidget);
      rig.service.calls.clear();
      return rig;
    }

    Future<void> save(
      WidgetTester tester,
      String password,
      String confirm,
    ) async {
      await typeIn(tester, 'New password', password);
      await typeIn(tester, 'Confirm password', confirm);
      await tester.tap(_mainButton);
      await tester.pumpAndSettle();
    }

    testWidgets('shows the intro, the always visible policy and both '
        'hidden fields', (tester) async {
      await open(tester);
      expect(
        find.text(
          'Your account has a temporary password. Choose a new one to '
          'continue.',
        ),
        findsOneWidget,
      );
      expect(find.text(_policy), findsOneWidget);
      expect(_obscured(tester, 'New password'), isTrue);
      expect(_obscured(tester, 'Confirm password'), isTrue);
      expect(find.text('Save password and sign in'), findsOneWidget);
      expect(find.text('Back to sign in'), findsOneWidget);
    });

    testWidgets('passwords that do not match are caught before sending', (
      tester,
    ) async {
      final rig = await open(tester);
      await save(tester, _strongPassword, 'Other-Horse-9');
      expect(find.text('The passwords do not match.'), findsOneWidget);
      expect(rig.service.calls, isEmpty);
      expect(textOf(tester, 'New password'), isEmpty);
    });

    testWidgets('a password under the policy is caught before sending', (
      tester,
    ) async {
      final rig = await open(tester);
      await save(tester, 'short', 'short');
      // The policy text is the helper and the problem line.
      expect(find.text(_policy), findsNWidgets(2));
      expect(rig.service.calls, isEmpty);
      expect(
        tester
            .widget<TextField>(fieldLabelled('New password'))
            .focusNode!
            .hasFocus,
        isTrue,
      );
    });

    testWidgets('a long password without every character class is sent: the '
        'service judges the classes', (tester) async {
      final rig = await open(tester);
      rig.failsWith('InvalidPasswordException');
      await save(tester, 'alllowercaseletters', 'alllowercaseletters');
      expect(rig.service.targets, ['RespondToAuthChallenge']);
    });

    testWidgets('the service refusing the password shows the policy', (
      tester,
    ) async {
      final rig = await open(tester);
      rig.failsWith('InvalidPasswordException');
      await save(tester, _strongPassword, _strongPassword);
      expect(rig.service.targets, ['RespondToAuthChallenge']);
      expect(find.text(_policy), findsNWidgets(2));
      expect(_newPassword, findsOneWidget);
    });

    testWidgets('the step took too long', (tester) async {
      final rig = await open(tester);
      rig.failsWith('NotAuthorizedException');
      await save(tester, _strongPassword, _strongPassword);
      expect(
        find.text('This step took too long. Sign in again.'),
        findsOneWidget,
      );
    });

    testWidgets('service not reachable', (tester) async {
      final rig = await open(tester);
      rig.service.beforeAnswer = (_) => throw http.ClientException('down');
      await save(tester, _strongPassword, _strongPassword);
      expect(
        find.textContaining('Could not reach the sign-in service'),
        findsOneWidget,
      );
    });

    testWidgets('saving: the action says so and cannot be pressed twice', (
      tester,
    ) async {
      final rig = await open(tester);
      final hold = Completer<void>();
      rig.service.beforeAnswer = (_) => hold.future;
      await typeIn(tester, 'New password', _strongPassword);
      await typeIn(tester, 'Confirm password', _strongPassword);
      await tester.tap(_mainButton);
      await tester.pump();
      expect(find.text('Saving…'), findsOneWidget);
      expect(tester.widget<FilledButton>(_mainButton).onPressed, isNull);
      hold.complete();
      await tester.pumpAndSettle();
      expect(rig.service.calls, hasLength(1));
    });

    testWidgets('success signs in and shows Play', (tester) async {
      await open(tester);
      await save(tester, _strongPassword, _strongPassword);
      expect(_play, findsOneWidget);
      expect(_newPassword, findsNothing);
    });

    testWidgets('Back to sign in discards the step', (tester) async {
      final rig = await open(tester);
      await tester.tap(find.text('Back to sign in'));
      await tester.pumpAndSettle();
      expect(_signIn, findsOneWidget);
      expect(_newPassword, findsNothing);
      expect(rig.session.newPasswordPending, isFalse);
    });
  });

  group('Reset password', () {
    http.Response Function(Call) resetService({
      http.Response? forgot,
      http.Response? confirm,
    }) =>
        (call) => switch (call.target) {
          'ForgotPassword' => forgot ?? json(<String, Object?>{}),
          'ConfirmForgotPassword' => confirm ?? json(<String, Object?>{}),
          _ => json(<String, Object?>{}),
        };

    Future<void> toStepTwo(
      WidgetTester tester, {
      String email = 'a@example.test',
    }) async {
      await typeIn(tester, 'Email', email);
      await tester.tap(_mainButton);
      await tester.pumpAndSettle();
    }

    Future<void> saveNew(
      WidgetTester tester, {
      String code = '123456',
      String password = _strongPassword,
      String confirm = _strongPassword,
    }) async {
      await typeIn(tester, 'Code from the email', code);
      await typeIn(tester, 'New password', password);
      await typeIn(tester, 'Confirm password', confirm);
      await tester.tap(_mainButton);
      await tester.pumpAndSettle();
    }

    testWidgets('step 1: the email, Send code and Back to sign in', (
      tester,
    ) async {
      await pumpAuthApp(
        tester,
        session: AuthRig().session,
        route: '/reset-password',
      );
      expect(_reset, findsOneWidget);
      expect(fieldLabelled('Email'), findsOneWidget);
      expect(find.text('Send code'), findsOneWidget);
      expect(find.text('Back to sign in'), findsOneWidget);
      expect(fieldLabelled('Code from the email'), findsNothing);
    });

    testWidgets('step 1 with an empty email sends nothing and says so', (
      tester,
    ) async {
      final rig = AuthRig();
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await tester.tap(_mainButton);
      await tester.pumpAndSettle();
      expect(rig.service.calls, isEmpty);
      expect(find.text('Fill in every field to continue.'), findsOneWidget);
    });

    testWidgets('a blank code is not sent: message and focus on the code', (
      tester,
    ) async {
      final rig = AuthRig()..handler = resetService();
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      rig.service.calls.clear();
      await saveNew(tester, code: '  ');
      expect(rig.service.calls, isEmpty);
      expect(find.text('Fill in every field to continue.'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(fieldLabelled('Code from the email'))
            .focusNode!
            .hasFocus,
        isTrue,
      );
    });

    testWidgets('step 2 reads the same for an existing and an unknown '
        'account', (tester) async {
      Future<List<String>> texts(String email, http.Response forgot) async {
        final rig = AuthRig()..handler = resetService(forgot: forgot);
        await pumpAuthApp(
          tester,
          session: rig.session,
          route: '/reset-password',
        );
        await toStepTwo(tester, email: email);
        return [
          for (final text in tester.widgetList<Text>(find.byType(Text)))
            (text.data ?? '').replaceAll(email, '<email>'),
        ];
      }

      final known = await texts(
        'known@example.test',
        json(<String, Object?>{}),
      );
      await tester.pumpWidget(const SizedBox());
      final unknown = await texts(
        'nobody@example.test',
        failure('UserNotFoundException'),
      );
      expect(unknown, known);
      expect(
        unknown,
        contains('If an account exists for <email>, we sent a code to it.'),
      );
    });

    testWidgets('the app bar arrow at step 2 goes back to step 1', (
      tester,
    ) async {
      final rig = AuthRig()..handler = resetService();
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(fieldLabelled('Code from the email'), findsNothing);
      expect(fieldLabelled('Email'), findsOneWidget);
      expect(_reset, findsOneWidget);
    });

    testWidgets('Send a new code says that a new code was sent, announced', (
      tester,
    ) async {
      const message = 'A new code was sent.';
      final rig = AuthRig()..handler = resetService();
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      expect(find.text(message), findsNothing);
      await tester.tap(find.text('Send a new code'));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(_liveRegionOf(message), findsOneWidget);
    });

    testWidgets('step 2 says the same thing for every email, with a '
        'one-time-code number field', (tester) async {
      final rig = AuthRig()..handler = resetService();
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester, email: ' nobody@example.test ');
      expect(rig.service.targets, ['ForgotPassword']);
      expect(rig.service.calls.single.body['Username'], 'nobody@example.test');
      expect(
        find.text(
          'If an account exists for nobody@example.test, we sent a code to '
          'it.',
        ),
        findsOneWidget,
      );
      final code = tester.widget<TextField>(
        fieldLabelled('Code from the email'),
      );
      expect(code.autofillHints, [AutofillHints.oneTimeCode]);
      expect(code.keyboardType, TextInputType.number);
      expect(find.text(_policy), findsOneWidget);
      expect(find.text('Save new password'), findsOneWidget);
      expect(find.text('Send a new code'), findsOneWidget);
    });

    testWidgets('too many attempts when sending the code stays on step 1', (
      tester,
    ) async {
      final rig = AuthRig()..failsWith('LimitExceededException');
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      expect(find.text(_tooMany), findsOneWidget);
      expect(fieldLabelled('Code from the email'), findsNothing);
    });

    testWidgets('service not reachable when sending the code', (tester) async {
      final rig = AuthRig()
        ..service.beforeAnswer = (_) => throw http.ClientException('down');
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      expect(
        find.textContaining('Could not reach the sign-in service'),
        findsOneWidget,
      );
    });

    testWidgets('sending: the action says so', (tester) async {
      final rig = AuthRig()..handler = resetService();
      final hold = Completer<void>();
      rig.service.beforeAnswer = (_) => hold.future;
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await typeIn(tester, 'Email', 'a@example.test');
      await tester.tap(_mainButton);
      await tester.pump();
      expect(find.text('Sending…'), findsOneWidget);
      expect(tester.widget<FilledButton>(_mainButton).onPressed, isNull);
      hold.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('wrong code', (tester) async {
      final rig = AuthRig()
        ..handler = resetService(confirm: failure('CodeMismatchException'));
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      await saveNew(tester);
      expect(
        find.text('This code is not correct. Check the email and try again.'),
        findsOneWidget,
      );
      expect(_reset, findsOneWidget);
    });

    testWidgets('code expired', (tester) async {
      final rig = AuthRig()
        ..handler = resetService(confirm: failure('ExpiredCodeException'));
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      await saveNew(tester);
      expect(find.text('This code expired. Send a new code.'), findsOneWidget);
    });

    testWidgets('too many attempts when saving', (tester) async {
      final rig = AuthRig()
        ..handler = resetService(confirm: failure('LimitExceededException'));
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      await saveNew(tester);
      expect(find.text(_tooMany), findsOneWidget);
    });

    testWidgets('password too weak and passwords that do not match are '
        'caught before sending', (tester) async {
      final rig = AuthRig()..handler = resetService();
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      rig.service.calls.clear();

      await saveNew(tester, password: 'short', confirm: 'short');
      expect(find.text(_policy), findsNWidgets(2));
      await saveNew(tester, confirm: 'Other-Horse-9');
      expect(find.text('The passwords do not match.'), findsOneWidget);
      expect(rig.service.calls, isEmpty);
    });

    testWidgets('the service refusing the password shows the policy', (
      tester,
    ) async {
      final rig = AuthRig()
        ..handler = resetService(confirm: failure('InvalidPasswordException'));
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      await saveNew(tester);
      expect(find.text(_policy), findsNWidgets(2));
    });

    testWidgets('success: back to Sign in with the email filled and the '
        'banner', (tester) async {
      final rig = AuthRig()..handler = resetService();
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      await saveNew(tester);
      expect(_signIn, findsOneWidget);
      expect(
        find.text('Password changed. Sign in with your new password.'),
        findsOneWidget,
      );
      expect(textOf(tester, 'Email'), 'a@example.test');
      final confirm = rig.service.calls.last;
      expect(confirm.target, 'ConfirmForgotPassword');
      expect(confirm.body['ConfirmationCode'], '123456');
    });

    testWidgets('Send a new code asks again and keeps step 2', (tester) async {
      final rig = AuthRig()..handler = resetService();
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      await tester.tap(find.text('Send a new code'));
      await tester.pumpAndSettle();
      expect(rig.service.targets, ['ForgotPassword', 'ForgotPassword']);
      expect(fieldLabelled('Code from the email'), findsOneWidget);
    });

    testWidgets('Back from step 2 goes to step 1, then Back leaves for Sign '
        'in; the system Back button does the same', (tester) async {
      final rig = AuthRig()..handler = resetService();
      await pumpAuthApp(tester, session: rig.session, route: '/reset-password');
      await toStepTwo(tester);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(fieldLabelled('Email'), findsOneWidget);
      expect(fieldLabelled('Code from the email'), findsNothing);

      await toStepTwo(tester);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(fieldLabelled('Code from the email'), findsNothing);
      expect(_reset, findsOneWidget);

      await tester.tap(find.text('Back to sign in'));
      await tester.pumpAndSettle();
      expect(_signIn, findsOneWidget);
    });

    testWidgets('a reload starts again at step 1 with a form that is empty', (
      tester,
    ) async {
      await pumpAuthApp(
        tester,
        session: AuthRig().session,
        route: '/reset-password',
      );
      expect(textOf(tester, 'Email'), isEmpty);
    });
  });
}
