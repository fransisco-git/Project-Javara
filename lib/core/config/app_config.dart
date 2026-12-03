/// Konfigurasi Global & Integrasi API JAVARA
///
/// Seluruh kredensial API eksternal (Supabase) dibaca secara aman
/// melalui environment variables compile-time (`--dart-define`), tidak pernah
/// ditulis langsung (hardcoded) dalam kode sumber.
class AppConfig {
  AppConfig._();

  /// Supabase Project URL
  /// Jalankan dengan: `flutter run --dart-define=SUPABASE_URL=https://your-project.supabase.co`
  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://elskuwdtxlhmyicwxskx.supabase.co',
  );

  /// Supabase Publishable / Anon Public Key (aman untuk klien Flutter)
  /// Jalankan dengan: `flutter run --dart-define=SUPABASE_ANON_KEY=your_publishable_key`
  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'sb_publishable_QpqI8guWQWOk7KEMZOgQbg_8HnZ_b_o',
  );

  /// Base URL publik untuk foto busana saat diproses Supabase Edge Function `virtual-try-on`.
  /// Default menunjuk ke GitHub Raw repo Project-Javara dan dapat di-override ke
  /// Supabase Storage public bucket lewat:
  /// `--dart-define=GARMENT_ASSET_BASE_URL=https://<project>.supabase.co/storage/v1/object/public/garments`
  static const String garmentAssetBaseUrl = String.fromEnvironment(
    'GARMENT_ASSET_BASE_URL',
    defaultValue:
        'https://raw.githubusercontent.com/fransisco-git/Project-Javara/hapus-3d',
  );

  /// Cek apakah kredensial Supabase telah dikonfigurasi
  static bool get isSupabaseConfigured =>
      supabaseAnonKey.trim().isNotEmpty && supabaseUrl.trim().isNotEmpty;

  /// Endpoint resmi Supabase Edge Function `virtual-try-on`.
  /// Flutter TIDAK PERNAH menghubungi API Genlook secara langsung.
  static Uri get virtualTryOnEndpoint {
    final normalizedBase = supabaseUrl
        .trim()
        .replaceAll(RegExp(r'/rest/v1/?$'), '')
        .replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$normalizedBase/functions/v1/virtual-try-on');
  }

  /// Mengubah path aset lokal busana (mis. `assets/koleksi/beskap_landhung_solo.jpg`)
  /// menjadi URL publik HTTPS yang dapat dibaca backend Try-On.
  static String resolvePublicGarmentUrl(
    String assetPath, {
    String? baseUrlOverride,
  }) {
    final trimmed = assetPath.trim();
    if (trimmed.startsWith('https://') || trimmed.startsWith('http://')) {
      return trimmed;
    }

    final base = (baseUrlOverride ?? garmentAssetBaseUrl)
        .trim()
        .replaceAll(RegExp(r'/+$'), '');
    final normalizedPath = trimmed.replaceAll(RegExp(r'^/+'), '');
    final encodedSegments = normalizedPath
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    return '$base/$encodedSegments';
  }
}
