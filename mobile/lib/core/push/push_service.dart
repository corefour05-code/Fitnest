import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import '../config/env.dart';
import '../network/api_client.dart';

/// Firebase Cloud Messaging registration.
///
/// STATUS: integration code is in place but AWAITING CONFIGURATION. It is a no-op unless the app is
/// built with --dart-define=FCM_ENABLED=true and the platform Firebase files are present
/// (android/app/google-services.json, ios/Runner/GoogleService-Info.plist). The backend also needs
/// FCM_ENABLED=true and FCM_SERVICE_ACCOUNT_JSON. Until then, notifications are still delivered in-app (Notifications screen).
class PushService {
  PushService(this._api);

  final ApiClient _api;
  String? _token;

  Future<void> registerDevice() async {
    if (!Env.fcmEnabled || kIsWeb) return;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      final fm = FirebaseMessaging.instance;
      final perm = await fm.requestPermission();
      if (perm.authorizationStatus == AuthorizationStatus.denied) return;
      _token = await fm.getToken();
      if (_token == null) return;
      await _api.post<Json>('/notifications/devices',
          body: {'token': _token, 'platform': Platform.isIOS ? 'ios' : 'android'});
      fm.onTokenRefresh.listen((t) async {
        _token = t;
        await _api.post<Json>('/notifications/devices', body: {'token': t, 'platform': Platform.isIOS ? 'ios' : 'android'});
      });
    } catch (e) {
      debugPrint('Push registration skipped: $e');
    }
  }

  /// Called before sign-out so this device stops receiving the previous user's notifications.
  Future<void> unregisterDevice() async {
    final t = _token;
    if (t == null) return;
    try {
      await _api.delete('/notifications/devices/${Uri.encodeComponent(t)}');
    } catch (_) {}
    _token = null;
  }
}
