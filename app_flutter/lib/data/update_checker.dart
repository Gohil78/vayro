// In-app update check (Android APK from GitHub Releases).
//
// Source of truth: the GitHub release with tag `latest` of Gohil78/vayro,
// which CI publishes from main (.github/workflows/flutter-android.yml):
//   name  = "Vayro Android <version>"
//   body  = what's new (from CHANGELOG.md) + install notes
//   asset = vayro.apk
// The installed version is the APK's versionName (package_info_plus), which CI
// sets from pubspec.yaml. Checks at most every 6 hours (on start and when the
// You tab opens), fails silently when offline; "Check for updates" forces it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import 'whats_new.dart';

/// A newer release than the installed app.
class UpdateInfo {
  const UpdateInfo({required this.version, required this.notes, required this.apkUrl, this.pageUrl, this.size});
  final String version;
  final String notes;
  final String apkUrl;
  final String? pageUrl;

  /// Size of vayro.apk in bytes from the release (to spot a cut-off download).
  final int? size;

  Map<String, dynamic> toJson() => {'version': version, 'notes': notes, 'apk': apkUrl, 'page': pageUrl, 'size': size};
  static UpdateInfo? fromJson(Object? j) {
    if (j is! Map || j['version'] is! String || j['apk'] is! String) return null;
    return UpdateInfo(version: j['version'] as String, notes: (j['notes'] as String?) ?? '', apkUrl: j['apk'] as String, pageUrl: j['page'] as String?, size: (j['size'] as num?)?.toInt());
  }
}

/// A downloaded APK is complete: a zip ("PK\x03\x04" at the start) with
/// exactly the byte count GitHub / the server announced. An HTML error page or
/// a download cut off half-way would make Android say "package appears to be
/// invalid", so the app never opens such a file.
bool apkLooksComplete({required List<int> head, required int got, int? contentLength, int? releaseSize}) {
  if (head.length < 4 || head[0] != 0x50 || head[1] != 0x4B || head[2] != 0x03 || head[3] != 0x04) return false;
  if (contentLength != null && contentLength > 0) return got == contentLength;
  // No Content-Length: compare with the release's size (the same URL always
  // serves the newest APK, so the server's own length wins when it has one).
  if (releaseSize != null && releaseSize > 0 && got != releaseSize) return false;
  return got > 0;
}

/// "1.0.6" → [1, 0, 6]; also finds it inside "Vayro Android 1.0.6" or "v1.0.6+100123".
List<int>? parseVersion(String? s) {
  if (s == null) return null;
  final m = RegExp(r'(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(s);
  if (m == null) return null;
  return [int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3] ?? '0')];
}

