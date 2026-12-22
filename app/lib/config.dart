import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Settings passed in at build time: `--dart-define-from-file=dev.json` for local
/// development, `prod.json` (made by tool/make_prod_config.sh) for the deployed API.
class Config {
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:8000',
  );

  /// The CI run that built the app, sent with the error log; empty for
  /// local builds.
  static const appBuild = String.fromEnvironment('APP_BUILD');

  /// "Build 214", matching the run number on GitHub Actions, or "Local build".
  static String get buildLabel =>
      appBuild.isEmpty ? 'Local build' : 'Build $appBuild';

  /// Development login, for a local API: sent instead of a sign-in token when Firebase
  /// isn't configured.
  static const devApiKey = String.fromEnvironment('DEV_API_KEY');

  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const _authDomain = String.fromEnvironment('FIREBASE_AUTH_DOMAIN');
  static const _webApiKey = String.fromEnvironment('FIREBASE_WEB_API_KEY');
  static const _webAppId = String.fromEnvironment('FIREBASE_WEB_APP_ID');
  static const _androidApiKey = String.fromEnvironment(
    'FIREBASE_ANDROID_API_KEY',
  );
  static const _androidAppId = String.fromEnvironment(
    'FIREBASE_ANDROID_APP_ID',
  );

  /// The web OAuth client Android's Google sign-in addresses its token to.
  static const googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
  );

  /// Signing in with Google through Firebase; otherwise the dev key is used.
  static bool get usesFirebase => _projectId.isNotEmpty;

  static FirebaseOptions get firebaseOptions => kIsWeb
      ? const FirebaseOptions(
          apiKey: _webApiKey,
          appId: _webAppId,
          messagingSenderId: _senderId,
          projectId: _projectId,
          authDomain: _authDomain,
        )
      // On Android, auth.dart hands these to FirebaseSetup.kt, which makes the
      // app first: a new option needs adding there too.
      : const FirebaseOptions(
          apiKey: _androidApiKey,
          appId: _androidAppId,
          messagingSenderId: _senderId,
          projectId: _projectId,
        );
}
