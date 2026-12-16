/// The simulated server of development builds (requirement 15.6, A24, threat
/// model F10, plan Round 1 Q2).
///
/// It is an `http.Client` that answers the wire formats of the Cognito public
/// endpoint and of the Typeoke API from canned data, so the real
/// `CognitoClient`, `AuthController` and `ApiClient` run unchanged on top of
/// it. The scenario decides what it answers ([SimulatedScenario]). Songs come
/// from the fixtures packaged with the app.
///
/// Only code behind `if (developmentBuild)` may create it; a release build
/// does not reference this file, so the compiler removes it, and task 8.6
/// searches the release output for [simulatedServerMarker]. Nothing here is a
/// real account, address or credential.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../auth/auth_controller.dart';
import '../fixtures/fixture_loader.dart';
import '../scoring/models.dart';
import 'simulated_scenarios.dart';

/// Text that exists only in development code. Task 8.6 fails the release
/// build if `main.dart.js` contains it.
const String simulatedServerMarker = 'typeoke-simulated-server-7f3a9c';

const String _clientId = 'simclient';
const String _apiBaseUrl = 'https://api.simulated.invalid';
const String _renewal = 'sim-renewal';
const String _challengeId = 'sim-challenge';
const int _historyPageSize = 20;
const int _historyEntries = 25;

const Map<String, int> _refusalStatus = {
  'INVALID_URL': 400,
  'VIDEO_NOT_FOUND': 404,
  'NOT_EMBEDDABLE': 422,
  'TOO_LONG': 422,
  'NO_SYNCED_LYRICS': 422,
  'UNSUPPORTED_LANGUAGE': 422,
  'NOT_A_SONG': 422,
  'SONG_NOT_IDENTIFIED': 422,
  'UPSTREAM_UNAVAILABLE': 503,
  'RESOLVE_LIMIT': 429,
};

final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');
final RegExp _sessionIdPattern = RegExp(r'^[A-Za-z0-9-]{1,64}$');

class _Reply {
  const _Reply(this.status, this.body);

  final int status;
  final Object body;
}

/// Answers Cognito and API requests from canned data.
class SimulatedServer extends http.BaseClient {
  SimulatedServer({
    required List<Song> songs,
    required this.clock,
    this.latency = Duration.zero,
    SimulatedScenario initialScenario = SimulatedScenario.freePlaysLeft,
  }) : _songs = List.unmodifiable(songs),
       _scenario = initialScenario {
    _reset();
  }

  /// The time source (injected so tests control it).
  final Clock clock;

  /// How long every answer is held back, so the "checking" and "signing in"
  /// states can be seen. Zero by default.
  final Duration latency;

  final List<Song> _songs;

  SimulatedScenario _scenario;

  String _plan = 'free';
  DateTime? _planExpiresAt;
  int _allowance = 3;
  int _playsUsed = 0;
  int _finishCalls = 0;
  int _deleteCalls = 0;
  int _tokens = 0;
  int _sessions = 0;
  bool _challengeDone = false;
  bool _expiryDone = false;
  bool _sessionRevoked = false;
  final Set<String> _startedSessions = {};

  /// The Cognito client id the app uses with this server (not a real one).
  String get clientId => _clientId;

  /// The API base URL the app uses with this server (not a real address).
  String get apiBaseUrl => _apiBaseUrl;

  /// The email of the example account the sign-in hint points to.
  String get exampleEmail => simulatedEmail;

  /// The scenario in force.
  SimulatedScenario get scenario => _scenario;

  /// Changes the scenario and resets the counters and the account.
  set scenario(SimulatedScenario value) {
    _scenario = value;
    _reset();
  }

