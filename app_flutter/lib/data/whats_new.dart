// "What's new" after an update (1.0.17).
//
// Single source: CHANGELOG.md. scripts/gen-whats-new.mjs turns it into
// assets/whats_new.json (bundled in the APK) and the README section; the
// GitHub release body is cut from the same section by the workflow. The app
// shows the entry of the installed version once, the first time it starts
// after an update (and any time from Help → What's new).
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import 'secure_store.dart';

class WhatsNewEntry {
  const WhatsNewEntry({required this.version, this.date, this.items = const [], this.gu});
  final String version;
  final String? date;
  final List<String> items;
  final String? gu; // one Gujarati line

  factory WhatsNewEntry.fromJson(Map j) => WhatsNewEntry(
        version: '${j['version']}',
        date: j['date'] as String?,
        items: [for (final i in (j['items'] as List? ?? const [])) '$i'],
        gu: j['gu'] as String?,
      );
}

class WhatsNew {
  WhatsNew._();
  static const seenKey = 'vayro.whatsNewSeen';
  static const asset = 'assets/whats_new.json';

  static List<WhatsNewEntry> parse(String json) {
    try {
      final j = jsonDecode(json);
      final v = j is Map ? j['versions'] : null;
      return [for (final e in (v as List? ?? const [])) if (e is Map) WhatsNewEntry.fromJson(e)];
    } catch (_) {
      return const [];
    }
  }

  /// The entry for "1.0.17" (also matches "1.0.17+100014").
  static WhatsNewEntry? entryFor(List<WhatsNewEntry> all, String? installed) {
    if (installed == null) return null;
    final v = installed.split('+').first.trim();
    for (final e in all) {
      if (e.version == v) return e.items.isEmpty ? null : e;
    }
    return null;
  }

  /// Show once per version, and only to someone who is signed in (a brand-new
  /// user sees it after their first sign-in, never on the login screen).
  static bool shouldShow({required String? installed, required String? lastSeen, required bool signedIn, required WhatsNewEntry? entry}) =>
      signedIn && installed != null && entry != null && lastSeen != installed.split('+').first.trim();

  static Future<List<WhatsNewEntry>> load() async {
    try {
      return parse(await rootBundle.loadString(asset));
    } catch (_) {
      return const [];
    }
  }

  static Future<String?> lastSeen() => SecureStore.read(seenKey);
  static Future<void> markSeen(String version) async {
    try {
      await SecureStore.write(seenKey, version.split('+').first.trim());
    } catch (_) {}
  }
}
