import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/app/app_session.dart';
import 'package:typeoke_frontend/history/history_controller.dart';

import '../support/account_support.dart';
import '../support/history_support.dart';
import '../support/play_support.dart';

Future<(AccountRig, HistoryController)> _setUp() async {
  final rig = await AccountRig.create();
  final controller = HistoryController(
    api: rig.env.client,
    session: rig.session,
  );
  addTearDown(controller.dispose);
  return (rig, controller);
}

Map<String, Object?> _page(String title, {String? next, int total = 100}) =>
    historyBody(
      [
        {
          ...playEntry('aaaaaaaaaaa', title),
          // Each play has its own start time.
          'startedAt': DateTime.utc(
            2026,
            12,
            1,
            0,
            0,
            title.hashCode % 9973,
          ).toIso8601String(),
        },
      ],
      next: next,
      total: total,
    );

List<String> _titles(HistoryController controller) => [
  for (final entry in controller.entries) entry.title,
];

void main() {
  test('the first page gives the total and the plays', () async {
    final (rig, controller) = await _setUp();
    rig.plays = () => jsonReply(historyBody(variedPlays(), next: 'two'));
    expect(controller.state, HistoryState.loading);

    await controller.load();

    expect(controller.state, HistoryState.ready);
    expect(controller.lifetimeTotal, 12480);
    expect(controller.entries, hasLength(4));
    expect(controller.hasMore, isTrue);
    expect(controller.isEmpty, isFalse);
  });

  test('no plays is the empty state, with total 0', () async {
    final (_, controller) = await _setUp();

    await controller.load();

    expect(controller.isEmpty, isTrue);
    expect(controller.lifetimeTotal, 0);
  });

  test('an empty page with a next one is not the empty state', () async {
    final (rig, controller) = await _setUp();
    rig.plays = () => jsonReply(historyBody([], next: 'two'));

    await controller.load();

    expect(controller.isEmpty, isFalse);
    expect(controller.hasMore, isTrue);
  });

  test('a failed first page can be tried again', () async {
    final (rig, controller) = await _setUp();
    rig.plays = () => errorReply('INTERNAL_ERROR', 500);
    await controller.load();
    expect(controller.state, HistoryState.failed);

    rig.plays = () => jsonReply(_page('First'));
    final retry = controller.load();
    expect(controller.state, HistoryState.loading);
    await retry;

    expect(controller.state, HistoryState.ready);
    expect(_titles(controller), ['First']);
  });

  test('load more asks for the next page and adds it', () async {
    final (rig, controller) = await _setUp();
    rig.plays = () => jsonReply(_page('First', next: 'two'));
    await controller.load();
    rig.plays = () => jsonReply(_page('Second', total: 200));

    await controller.loadMore();

    expect(_titles(controller), ['First', 'Second']);
    expect(controller.lifetimeTotal, 200);
    expect(controller.hasMore, isFalse);
    expect(
      rig.callsTo('GET', '/v1/me/plays').last.request.url.queryParameters,
      {'next': 'two'},
    );
    await controller.loadMore();
    expect(rig.callsTo('GET', '/v1/me/plays'), hasLength(2));
  });

  test('a second load more is ignored while one runs', () async {
    final (rig, controller) = await _setUp();
    rig.plays = () => jsonReply(_page('First', next: 'two'));
    await controller.load();

    final first = controller.loadMore();
    expect(controller.loadingMore, isTrue);
    await controller.loadMore();
    await first;

    expect(rig.callsTo('GET', '/v1/me/plays'), hasLength(2));
    expect(controller.loadingMore, isFalse);
  });

  test('a failed next page keeps the rows and can be tried again', () async {
    final (rig, controller) = await _setUp();
    rig.plays = () => jsonReply(_page('First', next: 'two'));
    await controller.load();
    rig.plays = () => errorReply('RATE_LIMITED', 429);

    await controller.loadMore();

    expect(controller.moreFailed, isTrue);
    expect(controller.state, HistoryState.ready);
    expect(_titles(controller), ['First']);
    expect(controller.hasMore, isTrue);

    rig.plays = () => jsonReply(_page('Second'));
    await controller.loadMore();
    expect(controller.moreFailed, isFalse);
    expect(_titles(controller), ['First', 'Second']);
  });

  Map<String, Object?> at(String title, int hour) => {
    ...playEntry('aaaaaaaaaaa', title),
    'startedAt': DateTime.utc(2026, 12, 1, hour).toIso8601String(),
  };

  test(
    'loading again keeps the loaded pages under the new first one',
    () async {
      final (rig, controller) = await _setUp();
      rig.plays = () =>
          jsonReply(historyBody([at('B', 9), at('C', 8)], next: 'two'));
      await controller.load();
      rig.plays = () => jsonReply(historyBody([at('D', 7)], next: 'three'));
      await controller.loadMore();
      rig.plays = () =>
          jsonReply(historyBody([at('A', 10), at('B', 9)], next: 'new-two'));

      await controller.load();

      expect(_titles(controller), ['A', 'B', 'C', 'D']);
      rig.plays = () => jsonReply(historyBody([at('E', 6)]));
      await controller.loadMore();
      expect(
        rig.callsTo('GET', '/v1/me/plays').last.request.url.queryParameters,
        {'next': 'three'},
      );
    },
  );

  test('a first page that ends where the list ends takes its token', () async {
    final (rig, controller) = await _setUp();
    rig.plays = () => jsonReply(historyBody([at('B', 9)], next: 'two'));
    await controller.load();
    rig.plays = () =>
        jsonReply(historyBody([at('A', 10), at('B', 9)], next: 'new'));

    await controller.load();
    rig.plays = () => jsonReply(historyBody([at('C', 8)]));
    await controller.loadMore();

    expect(_titles(controller), ['A', 'B', 'C']);
    expect(
      rig.callsTo('GET', '/v1/me/plays').last.request.url.queryParameters,
      {'next': 'new'},
    );
  });

  test('a first page apart from the list replaces it and drops a late next '
      'page', () async {
    final (rig, controller) = await _setUp();
    rig.plays = () => jsonReply(_page('Old', next: 'two'));
    await controller.load();
    final gate = Completer<void>();
    rig.gate = gate.future;
    rig.plays = () => jsonReply(_page('New', next: 'two'));

    final more = controller.loadMore();
    final reload = controller.load();
    expect(_titles(controller), ['Old']);
    gate.complete();
    await Future.wait([more, reload]);

    expect(_titles(controller), ['New']);
    expect(controller.loadingMore, isFalse);
  });

  test('a failed reload keeps the list on screen and says so', () async {
    final (rig, controller) = await _setUp();
    rig.plays = () => jsonReply(_page('First'));
    await controller.load();
    rig.plays = () => errorReply('INTERNAL_ERROR', 500);

    await controller.load();

    expect(controller.state, HistoryState.ready);
    expect(controller.refreshFailed, isTrue);
    expect(_titles(controller), ['First']);

    rig.plays = () => jsonReply(_page('Second'));
    final retry = controller.load();
    expect(controller.refreshing, isTrue);
    await retry;
    expect(controller.refreshing, isFalse);
    expect(controller.refreshFailed, isFalse);
  });

  test('an ended session goes to Sign in, on either page', () async {
    for (final onNextPage in [false, true]) {
      final (rig, controller) = await _setUp();
      rig.plays = () => jsonReply(_page('First', next: 'two'));
      if (onNextPage) await controller.load();
      rig.env.refuseRefresh = true;
      rig.plays = () => errorReply('UNAUTHENTICATED', 401);

      await (onNextPage ? controller.loadMore() : controller.load());

      expect(rig.session.signedIn, isFalse);
      expect(rig.session.notice, SignInNotice.expired);
      expect(controller.moreFailed, isFalse);
      expect(controller.state, isNot(HistoryState.failed));
    }
  });
}
