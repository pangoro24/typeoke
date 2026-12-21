import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:typeoke_frontend/app/app_session.dart';

import '../api/api_support.dart';
import '../auth/auth_support.dart';

/// The expiry of the paid plans of the tests: 30 days after [start].
final DateTime planEnd = start.add(const Duration(days: 30));

/// The next reset the fake API reports.
final DateTime nextReset = DateTime.utc(2026, 12, 14);

/// The body of `GET /v1/me`.
Map<String, Object?> accountBody({
  String plan = 'free',
  DateTime? expiresAt,
  int used = 1,
  int allowance = 3,
  int songsLeft = 7,
  int songLimit = 10,
}) => {
  'plan': plan,
  'expiresAt': expiresAt?.toIso8601String(),
  'plays': {
    'used': used,
    'allowance': allowance,
    'left': (allowance - used).clamp(0, allowance),
  },
  'resolutions': {'left': songsLeft, 'limit': songLimit},
  'nextResetAt': nextReset.toIso8601String(),
};

/// The body of a `VOUCHER_CONFIRMATION_REQUIRED` answer.
Map<String, Object?> confirmationBody({
  String currentPlan = 'pro',
  int daysLeft = 12,
  String newPlan = 'max',
  int voucherDays = 30,
}) => {
  'code': 'VOUCHER_CONFIRMATION_REQUIRED',
  'message': 'generic text',
  'currentPlan': currentPlan,
  'currentExpiresAt': start.add(Duration(days: daysLeft)).toIso8601String(),
  'currentDaysLeft': daysLeft,
  'newPlan': newPlan,
  'voucherDays': voucherDays,
};

http.Response jsonReply(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

http.Response errorReply(String code, int status) =>
    jsonReply({'code': code, 'message': 'generic text'}, status);

/// A signed-in session whose API answers from scripted values.
class AccountRig {
  AccountRig._(this.env, this.session);

  static Future<AccountRig> create() async {
    final env = await ApiEnv.create();
    final rig = AccountRig._(
      env,
      AppSession(auth: env.controller, initialStatus: SessionStatus.signedIn),
    );
    env.respond = rig._answer;
    return rig;
  }

  final ApiEnv env;
  final AppSession session;

  /// What `GET /v1/me` answers; a test replaces it.
  http.Response Function() account = () => jsonReply(accountBody());

  /// What `POST /v1/me/vouchers` answers for a request.
  http.Response Function(ApiCall call) voucher = (_) =>
      jsonReply({'plan': 'pro', 'expiresAt': planEnd.toIso8601String()});

  /// What `GET /v1/me/plays` answers.
  http.Response Function() plays = () =>
      jsonReply({'entries': <Object?>[], 'lifetimeTotal': 0, 'next': null});

  /// What `POST /v1/songs/resolve` answers.
  http.Response Function() resolve = () => jsonReply(songJson);

  /// What `POST /v1/sessions` answers for a request; it may take its time.
  FutureOr<http.Response> Function(ApiCall call) startSession = (_) =>
      jsonReply({
        'sessionId': 'session-1',
        'timeline': timelineJson,
        'settings': settingsJson,
      });

  /// What `POST /v1/sessions/session-1/finish` answers for a request.
  FutureOr<http.Response> Function(ApiCall call) finish = (_) =>
      jsonReply(resultJson);

  /// What `DELETE /v1/me` answers.
  http.Response Function() delete = () => jsonReply(<String, Object?>{});

  /// Holds each answer back until this future completes, when set.
  Future<void>? gate;

  Future<http.Response> _answer(ApiCall call) async {
    await gate;
    final path = call.request.url.path;
    final method = call.request.method;
    if (method == 'GET' && path == '/v1/me') return account();
    if (method == 'GET' && path == '/v1/me/plays') return plays();
    if (method == 'POST' && path == '/v1/songs/resolve') return resolve();
    if (method == 'POST' && path == '/v1/sessions') return startSession(call);
    if (method == 'POST' && path == '/v1/sessions/session-1/finish') {
      return finish(call);
    }
    if (method == 'POST' && path == '/v1/me/vouchers') return voucher(call);
    if (method == 'DELETE' && path == '/v1/me') return delete();
    throw StateError('unexpected request $method $path');
  }

  List<ApiCall> callsTo(String method, String path) => [
    for (final call in env.calls)
      if (call.request.method == method && call.request.url.path == path) call,
  ];
}

/// [time] as the player's clock shows it in English ("7:00 PM").
String clockText(DateTime time, [String locale = 'en']) =>
    DateFormat.jm(locale).format(time.toLocal());

/// [date] as the player's calendar shows it in English ("Jan 12, 2027").
String dateText(DateTime date, [String locale = 'en']) =>
    DateFormat.yMMMd(locale).format(date.toLocal());
