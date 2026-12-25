/// Typed success bodies of the seven routes of `docs/openapi.yaml`.
///
/// The timeline, the play settings and the play result reuse the scoring
/// models (same JSON as `docs/scoring.md` sections 14 to 16). Every parser
/// throws [FormatException] on a body that does not have the documented shape;
/// the client turns that into a generic server error.
library;

import '../scoring/models.dart';

/// The plans of an account.
enum Plan {
  free('free'),
  pro('pro'),
  max('max');

  const Plan(this.wire);

  final String wire;

  bool get isPaid => this != free;
}

/// `SongSummary`: a resolved song, without lyrics or timeline.
class SongSummary {
  const SongSummary({
    required this.videoId,
    required this.title,
    required this.artist,
    required this.trackName,
    required this.language,
    required this.durationSeconds,
    required this.lineCount,
    required this.scorableWordCount,
  });

  factory SongSummary.fromJson(Object? json) {
    final map = _object(json, 'song');
    return SongSummary(
      videoId: _videoId(map),
      title: _string(map, 'title'),
      artist: _string(map, 'artist'),
      trackName: _string(map, 'trackName'),
      language: _language(map),
      durationSeconds: _int(map, 'durationSeconds'),
      lineCount: _int(map, 'lineCount'),
      scorableWordCount: _int(map, 'scorableWordCount'),
    );
  }

  final String videoId;
  final String title;
  final String artist;
  final String trackName;

  /// `en` or `es`.
  final String language;
  final int durationSeconds;
  final int lineCount;
  final int scorableWordCount;
}

/// `SessionStarted`: the session id, the timeline and the settings fixed for it.
class SessionStarted {
  const SessionStarted({
    required this.sessionId,
    required this.timeline,
    required this.settings,
  });

  factory SessionStarted.fromJson(Object? json) {
    final map = _object(json, 'session');
    return SessionStarted(
      sessionId: _sessionId(map),
      timeline: timelineFromJson(map['timeline']),
      settings: _settings(map['settings']),
    );
  }

  final String sessionId;
  final Timeline timeline;
  final PlaySettings settings;
}

/// Plays used today.
class PlaysToday {
  const PlaysToday({
    required this.used,
    required this.allowance,
    required this.left,
  });

  final int used;
  final int allowance;
  final int left;
}

/// New-song resolutions left today.
class ResolutionsToday {
  const ResolutionsToday({required this.left, required this.limit});

  final int left;
  final int limit;
}

/// `Account`: plan, expiry, today's counters and the next reset.
class Account {
  const Account({
    required this.plan,
    required this.expiresAt,
    required this.plays,
    required this.resolutions,
    required this.nextResetAt,
  });

  factory Account.fromJson(Object? json) {
    final map = _object(json, 'account');
    final plays = _object(map['plays'], 'plays');
    final resolutions = _object(map['resolutions'], 'resolutions');
    return Account(
      plan: _plan(map['plan']),
      expiresAt: _nullableDate(map, 'expiresAt'),
      plays: PlaysToday(
        used: _int(plays, 'used'),
        allowance: _int(plays, 'allowance'),
        left: _int(plays, 'left'),
      ),
      resolutions: ResolutionsToday(
        left: _int(resolutions, 'left'),
        limit: _int(resolutions, 'limit'),
      ),
      nextResetAt: _date(map, 'nextResetAt'),
    );
  }

  final Plan plan;

  /// End of the paid plan (UTC), null for the free plan.
  final DateTime? expiresAt;
  final PlaysToday plays;
  final ResolutionsToday resolutions;

  /// The next 00:00 UTC.
  final DateTime nextResetAt;
}

/// The status of one history entry.
enum PlayStatus {
  accepted('accepted'),
  rejected('rejected'),
  abandoned('abandoned'),
  expired('expired'),

  /// A status this app version does not know: the entry is kept and shown
  /// neutrally, so a new server status does not blank the history.
  unknown('');

  const PlayStatus(this.wire);

  final String wire;
}

