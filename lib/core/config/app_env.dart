// lib/core/config/app_env.dart

class AppEnv {
  const AppEnv._();

  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );

  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  static const String androidPackageName = String.fromEnvironment(
    'ANDROID_PACKAGE_NAME',
    defaultValue: 'com.weglabs.posturereset',
  );

  /// OAuth 2.0 Web client ID from Google Cloud.
  /// Required by native Google Sign-In so Google can issue an ID token
  /// whose audience is accepted by Supabase Auth.
  static const String googleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue: '',
  );

  static const String coreAccessProductId = String.fromEnvironment(
    'CORE_ACCESS_PRODUCT_ID',
    defaultValue: 'core_access_lifetime',
  );

  static const monthlyAccessProductId = 'core_access_monthly';
  static const monthlyAccessEnabled = bool.fromEnvironment(
    'DESK_MONTHLY_ENABLED',
    defaultValue: true,
  );

  static bool get hasSupabaseConfig {
    return supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;
  }

  static bool get hasBillingConfig {
    return androidPackageName.trim().isNotEmpty &&
        coreAccessProductId.trim().isNotEmpty;
  }
}
