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

  /// WebRTC servers for calls, the same as ICE_SERVERS / TURN in config.js.
  /// Public Google STUN works on most networks; fill [turn] (urls, username,
  /// credential) for mobile networks that block direct peer-to-peer media.
  static const stun = ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'];
  static const turn = <String, String>{'urls': '', 'username': '', 'credential': ''};

  static List<Map<String, dynamic>> get iceServers => [
        {'urls': stun},
        if ((turn['urls'] ?? '').isNotEmpty) {'urls': turn['urls'], 'username': turn['username'], 'credential': turn['credential']},
      ];

  static const maxUploadMb = 50; // Supabase free plan limit per file
  static const maxUploadBytes = maxUploadMb * 1024 * 1024;
  static const autoDownloadBytes = 5 * 1024 * 1024;
  static const pageSize = 40;
  static const privacyVersion = '2026-12';

  /// Public download page for the Android app (used by "Invite a friend").
  static const downloadUrl = 'https://gohil78.github.io/vayro/download.html';

  /// In-app update check: the GitHub release "latest" that CI publishes from
  /// main (title "Vayro Android X.Y.Z", notes = what's new, asset vayro.apk).
  static const updateReleaseApi = 'https://api.github.com/repos/Gohil78/vayro/releases/tags/latest';
  static const updateApkName = 'vayro.apk';
  /// What's new of every version (CHANGELOG.md → whats_new.json on main), so
  /// the update card lists all versions since the installed one (1.0.19).
  static const whatsNewUrl = 'https://raw.githubusercontent.com/Gohil78/vayro/main/app_flutter/assets/whats_new.json';
  static const updateApkUrl = 'https://github.com/Gohil78/vayro/releases/download/latest/vayro.apk';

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
  // These show until the list from the admin panel (table yg_apps) loads,
  // and when the phone is offline. Add / edit / hide apps in admin.html.
  static const alsoFromYg = <YgApp>[
    YgApp(name: 'PDF Editor', url: 'https://smarttools.freedev.app', icon: Icons.picture_as_pdf_outlined),
    YgApp(name: 'Easy Print', url: 'https://easyprint.freedev.app', icon: Icons.print_outlined),
    YgApp(name: 'Scan Pro', url: 'https://scanpro.freedev.app', icon: Icons.document_scanner_outlined),
  ];
}

/// One app in the "Also from YG" row (see [VayroConfig.alsoFromYg]).
class YgApp {
  const YgApp({required this.name, required this.url, required this.icon, this.logoUrl});
  final String name;
  final String url;
  final IconData icon;
  final String? logoUrl;

  /// Icon keys the admin panel offers (js/admin.js YG_ICONS).
  static const icons = <String, IconData>{
    'apps': Icons.apps_rounded,
    'pdf': Icons.picture_as_pdf_outlined,
    'print': Icons.print_outlined,
    'scan': Icons.document_scanner_outlined,
    'web': Icons.public_rounded,
    'tools': Icons.handyman_outlined,
    'chat': Icons.chat_bubble_outline_rounded,
    'photo': Icons.photo_outlined,
    'video': Icons.videocam_outlined,
    'music': Icons.music_note_outlined,
    'shop': Icons.storefront_outlined,
    'money': Icons.payments_outlined,
  };

  /// One row of public.yg_apps.
  static YgApp? fromRow(Map<String, dynamic> r) {
    final name = (r['name'] as String?)?.trim() ?? '';
    final url = (r['url'] as String?)?.trim() ?? '';
    if (name.isEmpty || !url.startsWith('http')) return null;
    final logo = (r['logo_url'] as String?)?.trim();
    return YgApp(
      name: name,
      url: url,
      icon: icons[r['icon']] ?? Icons.apps_rounded,
      logoUrl: (logo == null || logo.isEmpty) ? null : logo,
    );
  }
}
