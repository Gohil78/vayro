import 'dart:async';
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

  /// Bytes of decrypted files kept on this device.
  static Future<int> usedBytes() async {
    final r = await _root();
    var n = 0;
    if (!await r.exists()) return 0;
    await for (final f in r.list(recursive: true, followLinks: false)) {
      if (f is File) {
        try {
          n += await f.length();
        } catch (_) {}
      }
    }
    return n;
  }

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
  /// Never hangs: connecting, each chunk and the server's answer have time
  /// limits, and every failure is an [UploadFailure] with a reason to show.
  static Future<void> upload(SupabaseClient sb, String path, Uint8List data, void Function(double)? onProgress, {String bucket = 'media'}) async {
    final hc = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 30);
    try {
      final rq = await hc.postUrl(Uri.parse('${VayroConfig.supabaseUrl}/storage/v1/object/$bucket/$path')).timeout(const Duration(seconds: 25));
      _headers(sb).forEach(rq.headers.set);
      rq.headers.set('x-upsert', 'false');
      rq.headers.contentType = ContentType('application', 'octet-stream');
      rq.contentLength = data.length;
      // The server may refuse the upload (no permission, bucket missing) and
      // answer before the body is sent: watch for that answer in parallel.
      final answer = rq.done;
      var answered = false;
      answer.then((_) => answered = true, onError: (_) => answered = true);
      const chunk = 64 * 1024;
      onProgress?.call(0.001);
      for (var i = 0; i < data.length && !answered; i += chunk) {
        final end = i + chunk > data.length ? data.length : i + chunk;
        rq.add(Uint8List.sublistView(data, i, end));
        await rq.flush().timeout(const Duration(seconds: 45), onTimeout: () => throw const UploadFailure('The upload stalled (no network progress for 45 s).'));
        onProgress?.call(end / data.length);
      }
      final HttpClientResponse res;
      if (answered) {
        res = await answer.timeout(const Duration(seconds: 10));
        try {
          await rq.close();
        } catch (_) {}
      } else {
        res = await rq.close().timeout(const Duration(seconds: 90), onTimeout: () => throw const UploadFailure('The server did not answer the upload.'));
      }
      final body = await res.transform(const SystemEncoding().decoder).join().timeout(const Duration(seconds: 20), onTimeout: () => '');
      if (res.statusCode < 300 || res.statusCode == 409 || RegExp('already exists|Duplicate', caseSensitive: false).hasMatch(body)) return;
      throw UploadFailure.fromServer(res.statusCode, body);
    } on UploadFailure {
      rethrow;
    } on SocketException catch (e) {
      throw UploadFailure('No connection to the server (${e.message}).');
    } on HttpException catch (e) {
      throw UploadFailure('Network problem: ${e.message}');
    } on TimeoutException {
      throw const UploadFailure('The upload timed out.');
    } finally {
      hc.close(force: true);
    }
  }

  /// Download ciphertext from `media/<path>` with progress. Throws 'expired' when gone.
  static Future<Uint8List> download(SupabaseClient sb, String path, void Function(double)? onProgress, {String bucket = 'media'}) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse('${VayroConfig.supabaseUrl}/storage/v1/object/authenticated/$bucket/$path'));
      req.headers.addAll(_headers(sb));
      final res = await client.send(req).timeout(const Duration(seconds: 30));
      if (res.statusCode == 400 || res.statusCode == 404) throw const MediaExpired();
      if (res.statusCode >= 300) throw HttpException('Download failed (${res.statusCode})');
      final total = res.contentLength ?? 0;
      final b = BytesBuilder(copy: false);
      await for (final c in res.stream.timeout(const Duration(seconds: 45))) {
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

/// Why a file could not be uploaded, in words the user can act on.
class UploadFailure implements Exception {
  const UploadFailure(this.message);
  final String message;

  factory UploadFailure.fromServer(int status, String body) {
    final b = body.toLowerCase();
    if (status == 403 || b.contains('row-level security') || b.contains('unauthorized')) {
      return const UploadFailure('The server refused the file (storage permission). The Supabase SQL update must be run once.');
    }
    if (b.contains('bucket not found')) return const UploadFailure('The "media" storage bucket is missing on the server. Run the Supabase SQL update.');
    if (status == 413 || b.contains('too large') || b.contains('maximum allowed size')) return const UploadFailure('The file is too big for the server.');
    if (status == 401 || b.contains('jwt')) return const UploadFailure('Your login expired. Tap to retry.');
    final short = body.length > 120 ? body.substring(0, 120) : body;
    return UploadFailure('Upload failed ($status): $short');
  }

  @override
  String toString() => message;
}
