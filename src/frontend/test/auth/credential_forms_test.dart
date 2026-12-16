import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/auth/auth_errors.dart';
import 'package:typeoke_frontend/auth/credential_forms.dart';

import '../auth/auth_support.dart';
import '../support/auth_screens_support.dart';

void main() {
  group('meetsPasswordLength', () {
    test('only the length is checked; the classes are left to the service', () {
      expect(meetsPasswordLength('a' * 12), isTrue);
      expect(meetsPasswordLength('a' * 11), isFalse);
      expect(meetsPasswordLength(''), isFalse);
    });
  });

  group('SignInForm', () {
    test('a failed sign-in keeps the outcome and ends busy', () async {
      final rig = AuthRig()..failsWith('NotAuthorizedException');
      final form = SignInForm(rig.session);
      final result = await form.submit(' a@example.test ', 'pw');
      expect(result, SignInResult.failed);
      expect(form.outcome, AuthOutcome.wrongCredentials);
      expect(form.busy, isFalse);
      expect(
        rig.service.calls.single.body.toString(),
        contains('a@example.test'),
      );
      form.clearProblem();
      expect(form.hasProblem, isFalse);
    });

    test('a reset-required answer hands the email to Reset password', () async {
      final rig = AuthRig()
        ..handler = (call) => call.target == 'InitiateAuth'
            ? failure('PasswordResetRequiredException')
            : json(<String, Object?>{});
      final form = SignInForm(rig.session);
      expect(
        await form.submit('a@example.test', 'pw'),
        SignInResult.resetRequired,
      );
      expect(form.outcome, isNull);
      expect(rig.session.takeResetStart()?.email, 'a@example.test');
      expect(rig.session.takeResetStart(), isNull);
    });

    test('a working sign-in leaves the form without a problem', () async {
      final rig = AuthRig()..signInWorks();
      final form = SignInForm(rig.session);
      expect(await form.submit('a@example.test', 'pw'), SignInResult.signedIn);
      expect(rig.session.status, SessionStatus.signedIn);
    });
  });

  group('ResetForm', () {
    test('starts at step 2 when the service already sent the code', () {
      final form = ResetForm(
        AuthRig().session,
        start: const ResetStart('a@example.test'),
      );
      expect(form.step, 2);
      expect(form.requiredByService, isTrue);
      expect(form.email, 'a@example.test');
    });
  });
}
