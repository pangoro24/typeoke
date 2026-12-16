import 'package:flutter_test/flutter_test.dart';
import 'package:typeoke_frontend/auth/token_store.dart';

import 'auth_support.dart';

void main() {
  group('TokenStore', () {
    test('keeps only the refresh token in storage', () {
      final storage = FakeRefreshTokenStorage();
      final store = TokenStore(storage);
      store.save(
        accessToken: 'access',
        idToken: 'id',
        accessExpiry: start,
        refreshToken: 'refresh',
      );
      expect(storage.writes, ['refresh']);
      expect(store.accessToken, 'access');
      expect(store.idToken, 'id');
      expect(store.refreshToken, 'refresh');
    });

    test('a save without a refresh token keeps the stored one', () {
      final storage = FakeRefreshTokenStorage()..value = 'old';
      final store = TokenStore(storage)
        ..save(accessToken: 'a', idToken: 'i', accessExpiry: start);
      expect(storage.writes, isEmpty);
      expect(store.refreshToken, 'old');
    });

    test('a refused storage write keeps the token in memory only', () {
      final storage = RefusingStorage();
      final store = TokenStore(storage)
        ..save(
          accessToken: 'a',
          idToken: 'i',
          accessExpiry: start,
          refreshToken: 'r',
        );
      expect(storage.value, isNull);
      expect(store.refreshToken, 'r');
      store.clear();
      expect(store.refreshToken, isNull);
      expect(store.hasSession, isFalse);
    });

    test('clear forgets everything', () {
      final storage = FakeRefreshTokenStorage();
      final store = TokenStore(storage)
        ..save(
          accessToken: 'a',
          idToken: 'i',
          accessExpiry: start,
          refreshToken: 'r',
        )
        ..clear();
      expect(store.accessToken, isNull);
      expect(store.idToken, isNull);
      expect(store.accessExpiry, isNull);
      expect(store.refreshToken, isNull);
      expect(store.hasSession, isFalse);
      expect(storage.clears, 1);
    });

    test('a reloaded tab has a session from the stored refresh token', () {
      final store = TokenStore(FakeRefreshTokenStorage()..value = 'r');
      expect(store.accessToken, isNull);
      expect(store.hasSession, isTrue);
    });
  });
}
