class AppConstants {
  AppConstants._();

  static const String appName = 'GeoMap Mobile';
  static const String defaultCrs = 'EPSG:4326';
  static const String syntheticEmailDomain = 'proyek.geomap.local';

  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );
  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );
}
