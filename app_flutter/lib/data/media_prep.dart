import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:mime/mime.dart';

/// Message kind for a file, like kindOf() in js/media.js.
String kindOfMime(String mime) {
  if (mime.startsWith('image/')) return 'image';
  if (mime.startsWith('video/')) return 'video';
  if (mime.startsWith('audio/')) return 'audio';
  return 'doc';
}

String mimeOf(String name, [List<int>? header]) => lookupMimeType(name, headerBytes: header) ?? 'application/octet-stream';

class PreparedImage {
  PreparedImage(this.bytes, this.w, this.h, this.th, this.mime);
  final Uint8List bytes;
  final int w, h;
  final String? th;
  final String mime;
}

/// Same as compressImage() on the web: max 1600 px JPEG (q 0.82) plus a
/// ~24 px blurred preview as a data URL that travels inside the encrypted
/// payload (`m.th`). GIFs are sent as they are. Runs in a background isolate.
Future<PreparedImage> prepareImage(Uint8List input, String mime) => compute(_prepare, (input, mime));

PreparedImage _prepare((Uint8List, String) a) {
  final (input, mime) = a;
  final decoded = img.decodeImage(input);
  if (decoded == null) return PreparedImage(input, 0, 0, null, mime);
  final src = img.bakeOrientation(decoded);
  final w0 = src.width, h0 = src.height;
  final s = 24 / (w0 > h0 ? w0 : h0);
  final tiny = img.copyResize(src, width: (w0 * s).round().clamp(1, 24), height: (h0 * s).round().clamp(1, 24));
  final th = 'data:image/jpeg;base64,${base64.encode(img.encodeJpg(tiny, quality: 50))}';
  if (mime == 'image/gif') return PreparedImage(input, w0, h0, th, mime);
  final scale = 1600 / (w0 > h0 ? w0 : h0);
  if (scale >= 1 && mime == 'image/jpeg') return PreparedImage(input, w0, h0, th, mime);
  final out = scale < 1 ? img.copyResize(src, width: (w0 * scale).round(), height: (h0 * scale).round()) : src;
  final jpg = img.encodeJpg(out, quality: 82);
  if (jpg.length > input.length && scale >= 1) return PreparedImage(input, w0, h0, th, mime);
  return PreparedImage(jpg, out.width, out.height, th, 'image/jpeg');
}
