/// The refresh token in the tab's `sessionStorage` (requirement 14.9).
///
/// Browser only (`package:web`); the token store receives it through the
/// `RefreshTokenStorage` interface, so no test imports this file. Only
/// `sessionStorage` is used: never local storage or cookies. When the browser
/// refuses storage, the token store keeps the token in memory for this page
/// only.
library;

import 'package:web/web.dart' as web;

import '../auth/token_store.dart';

/// Stores the refresh token under one `sessionStorage` key.
class BrowserSessionStorage implements RefreshTokenStorage {
  static const String _key = 'typeoke.refresh';

  @override
  String? read() {
    try {
      return web.window.sessionStorage.getItem(_key);
    } on Object {
      return null;
    }
  }

  @override
  void write(String token) {
    try {
      web.window.sessionStorage.setItem(_key, token);
    } on Object {
      // Storage refused: the token store keeps its in-memory copy.
    }
  }

  @override
  void clear() {
    try {
      web.window.sessionStorage.removeItem(_key);
    } on Object {
      // Nothing to remove when the storage is not available.
    }
  }
}
