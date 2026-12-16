import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/auth/auth_controller.dart';
import 'package:typeoke_frontend/auth/auth_errors.dart';

import '../support/app_support.dart';

void main() {
  group('restoring a reloaded tab', () {
    test(
      'without a stored token nothing is sent and the player is out',
      () async {
        final rig = SessionRig(status: SessionStatus.restoring);
        await rig.session.restore();
        expect(rig.session.status, SessionStatus.signedOut);
        expect(rig.service.calls, isEmpty);
      },
    );

    test('a token the service accepts signs the player in', () async {
      final rig = SessionRig(
        status: SessionStatus.restoring,
        storedRefreshToken: 'refresh-1',
      );
      await rig.session.restore();
      expect(rig.session.signedIn, isTrue);
    });

    test('a token the service refuses leaves the player signed out', () async {
      final rig = SessionRig(
        status: SessionStatus.restoring,
        storedRefreshToken: 'refresh-1',
        refreshWorks: false,
      );
      await rig.session.restore();
      expect(rig.session.status, SessionStatus.signedOut);
      expect(rig.storage.value, isNull);
    });

    test('an unexpected failure ends in signed out, not in loading', () async {
      final rig = SessionRig(
        status: SessionStatus.restoring,
        storedRefreshToken: 'refresh-1',
      );
      rig.service.beforeAnswer = (_) async => throw StateError('broken');
      await rig.session.restore();
      expect(rig.session.status, SessionStatus.signedOut);
    });

    test('it runs only while the session is being restored', () async {
      final rig = SessionRig(storedRefreshToken: 'refresh-1');
      await rig.session.restore();
      expect(rig.session.status, SessionStatus.signedOut);
      expect(rig.service.calls, isEmpty);
    });
  });

  group('signing in and out', () {
    test('a sign-in signs the player in and tells the listeners', () async {
      final rig = SessionRig();
      var heard = 0;
      rig.session.addListener(() => heard++);
      expect(
        await rig.session.signIn('a@example.test', 'pw'),
        SignInStep.signedIn,
      );
      expect(rig.session.signedIn, isTrue);
      expect(rig.session.newPasswordPending, isFalse);
      expect(heard, 1);
    });

    test('a refused sign-in leaves the session as it was', () async {
      final rig = SessionRig();
      rig.service.beforeAnswer = (_) async =>
          throw const AuthException(AuthOutcome.wrongCredentials);
      await expectLater(
        rig.session.signIn('a@example.test', 'pw'),
        throwsA(isA<AuthException>()),
      );
      expect(rig.session.status, SessionStatus.signedOut);
    });

    test(
      'the challenge keeps the player out until the password is set',
      () async {
        final rig = SessionRig(challenge: true);
        expect(
          await rig.session.signIn('a@example.test', 'temporary'),
          SignInStep.newPasswordRequired,
        );
        expect(rig.session.signedIn, isFalse);
        expect(rig.session.newPasswordPending, isTrue);

        await rig.session.completeNewPassword('NewPassw0rd!x');
        expect(rig.session.signedIn, isTrue);
        expect(rig.session.newPasswordPending, isFalse);
      },
    );

    test('going back discards the step, once', () async {
      final rig = SessionRig(challenge: true);
      await rig.session.signIn('a@example.test', 'temporary');
      var heard = 0;
      rig.session.addListener(() => heard++);
      rig.session.discardNewPasswordStep();
      rig.session.discardNewPasswordStep();
      expect(rig.session.newPasswordPending, isFalse);
      expect(heard, 1);
    });

    test('signing out clears the stored token and revokes it', () async {
      final rig = SessionRig();
      await rig.session.signIn('a@example.test', 'pw');
      expect(rig.storage.value, 'refresh-1');
      await rig.session.signOut();
      expect(rig.session.status, SessionStatus.signedOut);
      expect(rig.storage.value, isNull);
      expect(rig.service.targets, contains('RevokeToken'));
    });

    test('a deleted account ends the session the same way', () async {
      final rig = SessionRig();
      await rig.session.signIn('a@example.test', 'pw');
      await rig.session.accountDeleted();
      expect(rig.session.status, SessionStatus.signedOut);
      expect(rig.storage.value, isNull);
    });

    test(
      'an expired session shows its banner and tells the listeners',
      () async {
        final rig = SessionRig();
        await rig.session.signIn('a@example.test', 'pw');
        var heard = 0;
        rig.session.addListener(() => heard++);
        rig.session.expire();
        expect(rig.session.status, SessionStatus.signedOut);
        expect(rig.session.notice, SignInNotice.expired);
        expect(heard, 1);
      },
    );
  });
}