  void _reset() {
    _finishCalls = 0;
    _deleteCalls = 0;
    _challengeDone = false;
    _expiryDone = false;
    _sessionRevoked = false;
    _startedSessions.clear();
    _plan = 'free';
    _planExpiresAt = null;
    _allowance = 3;
    _playsUsed = 1;
    switch (_scenario) {
      case SimulatedScenario.freeNoPlays:
      case SimulatedScenario.startDailyLimit:
        _playsUsed = 3;
      case SimulatedScenario.pro30Days:
        _plan = 'pro';
        _planExpiresAt = clock().add(const Duration(days: 30));
        _allowance = 10;
        _playsUsed = 2;
      case SimulatedScenario.maxNearCeiling:
        _plan = 'max';
        _planExpiresAt = clock().add(const Duration(days: 30));
        _allowance = 100;
        _playsUsed = 98;
      case SimulatedScenario.voucherNeedsConfirmation:
        _plan = 'pro';
        _planExpiresAt = clock().add(const Duration(days: 12));
        _allowance = 10;
      default:
        break;
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final text = await request.finalize().bytesToString();
    final Object? json = text.isEmpty ? null : _tryDecode(text);
    final body = json is Map<String, Object?>
        ? json
        : const <String, Object?>{};
    final reply = request.url.host.startsWith('cognito-idp.')
        ? _cognito(request.headers['X-Amz-Target'] ?? '', body)
        : _api(request, body);
    if (latency > Duration.zero) await Future<void>.delayed(latency);
    final bytes = utf8.encode(jsonEncode(reply.body));
    return http.StreamedResponse(
      Stream.value(bytes),
      reply.status,
      contentLength: bytes.length,
      request: request,
      headers: {
        'content-type': 'application/json',
        'x-typeoke-simulated': simulatedServerMarker,
      },
    );
  }

  Object? _tryDecode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  // ----------------------------------------------------------------- Cognito

  _Reply _cognito(String target, Map<String, Object?> body) {
    switch (target.split('.').last) {
      case 'InitiateAuth':
        return body['AuthFlow'] == 'REFRESH_TOKEN_AUTH'
            ? _refresh(body)
            : _passwordSignIn(body);
      case 'RespondToAuthChallenge':
        return _challengeAnswer(body);
      case 'ForgotPassword':
        return const _Reply(200, {
          'CodeDeliveryDetails': {'DeliveryMedium': 'EMAIL'},
        });
      case 'ConfirmForgotPassword':
        return _confirmReset(body);
      case 'RevokeToken':
        return const _Reply(200, <String, Object?>{});
    }
    return _cognitoError('InvalidParameterException');
  }

  _Reply _cognitoError(String type, [String message = 'Simulated.']) =>
      _Reply(400, {'__type': type, 'message': message});

  _Reply _passwordSignIn(Map<String, Object?> body) {
    final params = body['AuthParameters'];
    final user = params is Map ? params['USERNAME'] : null;
    final password = params is Map ? params['PASSWORD'] : null;
    final known =
        user is String &&
        user.trim().toLowerCase() == simulatedEmail &&
        password is String &&
        password.isNotEmpty;
    if (!known) {
      return _cognitoError(
        'NotAuthorizedException',
        'Incorrect username or password.',
      );
    }
    if (_scenario == SimulatedScenario.passwordReset) {
      return _cognitoError('PasswordResetRequiredException');
    }
    // A password sign-in starts a new session.
    _sessionRevoked = false;
    if (_scenario == SimulatedScenario.firstSignIn && !_challengeDone) {
      return const _Reply(200, {
        'ChallengeName': 'NEW_PASSWORD_REQUIRED',
        'Session': _challengeId,
        'ChallengeParameters': {'USER_ID_FOR_SRP': simulatedEmail},
      });
    }
    return _authResult(withRefresh: true);
  }

  _Reply _refresh(Map<String, Object?> body) {
    final params = body['AuthParameters'];
    final token = params is Map ? params['REFRESH_TOKEN'] : null;
    if (token != _renewal || _sessionRevoked) {
      return _cognitoError(
        'NotAuthorizedException',
        'Refresh Token has expired',
      );
    }
    return _authResult(withRefresh: false);
  }

  _Reply _challengeAnswer(Map<String, Object?> body) {
    final responses = body['ChallengeResponses'];
    final password = responses is Map ? responses['NEW_PASSWORD'] : null;
    if (body['Session'] != _challengeId) {
      return _cognitoError('NotAuthorizedException', 'Invalid session.');
    }
    if (password is! String || !_meetsPolicy(password)) {
      return _cognitoError('InvalidPasswordException');
    }
    _challengeDone = true;
    return _authResult(withRefresh: true);
  }

  _Reply _confirmReset(Map<String, Object?> body) {
    final code = body['ConfirmationCode'];
    final password = body['Password'];
    if (code == simulatedExpiredResetCode) {
      return _cognitoError('ExpiredCodeException');
    }
    if (code != simulatedResetCode) {
      return _cognitoError('CodeMismatchException');
    }
    if (password is! String || !_meetsPolicy(password)) {
      return _cognitoError('InvalidPasswordException');
    }
    return const _Reply(200, <String, Object?>{});
  }

  bool _meetsPolicy(String password) =>
      password.length >= 12 &&
      RegExp('[A-Z]').hasMatch(password) &&
      RegExp('[a-z]').hasMatch(password) &&
      RegExp('[0-9]').hasMatch(password) &&
      RegExp(r'[^A-Za-z0-9]').hasMatch(password);

  _Reply _authResult({required bool withRefresh}) {
    _tokens++;
    return _Reply(200, {
      'AuthenticationResult': {
        'AccessToken': 'sim-access-$_tokens',
        'IdToken': 'sim-id-$_tokens',
        'RefreshToken': ?(withRefresh ? _renewal : null),
        'ExpiresIn': 300,
      },
    });
  }

  // --------------------------------------------------------------------- API

  _Reply _error(String code, int status, [Map<String, Object?>? extra]) =>
      _Reply(status, {'code': code, 'message': 'Simulated answer.', ...?extra});

  _Reply _api(http.BaseRequest request, Map<String, Object?> body) {
    final bearer = request.headers['Authorization'] ?? '';
    if (!bearer.startsWith('Bearer sim-access-')) {
      return const _Reply(401, {'message': 'Unauthorized'});
    }
    final method = request.method;
    final path = request.url.path;
    if (method == 'POST' && path == '/v1/songs/resolve') return _resolve(body);
    if (method == 'POST' && path == '/v1/sessions') return _start(body);
    final finish = RegExp(r'^/v1/sessions/([^/]+)/finish$').firstMatch(path);
    if (method == 'POST' && finish != null) {
      return _finish(finish.group(1)!, body);
    }
    if (method == 'GET' && path == '/v1/me') return _account();
    if (method == 'GET' && path == '/v1/me/plays') {
      return _plays(request.url.queryParameters['next']);
    }
    if (method == 'POST' && path == '/v1/me/vouchers') return _voucher(body);
    if (method == 'DELETE' && path == '/v1/me') return _delete();
    return _error('VALIDATION_ERROR', 400);
  }

  String? _videoIdOfLink(Object? link) {
    final uri = link is String ? Uri.tryParse(link.trim()) : null;
    if (uri == null || uri.scheme != 'https') return null;
    final host = uri.host.toLowerCase();
    final String? id;
    if (host == 'youtu.be') {
      id = uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
    } else if (host == 'www.youtube.com' || host == 'youtube.com') {
      id = uri.path == '/watch' ? uri.queryParameters['v'] : null;
    } else {
      id = null;
    }
    return id != null && _videoIdPattern.hasMatch(id) ? id : null;
  }

  int? _songIndex(String id) {
    for (var i = 0; i < _songs.length; i++) {
      if (id == simulatedSongId(i)) return i;
    }
    // The video id the fixtures carry resolves to the first song that has it.
    final index = _songs.indexWhere((song) => song.videoId == id);
    return index < 0 ? null : index;
  }

  _Reply _resolve(Map<String, Object?> body) {
    final id = _videoIdOfLink(body['url']);
    if (id == null) return _error('INVALID_URL', 400);
    for (final entry in simulatedRefusalLinks.entries) {
      if (entry.key != 'INVALID_URL' && entry.value.endsWith('/$id')) {
        return _error(entry.key, _refusalStatus[entry.key]!);
      }
    }
    final index = _songIndex(id);
    if (index == null) return _error('VIDEO_NOT_FOUND', 404);
    final song = _songs[index];
    final words = song.timeline.lines
        .expand((line) => line.words)
        .where((word) => word.expectedMs != null)
        .length;
    return _Reply(200, {
      'videoId': simulatedSongId(index),
      'title': song.title,
      'artist': 'Simulated Artist',
      'trackName': song.title,
      'language': song.language,
      'durationSeconds': song.durationS,
      'lineCount': song.timeline.lines.length,
      'scorableWordCount': words,
    });
  }

  _Reply _start(Map<String, Object?> body) {
    switch (_scenario) {
      case SimulatedScenario.startDailyLimit:
        return _error('DAILY_LIMIT', 429);
      case SimulatedScenario.startSongNotResolved:
        return _error('SONG_NOT_RESOLVED', 404);
      case SimulatedScenario.startPlanUnavailable:
        return _error('PLAN_UNAVAILABLE', 503);
      default:
        break;
    }
    final videoId = body['videoId'];
    final settings = parsePlaySettings(body['settings']);
    if (videoId is! String || settings is! Accepted<PlaySettings>) {
      return _error('VALIDATION_ERROR', 400);
    }
    final index = _songIndex(videoId);
    if (index == null) return _error('SONG_NOT_RESOLVED', 404);
    if (_playsUsed >= _allowance) return _error('DAILY_LIMIT', 429);
    _playsUsed++;
    final id = 'sim-session-${++_sessions}';
    _startedSessions.add(id);
    return _Reply(200, {
      'sessionId': id,
      'timeline': timelineToJson(_songs[index].timeline),
      'settings': playSettingsToJson(settings.value),
    });
  }

  _Reply _finish(String sessionId, Map<String, Object?> body) {
    if (!_sessionIdPattern.hasMatch(sessionId) ||
        !_startedSessions.contains(sessionId)) {
      return _error('SESSION_NOT_FOUND', 404);
    }
    switch (_scenario) {
      case SimulatedScenario.signInExpires:
        // Expires once: the refresh is refused until the next sign-in.
        if (!_expiryDone) {
          _expiryDone = true;
          _sessionRevoked = true;
          return const _Reply(401, {'message': 'Unauthorized'});
        }
      case SimulatedScenario.finishFailsThree:
        if (_finishCalls++ < 3) return _error('INTERNAL_ERROR', 500);
      case SimulatedScenario.finishTooFast:
        return _error('PLAY_REJECTED', 422, {
          'reason': 'IMPLAUSIBLE_TYPING_SPEED',
        });
      default:
        break;
    }
    // The simulated server trusts the client's result: it has no scorer.
    final result = body['clientResult'];
    return result is Map<String, Object?>
        ? _Reply(200, result)
        : _error('VALIDATION_ERROR', 400);
  }

  _Reply _account() {
    final now = clock().toUtc();
    final reset = DateTime.utc(now.year, now.month, now.day + 1);
    return _Reply(200, {
      'plan': _plan,
      'expiresAt': _planExpiresAt?.toUtc().toIso8601String(),
      'plays': {
        'used': _playsUsed,
        'allowance': _allowance,
        'left': (_allowance - _playsUsed).clamp(0, _allowance),
      },
      'resolutions': {'left': 10, 'limit': 10},
      'nextResetAt': reset.toIso8601String(),
    });
  }

  _Reply _plays(String? next) {
    if (next != null && next != 'sim-page-2') {
      return _error('VALIDATION_ERROR', 400);
    }
    final first = next == null ? 0 : _historyPageSize;
    final end = next == null ? _historyPageSize : _historyEntries;
    final now = clock().toUtc();
    final entries = [for (var i = first; i < end; i++) _historyEntry(i, now)];
    return _Reply(200, {
      'entries': entries,
      'lifetimeTotal': 48200,
      'next': ?(next == null ? 'sim-page-2' : null),
    });
  }

  Map<String, Object?> _historyEntry(int i, DateTime now) {
    final index = _songs.isEmpty ? 0 : i % _songs.length;
    final title = _songs.isEmpty ? 'Simulated song' : _songs[index].title;
    final kind = i % 6;
    return {
      'startedAt': now.subtract(Duration(hours: i + 1)).toIso8601String(),
      'videoId': simulatedSongId(index),
      'title': title,
      'artist': 'Simulated Artist',
      'status': switch (kind) {
        < 3 => 'accepted',
        3 => 'rejected',
        4 => 'abandoned',
        _ => 'expired',
      },
      if (kind == 3) 'reason': 'NON_MONOTONIC_TIME',
      'settings': {'accent_insensitive': i.isEven, 'case_insensitive': true},
      if (kind < 3) ...{
        'score': 3000 - i * 40,
        'rank': const ['S', 'A', 'B'][kind],
        'accuracyBp': 9500 - i * 50,
        'hitRateBp': 9000 - i * 50,
        'maxCombo': 20 + i,
        'seeked': i % 7 == 0,
      },
    };
  }

  _Reply _voucher(Map<String, Object?> body) {
    switch (_scenario) {
      case SimulatedScenario.voucherInvalid:
        return _error('VOUCHER_INVALID', 400);
      case SimulatedScenario.voucherAttempts:
        return _error('VOUCHER_ATTEMPTS', 429);
      case SimulatedScenario.voucherNeedsConfirmation:
        if (body['confirmSwitch'] != true) {
          final now = clock().toUtc();
          return _error('VOUCHER_CONFIRMATION_REQUIRED', 409, {
            'currentPlan': _plan,
            'currentExpiresAt': _planExpiresAt!.toUtc().toIso8601String(),
            'currentDaysLeft': _planExpiresAt!.difference(now).inDays,
            'newPlan': 'max',
            'voucherDays': 30,
          });
        }
      default:
        break;
    }
    final code = body['code'];
    if (code is! String || code.trim().isEmpty) {
      return _error('VALIDATION_ERROR', 400);
    }
    _plan = _scenario == SimulatedScenario.voucherNeedsConfirmation
        ? 'max'
        : 'pro';
    _planExpiresAt = clock().add(const Duration(days: 30));
    _allowance = _plan == 'max' ? 100 : 10;
    return _Reply(200, {
      'plan': _plan,
      'expiresAt': _planExpiresAt!.toUtc().toIso8601String(),
    });
  }

  _Reply _delete() {
    if (_scenario == SimulatedScenario.deletionFailsOnce &&
        _deleteCalls++ < 1) {
      return _error('DELETION_INCOMPLETE', 500);
    }
    return const _Reply(200, <String, Object?>{});
  }
}
