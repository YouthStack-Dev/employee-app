/// Secure build-time constants.
///
/// Values are injected via `--dart-define` at build time. Falls back to
/// a default only for local development — production builds MUST supply
/// the values through CI/CD.
class SecureConfig {
  SecureConfig._();

  /// Google Maps Directions API key.
  /// Build with: flutter build apk --dart-define=MAPS_API_KEY=<your-key>
  static const String mapsApiKey = String.fromEnvironment(
    'MAPS_API_KEY',
    defaultValue: '',
  );
}
