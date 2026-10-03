import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the Spotify refresh token in the OS secure store: Keychain on
/// iOS/macOS, Keystore-backed encryption on Android, DPAPI on Windows,
/// libsecret on Linux.
///
/// Logins saved by older versions in shared_preferences are moved over on
/// first read. If the secure store is unavailable (e.g. no libsecret on a
/// Linux box) it falls back to shared_preferences, so login keeps working.
class TokenStore {
  TokenStore({FlutterSecureStorage? secure})
      : _secure = secure ??
            const FlutterSecureStorage(
              // The legacy macOS keychain needs no Keychain Sharing
              // entitlement / provisioning profile, which would tie the app
              // to the Mac that built it.
              mOptions: MacOsOptions(usesDataProtectionKeychain: false),
            );

  final FlutterSecureStorage _secure;
  static const _key = 'spotify_refresh_token';

  Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final token = await _secure.read(key: _key);
      if (token != null) return token;
      final legacy = prefs.getString(_key);
      if (legacy != null) {
        await _secure.write(key: _key, value: legacy);
        await prefs.remove(_key);
      }
      return legacy;
    } on Exception catch (e) {
      debugPrint('secure storage unavailable, using preferences: $e');
      return prefs.getString(_key);
    }
  }

  Future<void> write(String token) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await _secure.write(key: _key, value: token);
      await prefs.remove(_key);
    } on Exception catch (e) {
      debugPrint('secure storage unavailable, using preferences: $e');
      await prefs.setString(_key, token);
    }
  }

  Future<void> delete() async {
    try {
      await _secure.delete(key: _key);
    } on Exception catch (e) {
      debugPrint('secure storage delete failed: $e');
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }
}
