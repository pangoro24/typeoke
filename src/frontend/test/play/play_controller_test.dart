import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:typeoke_frontend/api/api_errors.dart';
import 'package:typeoke_frontend/api/api_models.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/play/play_controller.dart';

import '../api/api_support.dart';
import '../auth/auth_support.dart';
import '../support/account_support.dart';

const _link = 'https://youtu.be/abcdefghijk';
const _resolvePath = '/v1/songs/resolve';

Map<String, Object?> _entry(
  String videoId, {
  String status = 'accepted',
  int score = 1000,
}) => {
  'startedAt': start.toIso8601String(),
  'videoId': videoId,
  'title': 'Title $videoId',
  'artist': 'An artist',
  'status': status,
  'settings': settingsJson,
  if (status == 'rejected') 'reason': 'NON_MONOTONIC_TIME',
  if (status == 'accepted') ...{
    'score': score,
    'rank': 'A',
    'accuracyBp': 9000,
    'hitRateBp': 8000,
    'maxCombo': 5,
    'seeked': false,
  },
};

/// The video id of the nth song of the history.
String _id(int n) => 'song${'$n'.padLeft(7, '0')}';

/// A signed-in session whose API answers from scripted values.
class _Rig {
  _Rig._(this.env, this.session) {
    controller = PlayController(
      api: env.client,
      session: session,
      clock: () => now,
    );
  }

  static Future<_Rig> create() async {
    final env = await ApiEnv.create();
    final rig = _Rig._(
      env,
      AppSession(auth: env.controller, initialStatus: SessionStatus.signedIn),
    );
    env.respond = rig._answer;
    return rig;
  }

  final ApiEnv env;
  final AppSession session;
  late final PlayController controller;
  DateTime now = start;

  http.Response Function() account = () => jsonReply(accountBody());
  http.Response Function() resolve = () => jsonReply(songJson);
  List<Map<String, Object?>> entries = [];
  http.Response Function()? history;

  /// Holds the next answer of a route back until the future completes.
  final Map<String, Future<void>> gates = {};

  Future<http.Response> _answer(ApiCall call) async {
    final path = call.request.url.path;
    final reply = switch (path) {
      '/v1/me' => account(),
      _resolvePath => resolve(),
      '/v1/me/plays' =>
        history?.call() ??
            jsonReply({'entries': entries, 'lifetimeTotal': 0, 'next': null}),
      _ => throw StateError('unexpected request $path'),
    };
    await gates.remove(path);
    return reply;
  }

  int callsTo(String path) =>
      env.calls.where((c) => c.request.url.path == path).length;

  Future<void> check([String link = _link]) {
    controller.editLink(link);
    return controller.check();
  }

  ApiErrorCode get refusal => (controller.answer! as SongRefused).code;

  /// Makes the API and the sign-in service refuse the session.
  void endSession() {
    env.refuseRefresh = true;
    env.respond = (_) async => errorReply('UNAUTHENTICATED', 401);
  }
}