/// `PlayHistoryEntry`: no lyric text and no typed text.
///
/// The score fields are set for an accepted play; [rejectionReason] (the wire
/// value of the reason) for a rejected one.
class PlayHistoryEntry {
  const PlayHistoryEntry({
    required this.startedAt,
    required this.videoId,
    required this.title,
    required this.artist,
    required this.status,
    required this.settings,
    this.rejectionReason,
    this.score,
    this.rank,
    this.accuracyBp,
    this.hitRateBp,
    this.maxCombo,
    this.seeked,
  });

  factory PlayHistoryEntry.fromJson(Object? json) {
    final map = _object(json, 'history entry');
    final rawStatus = map['status'];
    final status = PlayStatus.values.firstWhere(
      (s) => s != PlayStatus.unknown && s.wire == rawStatus,
      orElse: () => PlayStatus.unknown,
    );
    final accepted = status == PlayStatus.accepted;
    // An unknown rank letter leaves the rank empty; the entry is still shown.
    final rank = Rank.values.where((r) => r.wire == map['rank']).firstOrNull;
    if (accepted &&
        (!map.containsKey('rank') ||
            !map.containsKey('score') ||
            !map.containsKey('accuracyBp') ||
            !map.containsKey('hitRateBp') ||
            !map.containsKey('maxCombo') ||
            map['seeked'] is! bool)) {
      throw const FormatException('an accepted play must carry its result');
    }
    final reason = map['reason'];
    if (status == PlayStatus.rejected && reason is! String) {
      throw const FormatException('a rejected play must carry its reason');
    }
    return PlayHistoryEntry(
      startedAt: _date(map, 'startedAt'),
      videoId: _videoId(map),
      title: _string(map, 'title'),
      artist: _string(map, 'artist'),
      status: status,
      settings: _storedSettings(map['settings']),
      rejectionReason: reason is String ? reason : null,
      score: map.containsKey('score') ? _int(map, 'score') : null,
      rank: rank,
      accuracyBp: map.containsKey('accuracyBp')
          ? _int(map, 'accuracyBp')
          : null,
      hitRateBp: map.containsKey('hitRateBp') ? _int(map, 'hitRateBp') : null,
      maxCombo: map.containsKey('maxCombo') ? _int(map, 'maxCombo') : null,
      seeked: map['seeked'] is bool ? map['seeked']! as bool : null,
    );
  }

  final DateTime startedAt;
  final String videoId;
  final String title;
  final String artist;
  final PlayStatus status;
  final PlaySettings settings;

  /// Wire value of the reason of a rejected play (kept as sent).
  final String? rejectionReason;
  final int? score;
  final Rank? rank;
  final int? accuracyBp;
  final int? hitRateBp;
  final int? maxCombo;

  /// True when the play used a seek (the "Jumped" mark).
  final bool? seeked;
}

/// `PlayHistoryPage`: up to 20 entries, the lifetime total and the next token.
class PlayHistoryPage {
  const PlayHistoryPage({
    required this.entries,
    required this.lifetimeTotal,
    this.next,
  });

  factory PlayHistoryPage.fromJson(Object? json) {
    final map = _object(json, 'history page');
    final raw = map['entries'];
    if (raw is! List<Object?> || raw.length > 20) {
      throw const FormatException('entries must be an array of at most 20');
    }
    final next = map['next'];
    if (next != null && (next is! String || next.isEmpty)) {
      throw const FormatException('next must be a non-empty string');
    }
    return PlayHistoryPage(
      entries: List.unmodifiable(raw.map(PlayHistoryEntry.fromJson)),
      lifetimeTotal: _int(map, 'lifetimeTotal'),
      next: next as String?,
    );
  }

  final List<PlayHistoryEntry> entries;
  final int lifetimeTotal;

  /// Continuation token; null on the last page.
  final String? next;
}

/// `VoucherRedeemed`: the paid plan and when it ends.
class VoucherRedeemed {
  const VoucherRedeemed({required this.plan, required this.expiresAt});