/// True when [latest] is a higher version than [installed].
bool isNewerVersion(String? latest, String? installed) {
  final a = parseVersion(latest), b = parseVersion(installed);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

/// The user-facing "What's new" part of the release body: everything before
/// the install notes (a line "---"), without Markdown headings / bullets noise.
String releaseNotes(String? body) {
  if (body == null) return '';
  var b = body.replaceAll('\r\n', '\n');
  final cut = b.indexOf('\n---');
  if (cut >= 0) b = b.substring(0, cut);
  // The card has its own "What's new" title: drop the release's heading.
  b = b.trimLeft().replaceFirst(RegExp(r'^#{1,6}\s*What.s new[^\n]*\n?', caseSensitive: false), '');
  final lines = b.split('\n').map((l) {
    var s = l.trimRight();
    s = s.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
    s = s.replaceFirst(RegExp(r'^\s*[-*]\s+'), '• ');
    return s.replaceAll('**', '');
  }).toList();
  return lines.join('\n').trim();
}

/// Update card notes for a phone on [installed] when [latest] is out: every
/// version after the installed one up to the latest, newest first.
String updateNotesSince(List<WhatsNewEntry> all, {required String? installed, required String latest}) {
  if (installed == null) return '';
  return WhatsNew.notesText(WhatsNew.entriesBetween(all, after: installed, upTo: latest));
}

/// Reads a GitHub release JSON (`/releases/tags/latest`). Null when it has no
/// version in its name/tag or no vayro.apk asset.
UpdateInfo? updateFromRelease(Map<String, dynamic> j) {
  final name = (j['name'] as String?) ?? '';
  final version = parseVersion(name) ?? parseVersion(j['tag_name'] as String?);
  if (version == null) return null;
  String? apk;
  int? size;
  for (final a in (j['assets'] as List?) ?? const []) {
    if (a is Map && a['name'] == VayroConfig.updateApkName && a['browser_download_url'] is String) {
      apk = a['browser_download_url'] as String;
      size = (a['size'] as num?)?.toInt();
    }
  }
  if (apk == null) return null;
  return UpdateInfo(version: version.join('.'), notes: releaseNotes(j['body'] as String?), apkUrl: apk, pageUrl: j['html_url'] as String?, size: size);
}

enum UpdateState { idle, checking, downloading, failed }

class UpdateChecker extends ChangeNotifier {
  UpdateChecker._();
  static final instance = UpdateChecker._();

  static const every = Duration(hours: 6);

  String? installed; // versionName of this APK
  UpdateInfo? available; // only when newer than [installed]
  DateTime? lastCheck;
  UpdateState state = UpdateState.idle;
  double? progress; // 0..1 while downloading
  bool _loaded = false;

  /// versionName of this APK (null in tests / on the web).
  Future<String?> installedVersion() async {
    try {
      return installed ??= (await PackageInfo.fromPlatform()).version;
    } catch (_) {
      return null;
    }
  }

  bool get hasUpdate => available != null && isNewerVersion(available!.version, installed);

  Future<File?> _cacheFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}/update-check.json');
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      installed ??= (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    try {
      final f = await _cacheFile();
      if (f != null && await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) {
          lastCheck = DateTime.tryParse('${j['at']}');
          final u = UpdateInfo.fromJson(j['update']);
          if (u != null && isNewerVersion(u.version, installed)) available = u;
        }
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final f = await _cacheFile();
      await f?.writeAsString(jsonEncode({'at': lastCheck?.toIso8601String(), 'update': available?.toJson()}));
    } catch (_) {}
  }

  /// Checks GitHub at most every 6 h unless [force]. Never throws. Returns
  /// true when the check reached GitHub (so "You're up to date" is honest).
  Future<bool> check({bool force = false}) async {
    if (kIsWeb || !Platform.isAndroid) return false;
    await _load();
    if (state == UpdateState.checking || state == UpdateState.downloading) return false;
    if (!force && lastCheck != null && DateTime.now().difference(lastCheck!) < every) {
      notifyListeners();
      return false;
    }
    state = UpdateState.checking;
    notifyListeners();
    var ok = false;
    try {
      final res = await http.get(Uri.parse(VayroConfig.updateReleaseApi), headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'Vayro-Android'}).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        var u = updateFromRelease(jsonDecode(res.body) as Map<String, dynamic>);
        if (u != null && isNewerVersion(u.version, installed)) u = await _withAllNotes(u);
        available = u != null && isNewerVersion(u.version, installed) ? u : null;
        lastCheck = DateTime.now();
        ok = true;
        await _save();
      }
    } catch (_) {/* offline / rate-limited: try again later */}
    state = UpdateState.idle;
    notifyListeners();
    return ok;
  }

  /// The release body only has the newest version's notes. Someone who
  /// skipped versions gets the notes of every version since theirs, from the
  /// What's new list on main. Keeps the release notes when that fails.
  Future<UpdateInfo> _withAllNotes(UpdateInfo u) async {
    try {
      final r = await http.get(Uri.parse(VayroConfig.whatsNewUrl)).timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return u;
      final notes = updateNotesSince(WhatsNew.parse(r.body), installed: installed, latest: u.version);
      if (notes.isEmpty) return u;
      return UpdateInfo(version: u.version, notes: notes, apkUrl: u.apkUrl, pageUrl: u.pageUrl, size: u.size);
    } catch (_) {
      return u;
    }
  }

  /// Downloads vayro.apk into the app's cache and opens Android's installer.
  /// Falls back to the browser download when that is not possible.
  /// Always the newest release: a result older than 10 minutes is checked
  /// again first, so a phone that skipped versions jumps straight to the
  /// latest one (the asset URL is release `latest`, never an old version).
  Future<void> download() async {
    if (available != null && state != UpdateState.downloading && (lastCheck == null || DateTime.now().difference(lastCheck!) > const Duration(minutes: 10))) {
      await check(force: true);
    }
    final u = available;
    if (u == null || state == UpdateState.downloading) return;
    state = UpdateState.downloading;
    progress = 0;
    notifyListeners();
    final client = http.Client();
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/vayro-update.apk');
      final res = await client.send(http.Request('GET', Uri.parse(u.apkUrl))).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final total = res.contentLength ?? u.size ?? 0;
      var got = 0;
      final head = <int>[];
      final sink = file.openWrite();
      try {
        await for (final chunk in res.stream.timeout(const Duration(seconds: 60))) {
          if (head.length < 4) head.addAll(chunk.take(4 - head.length));
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) {
            final p = got / total;
            if (progress == null || p - progress! >= .01 || p == 1) {
              progress = p;
              notifyListeners();
            }
          }
        }
      } finally {
        await sink.close();
      }
      if (!apkLooksComplete(head: head, got: got, contentLength: res.contentLength, releaseSize: u.size)) {
        try {
          await file.delete();
        } catch (_) {}
        throw const HttpException('incomplete');
      }
      state = UpdateState.idle;
      progress = null;
      notifyListeners();
      final r = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
      if (r.type != ResultType.done) await openInBrowser();
    } catch (_) {
      state = UpdateState.failed;
      progress = null;
      notifyListeners();
      await openInBrowser();
    } finally {
      client.close();
    }
  }

  /// The browser downloads the APK (fallback).
  Future<void> openInBrowser() async {
    final url = available?.apkUrl ?? VayroConfig.updateApkUrl;
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @visibleForTesting
  void debugSet({String? installedVersion, UpdateInfo? update}) {
    installed = installedVersion;
    available = update;
    _loaded = true;
    notifyListeners();
  }
}
