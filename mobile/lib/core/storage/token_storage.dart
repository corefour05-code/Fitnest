import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Tokens are kept in the platform keystore/keychain, never in plain preferences.
class TokenStorage {
  TokenStorage([FlutterSecureStorage? storage])
      : _s = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(
                  accessibility:
                      KeychainAccessibility.first_unlock_this_device),
            );

  final FlutterSecureStorage _s;
  static const _access = 'fn_access';
  static const _refresh = 'fn_refresh';

  String? _cachedAccess;

  Future<String?> get accessToken async =>
      _cachedAccess ??= await _s.read(key: _access);
  Future<String?> get refreshToken => _s.read(key: _refresh);

  Future<void> save({required String access, required String refresh}) async {
    _cachedAccess = access;
    await _s.write(key: _access, value: access);
    await _s.write(key: _refresh, value: refresh);
  }

  Future<void> clear() async {
    _cachedAccess = null;
    await _s.delete(key: _access);
    await _s.delete(key: _refresh);
  }
}
