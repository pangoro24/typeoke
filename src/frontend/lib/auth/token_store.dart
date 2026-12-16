/// Where the session tokens live (requirement 14.9, threat model TB7).
///
/// The access and ID tokens are kept in memory only. The refresh token is kept
/// only in the tab's `sessionStorage`, through the [RefreshTokenStorage]
/// abstraction (the browser implementation is `lib/player/
/// browser_session_storage.dart`; tests use a fake). Local storage and cookies
/// are never used. Nothing here logs or prints a token.
library;

/// The one place the refresh token is persisted: the tab's session storage.
abstract interface class RefreshTokenStorage {
  /// The stored refresh token, or null.
  String? read();

  /// Stores the refresh token, replacing any previous one.
  void write(String token);

  /// Removes the refresh token.
  void clear();
}

/// The current session tokens.
///
/// When the browser refuses the storage write, the refresh token still lives in
/// a field of this object (memory only), so the session lasts until the page is
/// closed or reloaded.
class TokenStore {
  TokenStore(this._storage);

  final RefreshTokenStorage _storage;

  String? _accessToken;
  String? _idToken;
  DateTime? _accessExpiry;
  String? _refreshInMemory;

  /// The access token, in memory only.
  String? get accessToken => _accessToken;

  /// The ID token, in memory only.
  String? get idToken => _idToken;

  /// When the access token expires (the local clock when it was issued plus its reported lifetime).
  DateTime? get accessExpiry => _accessExpiry;

  /// The refresh token from the tab's session storage.
  String? get refreshToken => _storage.read() ?? _refreshInMemory;

  /// True when a refresh token exists (a reload keeps it).
  bool get hasSession => _accessToken != null || refreshToken != null;

  /// Keeps new access and ID tokens; [refreshToken] replaces the stored one
  /// when present.
  void save({
    required String accessToken,
    required String idToken,
    required DateTime accessExpiry,
    String? refreshToken,
  }) {
    _accessToken = accessToken;
    _idToken = idToken;
    _accessExpiry = accessExpiry;
    if (refreshToken != null) {
      _refreshInMemory = refreshToken;
      _storage.write(refreshToken);
    }
  }

  /// Forgets every token, in memory and in the session storage.
  void clear() {
    _accessToken = null;
    _idToken = null;
    _accessExpiry = null;
    _refreshInMemory = null;
    _storage.clear();
  }
}
