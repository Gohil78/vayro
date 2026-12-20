import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';

/// Encrypted media transfer (same storage bucket/paths as js/media.js) and the
/// decrypted copy kept on this device.
class MediaStore {
  static Directory? _dir;

  static Future<Directory> _root() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}/media');
    await d.create(recursive: true);
    return _dir = d;
  }

  static String _safe(String name) {
    final s = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
    return s.isEmpty ? 'file' : (s.length > 120 ? s.substring(s.length - 120) : s);
  }

  /// Decrypted file for a message, if this device already has it.
  static Future<String?> localPath(String msgId) async {
    final d = Directory('${(await _root()).path}/$msgId');
    if (!await d.exists()) return null;
    await for (final f in d.list()) {
      if (f is File) return f.path;
    }
    return null;
  }

  static Future<String> saveLocal(String msgId, String name, Uint8List bytes) async {
    final d = Directory('${(await _root()).path}/$msgId');
    await d.create(recursive: true);
    final f = File('${d.path}/${_safe(name)}');
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  static Future<Uint8List> readFile(String path) => File(path).readAsBytes();

  static Future<void> clearAll() async {
    final r = await _root();
    if (await r.exists()) await r.delete(recursive: true);
    _dir = null;
  }

  static Map<String, String> _headers(SupabaseClient sb) => {
        'Authorization': 'Bearer ${sb.auth.currentSession?.accessToken ?? VayroConfig.supabaseKey}',
        'apikey': VayroConfig.supabaseKey,
      };

  /// POST ciphertext to `media/<path>` with progress (port of uploadEncrypted()).
  /// Uses dart:io so each chunk is flushed to the socket before progress moves.
  static Future<void> upload(SupabaseClient sb, String path, Uint8List data, void Function(double)? onProgress) async {
    final hc = HttpClient();
    try {
      final rq = await hc.postUrl(Uri.parse('${VayroConfig.supabaseUrl}/storage/v1/object/media/$path'));
      _headers(sb).forEach(rq.headers.set);
      rq.headers.set('x-upsert', 'false');
      rq.headers.contentType = ContentType('application', 'octet-stream');
      rq.contentLength = data.length;
      const chunk = 128 * 1024;
      for (var i = 0; i < data.length; i += chunk) {
        final end = i + chunk > data.length ? data.length : i + chunk;
        rq.add(Uint8List.sublistView(data, i, end));
        await rq.flush();
        onProgress?.call(end / data.length);
      }
      final res = await rq.close();
      final body = await res.transform(const SystemEncoding().decoder).join();
      if (res.statusCode < 300 || res.statusCode == 409 || RegExp('already exists|Duplicate', caseSensitive: false).hasMatch(body)) return;
      throw HttpException('Upload failed (${res.statusCode}): ${body.length > 120 ? body.substring(0, 120) : body}');
    } on SocketException catch (e) {
      throw NetworkFailure(e.message);
    } finally {
      hc.close();
    }
  }

  /// Download ciphertext from `media/<path>` with progress. Throws 'expired' when gone.
  static Future<Uint8List> download(SupabaseClient sb, String path, void Function(double)? onProgress) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse('${VayroConfig.supabaseUrl}/storage/v1/object/authenticated/media/$path'));
      req.headers.addAll(_headers(sb));
      final res = await client.send(req);
      if (res.statusCode == 400 || res.statusCode == 404) throw const MediaExpired();
      if (res.statusCode >= 300) throw HttpException('Download failed (${res.statusCode})');
      final total = res.contentLength ?? 0;
      final b = BytesBuilder(copy: false);
      await for (final c in res.stream) {
        b.add(c);
        if (total > 0) onProgress?.call(b.length / total);
      }
      return b.takeBytes();
    } finally {
      client.close();
    }
  }
}

class MediaExpired implements Exception {
  const MediaExpired();
  @override
  String toString() => 'This file is no longer on the server';
}

class NetworkFailure implements Exception {
  const NetworkFailure(this.message);
  final String message;
  @override
  String toString() => 'Network problem: $message';
}