void main() {
  group('opening Play', () {
    test('loads the summary and the recent songs', () async {
      final rig = await _Rig.create();
      rig.entries = [_entry(_id(1))];
      expect(rig.controller.recentState, RecentState.loading);
      expect(rig.controller.answer, isNull);
      expect(rig.controller.link, isEmpty);
      await rig.controller.load();
      expect(rig.controller.recentState, RecentState.ready);
      expect(rig.controller.account!.resolutions.left, 7);
      expect(rig.controller.newSongLimitReached, isFalse);
      expect(rig.controller.resetsAt, nextReset.toLocal());
      expect(rig.controller.recent.single.title, 'Title ${_id(1)}');
    });

    test('shows the last play of up to 10 distinct songs', () async {
      final rig = await _Rig.create();
      rig.entries = [
        _entry(_id(0), status: 'rejected'),
        _entry(_id(1), score: 700),
        _entry(_id(1), score: 900),
        _entry(_id(0), score: 500),
        _entry(_id(2), status: 'abandoned'),
        _entry(_id(3), status: 'expired'),
        for (var i = 4; i < 14; i++) _entry(_id(i)),
      ];
      await rig.controller.load();
      final recent = rig.controller.recent;
      expect(recent.map((s) => s.videoId), [
        for (var i = 0; i < 10; i++) _id(i),
      ]);
      expect((recent[0].status, recent[0].score), (PlayStatus.rejected, null));
      expect((recent[1].status, recent[1].score), (PlayStatus.accepted, 700));
      expect(recent[2].status, PlayStatus.abandoned);
      expect(recent[3].status, PlayStatus.expired);
    });

    test('a history without plays is ready and empty', () async {
      final rig = await _Rig.create();
      await rig.controller.load();
      expect(rig.controller.recentState, RecentState.ready);
      expect(rig.controller.recent, isEmpty);
    });

    test('a history failure leaves the link working and Retry loads', () async {
      final rig = await _Rig.create();
      rig.history = () => errorReply('INTERNAL_ERROR', 500);
      await rig.controller.load();
      expect(rig.controller.recentState, RecentState.failed);
      await rig.check();
      expect(rig.controller.answer, isA<SongReady>());

      rig.history = null;
      rig.entries = [_entry(_id(1))];
      final retry = rig.controller.loadRecent();
      expect(rig.controller.recentState, RecentState.loading);
      await retry;
      expect(rig.controller.recentState, RecentState.ready);
      expect(rig.controller.recent, hasLength(1));
    });

    test('a later failure keeps the rows already shown', () async {
      final rig = await _Rig.create();
      rig.entries = [_entry(_id(1))];
      await rig.controller.load();
      rig.history = () => errorReply('INTERNAL_ERROR', 500);
      await rig.controller.load();
      expect(rig.controller.recentState, RecentState.ready);
      expect(rig.controller.recent, hasLength(1));
    });

    test('a summary failure is told and cleared by the next load', () async {
      final rig = await _Rig.create();
      rig.account = () => errorReply('PLAN_UNAVAILABLE', 503);
      await rig.controller.load();
      expect(rig.controller.accountProblem, ApiErrorCode.planUnavailable);
      expect(rig.controller.account, isNull);
      await rig.check();
      expect(rig.controller.canPlay, isTrue);

      rig.account = () => jsonReply(accountBody());
      await rig.controller.load();
      expect(rig.controller.accountProblem, isNull);
      expect(rig.controller.account, isNotNull);
    });
  });

  group('answers out of order', () {
    test('an older summary does not replace a newer one', () async {
      final rig = await _Rig.create();
      final gate = Completer<void>();
      rig.gates['/v1/me'] = gate.future;
      final older = rig.controller.load();
      await pumpEventQueue();
      rig.account = () => jsonReply(accountBody(songsLeft: 2));
      await rig.controller.load();
      gate.complete();
      await older;
      expect(rig.controller.account!.resolutions.left, 2);
    });

    test('an older history does not replace a newer one', () async {
      final rig = await _Rig.create();
      final gate = Completer<void>();
      rig.gates['/v1/me/plays'] = gate.future;
      rig.entries = [_entry(_id(1))];
      final older = rig.controller.loadRecent();
      await pumpEventQueue();
      rig.entries = [_entry(_id(2))];
      await rig.controller.loadRecent();
      gate.complete();
      await older;
      expect(rig.controller.recent.single.videoId, _id(2));
    });
  });

  group('checking a link', () {
    test('a link outside the allow-list is refused without a call', () async {
      final rig = await _Rig.create();
      await rig.check('https://example.com/watch?v=abcdefghijk');
      expect(rig.refusal, ApiErrorCode.invalidUrl);
      expect(rig.controller.link, 'https://example.com/watch?v=abcdefghijk');
      expect(rig.env.calls, isEmpty);
    });

    test('an address with an invalid video id is told as a bad link', () async {
      final rig = await _Rig.create();
      rig.controller.showInvalidLink();
      expect(rig.refusal, ApiErrorCode.invalidUrl);
      expect(rig.env.calls, isEmpty);
    });

    test('a second check is ignored while one is running', () async {
      final rig = await _Rig.create();
      final gate = Completer<void>();
      rig.gates[_resolvePath] = gate.future;
      final first = rig.check();
      expect(rig.controller.checking, isTrue);
      expect(rig.controller.checkingRecentId, isNull);
      await rig.controller.check();
      expect(await rig.controller.openRecent(_id(1)), isNull);
      gate.complete();
      await first;
      expect(rig.controller.checking, isFalse);
      expect(rig.callsTo(_resolvePath), 1);
    });

    test('a ready song has plays left and a fresh summary', () async {
      final rig = await _Rig.create();
      await rig.controller.load();
      rig.account = () => jsonReply(accountBody(songsLeft: 6));
      await rig.check();
      final song = (rig.controller.answer! as SongReady).song;
      expect(song.videoId, 'abcdefghijk');
      expect(rig.env.calls[rig.env.calls.length - 2].body, {'url': _link});
      expect(rig.controller.account!.resolutions.left, 6);
      expect(rig.controller.account!.plays.left, 2);
      expect(rig.controller.noPlaysLeft, isFalse);
      expect(rig.controller.canPlay, isTrue);
    });

    test('a ready song cannot be played with no plays left', () async {
      final rig = await _Rig.create();
      rig.account = () => jsonReply(accountBody(used: 3));
      await rig.controller.load();
      await rig.check();
      expect(rig.controller.answer, isA<SongReady>());
      expect(rig.controller.noPlaysLeft, isTrue);
      expect(rig.controller.canPlay, isFalse);
      expect(rig.controller.resetsAt, nextReset.toLocal());
    });

    test('spaces around a pasted link are not sent', () async {
      final rig = await _Rig.create();
      await rig.check('  $_link ');
      expect(rig.controller.answer, isA<SongReady>());
      expect(rig.env.calls.first.body, {'url': _link});
      expect(rig.controller.link, '  $_link ');

      await rig.check('https://youtu.be/abcde fghijk');
      expect(rig.refusal, ApiErrorCode.invalidUrl);
      expect(rig.callsTo(_resolvePath), 1);
    });

    test('counters of the day before do not keep Play disabled', () async {
      final rig = await _Rig.create();
      rig.account = () => jsonReply(accountBody(used: 3, songsLeft: 0));
      await rig.controller.load();
      await rig.check();
      expect(rig.controller.canPlay, isFalse);
      expect(rig.controller.newSongLimitReached, isTrue);

      rig.now = nextReset;
      expect(rig.controller.noPlaysLeft, isFalse);
      expect(rig.controller.newSongLimitReached, isFalse);
      expect(rig.controller.canPlay, isTrue);
    });

    const refusals = {
      'VIDEO_NOT_FOUND': 404,
      'NOT_EMBEDDABLE': 422,
      'TOO_LONG': 422,
      'NO_SYNCED_LYRICS': 422,
      'UNSUPPORTED_LANGUAGE': 422,
      'NOT_A_SONG': 422,
      'SONG_NOT_IDENTIFIED': 422,
      'RESOLVE_LIMIT': 429,
      'UPSTREAM_UNAVAILABLE': 503,
      'PLAN_UNAVAILABLE': 503,
      'INVALID_URL': 400,
    };
    for (final MapEntry(key: wire, value: status) in refusals.entries) {
      test('$wire is told and the link is kept', () async {
        final rig = await _Rig.create();
        rig.resolve = () => errorReply(wire, status);
        await rig.check();
        expect(rig.refusal, ApiErrorCode.fromWire(wire));
        expect(rig.controller.link, _link);
        expect(rig.controller.canPlay, isFalse);
        expect(rig.controller.checking, isFalse);
      });
    }

    test('no answer from the server is told as unreachable', () async {
      final rig = await _Rig.create();
      rig.resolve = () => throw http.ClientException('down');
      await rig.check();
      expect(rig.refusal, ApiErrorCode.unreachable);
    });

    test('the new-song limit is known from the summary', () async {
      final rig = await _Rig.create();
      rig.account = () => jsonReply(accountBody(songsLeft: 0));
      await rig.controller.load();
      expect(rig.controller.newSongLimitReached, isTrue);
    });

    test('editing the link hides the old answer', () async {
      final rig = await _Rig.create();
      await rig.check();
      rig.controller.editLink(_link);
      expect(rig.controller.answer, isA<SongReady>());
      rig.controller.editLink('${_link}x');
      expect(rig.controller.answer, isNull);
    });

    test('an answer for an edited link is not shown', () async {
      final rig = await _Rig.create();
      final gate = Completer<void>();
      rig.gates[_resolvePath] = gate.future;
      final running = rig.check();
      rig.controller.editLink('https://youtu.be/kjihgfedcba');
      expect(rig.controller.checking, isTrue);
      gate.complete();
      await running;
      expect(rig.controller.checking, isFalse);
      expect(rig.controller.answer, isNull);
    });
  });

  group('opening a recent song', () {
    test('checks it and hands it over without changing the field', () async {
      final rig = await _Rig.create();
      final gate = Completer<void>();
      rig.gates[_resolvePath] = gate.future;
      rig.controller.editLink('typed');
      final opening = rig.controller.openRecent(_id(1));
      expect(rig.controller.checkingRecentId, _id(1));
      gate.complete();
      expect((await opening)!.videoId, 'abcdefghijk');
      expect(rig.env.calls.single.body, {'url': 'https://youtu.be/${_id(1)}'});
      expect(rig.controller.link, 'typed');
      expect(rig.controller.answer, isNull);
      expect(rig.controller.checkingRecentId, isNull);
    });

    test('a refusal is told on the screen with a fresh summary', () async {
      final rig = await _Rig.create();
      await rig.controller.load();
      rig.account = () => jsonReply(accountBody(songsLeft: 6));
      rig.resolve = () => errorReply('VIDEO_NOT_FOUND', 404);
      expect(await rig.controller.openRecent(_id(1)), isNull);
      expect(rig.refusal, ApiErrorCode.videoNotFound);
      expect(rig.controller.account!.resolutions.left, 6);
    });
  });

  group('the end of the session', () {
    test('while opening Play goes to Sign in', () async {
      final rig = await _Rig.create();
      rig.endSession();
      await rig.controller.load();
      expect(rig.session.signedIn, isFalse);
      expect(rig.session.notice, SignInNotice.expired);
      expect(rig.controller.recentState, isNot(RecentState.failed));
      expect(rig.controller.accountProblem, isNull);
    });

    test('while checking goes to Sign in without a refusal', () async {
      final rig = await _Rig.create();
      rig.endSession();
      await rig.check();
      expect(rig.session.signedIn, isFalse);
      expect(rig.controller.answer, isNull);
      expect(rig.controller.checking, isFalse);
      expect(rig.callsTo('/v1/me'), 0);
    });

    test('after a sign-out keeps the sign-out banner', () async {
      final rig = await _Rig.create();
      rig.resolve = () => errorReply('UNAUTHENTICATED', 401);
      final gate = Completer<void>();
      rig.gates[_resolvePath] = gate.future;
      final running = rig.check();
      await pumpEventQueue();
      await rig.session.signOut();
      gate.complete();
      await running;
      expect(rig.session.notice, SignInNotice.signedOut);
      expect(rig.controller.answer, isNull);
    });

    test('a refresh that only fails keeps the player signed in', () async {
      final rig = await _Rig.create();
      rig.env.service.beforeAnswer = (_) async =>
          throw http.ClientException('down');
      rig.env.clock.advance(const Duration(minutes: 10));
      await rig.check();
      expect(rig.session.signedIn, isTrue);
      expect(rig.refusal, ApiErrorCode.unreachable);
    });
  });

  test('an answer that arrives after dispose is ignored', () async {
    final rig = await _Rig.create();
    final gate = Completer<void>();
    rig.gates[_resolvePath] = gate.future;
    final running = rig.check();
    rig.controller.dispose();
    gate.complete();
    await running;
  });
}
