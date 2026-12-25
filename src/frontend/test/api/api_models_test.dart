import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/api/api_models.dart';
import 'package:typeoke_frontend/scoring/models.dart';

import 'api_support.dart';

Map<String, Object?> _entry([Map<String, Object?> extra = const {}]) => {
  'startedAt': '2026-12-13T10:00:00Z',
  'videoId': 'abcdefghijk',
  'title': 'T',
  'artist': 'A',
  'status': 'abandoned',
  'settings': settingsJson,
  ...extra,
};

void main() {
  test('song summary', () {
    final song = SongSummary.fromJson(songJson);
    expect(song.title, 'A song');
    expect(song.language, 'en');
    expect(song.scorableWordCount, 80);
    expect(
      () => SongSummary.fromJson({...songJson, 'lineCount': -1}),
      throwsFormatException,
    );
    expect(() => SongSummary.fromJson(null), throwsFormatException);
    expect(
      () => SongSummary.fromJson({...songJson, 'language': 'fr'}),
      throwsFormatException,
    );
    expect(
      () => SongSummary.fromJson({...songJson, 'videoId': 'bad id'}),
      throwsFormatException,
    );
    expect(
      () => SongSummary.fromJson({...songJson, 'title': 3}),
      throwsFormatException,
    );
  });

  test('session started needs a valid timeline and settings', () {
    final started = SessionStarted.fromJson({
      'sessionId': 's',
      'timeline': timelineJson,
      'settings': settingsJson,
    });
    expect(started.timeline.lines.single.text, 'hi there');
    expect(
      () => SessionStarted.fromJson({
        'sessionId': 's',
        'timeline': timelineJson,
        'settings': {'accent_insensitive': true},
      }),
      throwsFormatException,
    );
  });

  test('a play stored without a speed is read as normal speed, while a new '
      'session must say it', () {
    const old = {'accent_insensitive': true, 'case_insensitive': false};
    expect(
      PlayHistoryEntry.fromJson(_entry({'settings': old})).settings.speedPct,
      100,
    );
    final slow = _entry({
      'settings': {...old, 'speed_pct': 75},
    });
    expect(PlayHistoryEntry.fromJson(slow).settings.speedPct, 75);
    expect(
      () => SessionStarted.fromJson({
        'sessionId': 's',
        'timeline': timelineJson,
        'settings': old,
      }),
      throwsFormatException,
    );
  });

  test('account with and without an expiry', () {
    Map<String, Object?> body(Object? expires) => {
      'plan': expires == null ? 'free' : 'max',
      'expiresAt': expires,
      'plays': {'used': 0, 'allowance': 3, 'left': 3},
      'resolutions': {'left': 1, 'limit': 1},
      'nextResetAt': '2026-12-14T00:00:00+00:00',
    };
    expect(Account.fromJson(body(null)).expiresAt, isNull);
    final paid = Account.fromJson(body('2027-01-01T02:00:00+02:00'));
    expect(paid.plan.isPaid, isTrue);
    expect(paid.expiresAt, DateTime.utc(2027));
    expect(paid.nextResetAt.isUtc, isTrue);
    expect(
      () => Account.fromJson(Map.of(body(null))..remove('expiresAt')),
      throwsFormatException,
    );
    expect(
      () => Account.fromJson({...body(null), 'plan': 'x'}),
      throwsFormatException,
    );
    expect(
      () => Account.fromJson({...body(null), 'nextResetAt': 'soon'}),
      throwsFormatException,
    );
  });

  group('history', () {
    test('accepted entry carries its result', () {
      final entry = PlayHistoryEntry.fromJson(
        _entry({
          'status': 'accepted',
          'score': 100,
          'rank': 'S',
          'accuracyBp': 9500,
          'hitRateBp': 9000,
          'maxCombo': 7,
          'seeked': true,
        }),
      );
      expect(entry.status, PlayStatus.accepted);
      expect(entry.rank, Rank.s);
      expect(entry.seeked, isTrue);
      expect(entry.score, 100);
      expect(entry.startedAt, DateTime.utc(2026, 12, 13, 10));
    });

    test('an accepted entry without its result is invalid', () {
      expect(
        () => PlayHistoryEntry.fromJson(_entry({'status': 'accepted'})),
        throwsFormatException,
      );
    });

    test('rejected entry has a reason and no score', () {
      final entry = PlayHistoryEntry.fromJson(
        _entry({'status': 'rejected', 'reason': 'MALFORMED_EVENT_LOG'}),
      );
      expect(entry.rejectionReason, 'MALFORMED_EVENT_LOG');
      expect(entry.score, isNull);
      expect(
        () => PlayHistoryEntry.fromJson(_entry({'status': 'rejected'})),
        throwsFormatException,
      );
    });

    test('abandoned and expired entries have no score', () {
      for (final status in ['abandoned', 'expired']) {
        final entry = PlayHistoryEntry.fromJson(_entry({'status': status}));
        expect(entry.score, isNull);
        expect(entry.rank, isNull);
      }
    });

    test('an accepted entry needs seeked', () {
      expect(
        () => PlayHistoryEntry.fromJson(
          _entry({
            'status': 'accepted',
            'score': 1,
            'rank': 'S',
            'accuracyBp': 1,
            'hitRateBp': 1,
            'maxCombo': 1,
          }),
        ),
        throwsFormatException,
      );
    });

    test('an unknown status or rank keeps the entry', () {
      final status = PlayHistoryEntry.fromJson(_entry({'status': 'paused'}));
      expect(status.status, PlayStatus.unknown);
      expect(status.title, 'T');
      final rank = PlayHistoryEntry.fromJson(
        _entry({
          'status': 'accepted',
          'score': 1,
          'rank': 'Z',
          'accuracyBp': 1,
          'hitRateBp': 1,
          'maxCombo': 1,
          'seeked': false,
        }),
      );
      expect(rank.status, PlayStatus.accepted);
      expect(rank.rank, isNull);
      final page = PlayHistoryPage.fromJson({
        'entries': [
          _entry({'status': 'paused'}),
          _entry(),
        ],
        'lifetimeTotal': 0,
      });
      expect(page.entries, hasLength(2));
    });

    test('a page has at most 20 entries and valid video ids', () {
      expect(
        () => PlayHistoryPage.fromJson({
          'entries': List.generate(21, (_) => _entry()),
          'lifetimeTotal': 0,
        }),
        throwsFormatException,
      );
      expect(
        () => PlayHistoryEntry.fromJson(_entry({'videoId': 'short'})),
        throwsFormatException,
      );
    });

    test('page with and without a next token', () {
      final last = PlayHistoryPage.fromJson({
        'entries': [_entry()],
        'lifetimeTotal': 5,
      });
      expect(last.next, isNull);
      expect(last.entries, hasLength(1));
      final more = PlayHistoryPage.fromJson({
        'entries': <Object?>[],
        'lifetimeTotal': 0,
        'next': 'tok',
      });
      expect(more.next, 'tok');
      expect(
        () => PlayHistoryPage.fromJson({'entries': 1, 'lifetimeTotal': 0}),
        throwsFormatException,
      );
      expect(
        () => PlayHistoryPage.fromJson({
          'entries': <Object?>[],
          'lifetimeTotal': 0,
          'next': '',
        }),
        throwsFormatException,
      );
    });
  });

  test('voucher redeemed must be a paid plan', () {
    final redeemed = VoucherRedeemed.fromJson({
      'plan': 'pro',
      'expiresAt': '2027-01-01T00:00:00Z',
    });
    expect(redeemed.plan, Plan.pro);
    expect(
      () => VoucherRedeemed.fromJson({
        'plan': 'free',
        'expiresAt': '2027-01-01T00:00:00Z',
      }),
      throwsFormatException,
    );
  });

  test('voucher confirmation needs at least one voucher day', () {
    expect(
      () => VoucherConfirmation.fromJson({
        'currentPlan': 'pro',
        'currentExpiresAt': '2027-01-01T00:00:00Z',
        'currentDaysLeft': 1,
        'newPlan': 'max',
        'voucherDays': 0,
      }),
      throwsFormatException,
    );
  });

  test('voucher confirmation rejects a free plan', () {
    expect(
      () => VoucherConfirmation.fromJson({
        'currentPlan': 'free',
        'currentExpiresAt': '2027-01-01T00:00:00Z',
        'currentDaysLeft': 1,
        'newPlan': 'max',
        'voucherDays': 30,
      }),
      throwsFormatException,
    );
  });
}
