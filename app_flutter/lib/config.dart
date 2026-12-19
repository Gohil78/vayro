/// Same backend as the website (config.js). The publishable key is safe in an
/// app because every table is protected by Row Level Security.
class VayroConfig {
  static const appName = 'Vayro';
  static const supabaseUrl = 'https://etgfticjyybdmqpduwif.supabase.co';
  static const supabaseKey = 'sb_publishable_So_RetSHATymb_RGG3kfkw_dRZDomgA';
  static const websiteUrl = 'https://gohil78.github.io/vayro/';
  static const privacyUrl = 'https://gohil78.github.io/vayro/privacy.html';

  /// Realtime Authorization (private channels), as PRIVATE_CHANNELS in config.js.
  static const privateChannels = true;

  static const maxUploadMb = 50; // Supabase free plan limit per file
  static const maxUploadBytes = maxUploadMb * 1024 * 1024;
  static const autoDownloadBytes = 5 * 1024 * 1024;
  static const pageSize = 40;
  static const privacyVersion = '2026-12';
}
