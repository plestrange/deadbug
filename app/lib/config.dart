/// Settings passed in at build time, e.g. `--dart-define-from-file=dev.json`.
class Config {
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:8000',
  );

  /// Temporary development login until Firebase Auth is set up.
  static const devApiKey = String.fromEnvironment('DEV_API_KEY');
}
