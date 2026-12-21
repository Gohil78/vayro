import 'package:material_ui/material_ui.dart' show IconData, Icons;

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

  /// Public download page for the Android app (used by "Invite a friend").
  static const downloadUrl = 'https://gohil78.github.io/vayro/download.html';

  // ------------------------------------------------------------------
  // "Also from YG" (bottom of the You tab).
  //
  // EDIT THIS LIST to show your other apps. Each entry is one round icon with
  // a label; tapping it opens [YgApp.url] in the phone's browser.
  //   name:    label under the icon (keep it short, about 12 characters)
  //   url:     full https:// link that opens when tapped
  //   icon:    a Material icon (https://fonts.google.com/icons), used when
  //            there is no logoUrl or the logo can't load
  //   logoUrl: optional https:// link to a square logo image (PNG/JPG)
  // Remove every entry (leave `[]`) to hide the whole section.
  // ------------------------------------------------------------------
  static const alsoFromYg = <YgApp>[
    // PLACEHOLDER: replace with the real app name and link.
    YgApp(name: 'YG App 1', url: 'https://github.com/Gohil78', icon: Icons.apps_rounded),
    // PLACEHOLDER: replace with the real app name and link.
    YgApp(name: 'YG App 2', url: 'https://github.com/Gohil78', icon: Icons.document_scanner_outlined),
    // PLACEHOLDER: replace with the real app name and link.
    YgApp(name: 'YG App 3', url: 'https://github.com/Gohil78', icon: Icons.handyman_outlined),
    // PLACEHOLDER: replace with the real app name and link.
    YgApp(name: 'YG App 4', url: 'https://github.com/Gohil78', icon: Icons.public_rounded),
  ];
}

/// One app in the "Also from YG" row (see [VayroConfig.alsoFromYg]).
class YgApp {
  const YgApp({required this.name, required this.url, required this.icon, this.logoUrl});
  final String name;
  final String url;
  final IconData icon;
  final String? logoUrl;
}
