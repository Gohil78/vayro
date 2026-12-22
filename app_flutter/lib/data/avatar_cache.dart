// Profile photos kept on the phone, so chats and profiles show the real
// photos without a network (WhatsApp keeps them too). Public avatars only
// (the "avatars" bucket is public); message media has its own store.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class AvatarCache {
  static Directory? _dir;
  static final Set<String> _have = {};
  static final Set<String> _loading = {};

  /// Called once after sign-in. Until then [fileFor] returns null.
  static Future<void> init([Directory? dir]) async {
    if (_dir != null && dir == null) return;
    try {
      final d = dir ?? Directory('${(await getApplicationSupportDirectory()).path}/avatars');
      await d.create(recursive: true);
      _have
        ..clear()
        ..addAll(d.listSync().whereType<File>().map((f) => f.uri.pathSegments.last));
      _dir = d;
    } catch (_) {}
  }

  /// File name for a photo url (two 32-bit FNV-1a hashes, hex).
  static String keyOf(String url) {
    var a = 0x811c9dc5, b = 0x01000193 ^ url.length;
    for (final c in utf8.encode(url)) {
      a = ((a ^ c) * 0x01000193) & 0xFFFFFFFF;
      b = ((b ^ c) * 0x0100019B + 7) & 0xFFFFFFFF;
    }
    return '${a.toRadixString(16).padLeft(8, '0')}${b.toRadixString(16).padLeft(8, '0')}';
  }

  /// The saved photo for [url], or null (then it is saved in the background).
  static File? fileFor(String url) {
    final d = _dir;
    if (d == null) return null;
    final k = keyOf(url);
    if (_have.contains(k)) return File('${d.path}/$k');
    unawaited(_fetch(url, k));
    return null;
  }

  static Future<void> _fetch(String url, String k) async {
    final d = _dir;
    if (d == null || !_loading.add(k)) return;
    try {
      final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
      if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
        final f = File('${d.path}/$k');
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsBytes(r.bodyBytes, flush: true);
        await tmp.rename(f.path);
        _have.add(k);
      }
    } catch (_) {
    } finally {
      _loading.remove(k);
    }
  }

  static Future<void> clear() async {
    final d = _dir;
    _have.clear();
    _dir = null;
    try {
      if (d != null && await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
  }
}
