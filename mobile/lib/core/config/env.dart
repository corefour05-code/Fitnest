/// Build-time configuration, supplied with --dart-define. No secrets live in the app.
///
///   flutter run --dart-define=API_URL=https://api.example.com --dart-define=APP_NAME=Fitnest
class Env {
  const Env._();

  static const String apiUrl =
      String.fromEnvironment('API_URL', defaultValue: 'http://10.0.2.2:8000');
  static const String appName =
      String.fromEnvironment('APP_NAME', defaultValue: 'Fitnest');

  /// Push notifications stay disabled until a Firebase project is configured
  /// (google-services.json / GoogleService-Info.plist) and the app is built with FCM_ENABLED=true.
  static const bool fcmEnabled =
      bool.fromEnvironment('FCM_ENABLED', defaultValue: false);

  static String get apiBase => '${apiUrl.replaceAll(RegExp(r'/$'), '')}/api/v1';
}
