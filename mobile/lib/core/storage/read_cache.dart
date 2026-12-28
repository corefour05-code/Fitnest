import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Offline-friendly cache for read-only screens (dashboards, membership, history).
/// Only GET responses are cached, keyed per workspace; writes always require the network.
class ReadCache {
  ReadCache(this._prefs);

  final SharedPreferences _prefs;
  static const _prefix = 'fn_cache:';

  Future<void> put(String key, Object? data) => _prefs.setString('$_prefix$key',
      jsonEncode({'at': DateTime.now().toIso8601String(), 'data': data}));

  ({Object? data, DateTime at})? get(String key) {
    final raw = _prefs.getString('$_prefix$key');
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return (data: m['data'], at: DateTime.parse(m['at'] as String));
    } catch (_) {
      return null;
    }
  }

  /// Called on logout and workspace switch so one person's data never leaks into another's view.
  Future<void> clear() async {
    for (final k
        in _prefs.getKeys().where((k) => k.startsWith(_prefix)).toList()) {
      await _prefs.remove(k);
    }
  }
}