  factory VoucherRedeemed.fromJson(Object? json) {
    final map = _object(json, 'voucher');
    final plan = _plan(map['plan']);
    if (!plan.isPaid) throw const FormatException('plan must be pro or max');
    return VoucherRedeemed(plan: plan, expiresAt: _date(map, 'expiresAt'));
  }

  final Plan plan;
  final DateTime expiresAt;
}

/// The five fields of a `VOUCHER_CONFIRMATION_REQUIRED` answer (409).
class VoucherConfirmation {
  const VoucherConfirmation({
    required this.currentPlan,
    required this.currentExpiresAt,
    required this.currentDaysLeft,
    required this.newPlan,
    required this.voucherDays,
  });

  factory VoucherConfirmation.fromJson(Object? json) {
    final map = _object(json, 'confirmation');
    final current = _plan(map['currentPlan']);
    final next = _plan(map['newPlan']);
    if (!current.isPaid || !next.isPaid) {
      throw const FormatException('plans must be pro or max');
    }
    return VoucherConfirmation(
      currentPlan: current,
      currentExpiresAt: _date(map, 'currentExpiresAt'),
      currentDaysLeft: _int(map, 'currentDaysLeft'),
      newPlan: next,
      voucherDays: _positiveInt(map, 'voucherDays'),
    );
  }

  final Plan currentPlan;
  final DateTime currentExpiresAt;

  /// Whole days left of the current plan, rounded down by the server.
  final int currentDaysLeft;
  final Plan newPlan;
  final int voucherDays;
}

// ------------------------------------------------------------------- helpers

Map<String, Object?> _object(Object? value, String what) {
  if (value is! Map<String, Object?>) {
    throw FormatException('$what must be an object');
  }
  return value;
}

String _string(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is! String) throw FormatException('$key must be a string');
  return value;
}

int _int(Map<String, Object?> map, String key) {
  final value = map[key];
  if (!isValidInt(value)) {
    throw FormatException('$key must be a non-negative integer');
  }
  return value! as int;
}

int _positiveInt(Map<String, Object?> map, String key) {
  final value = _int(map, key);
  if (value < 1) throw FormatException('$key must be at least 1');
  return value;
}

final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');
final RegExp _sessionIdPattern = RegExp(r'^[A-Za-z0-9-]{1,64}$');

String _videoId(Map<String, Object?> map) {
  final value = _string(map, 'videoId');
  if (!_videoIdPattern.hasMatch(value)) {
    throw const FormatException('videoId is not a video id');
  }
  return value;
}

String _sessionId(Map<String, Object?> map) {
  final value = _string(map, 'sessionId');
  if (!_sessionIdPattern.hasMatch(value)) {
    throw const FormatException('sessionId is not a session id');
  }
  return value;
}

String _language(Map<String, Object?> map) {
  final value = _string(map, 'language');
  if (value != 'en' && value != 'es') {
    throw const FormatException('language must be en or es');
  }
  return value;
}

/// A date that must be present but may be null.
DateTime? _nullableDate(Map<String, Object?> map, String key) {
  if (!map.containsKey(key)) throw FormatException('$key is missing');
  return map[key] == null ? null : _date(map, key);
}

DateTime _date(Map<String, Object?> map, String key) =>
    DateTime.parse(_string(map, key)).toUtc();

T _byWire<T extends Enum>(
  List<T> values,
  Object? raw,
  String what,
  String Function(T value) wireOf,
) {
  for (final value in values) {
    if (wireOf(value) == raw) return value;
  }
  throw FormatException('$what has an unknown value');
}

Plan _plan(Object? raw) =>
    _byWire(Plan.values, raw, 'plan', (plan) => plan.wire);

/// The settings of a stored play. A play saved before the speed could be chosen
/// has no `speed_pct` and was played at normal speed.
PlaySettings _storedSettings(Object? raw) =>
    _settings(raw is Map<String, Object?> ? {'speed_pct': 100, ...raw} : raw);

PlaySettings _settings(Object? raw) {
  final outcome = parsePlaySettings(raw);
  if (outcome is Accepted<PlaySettings>) return outcome.value;
  throw const FormatException('settings are malformed');
}
