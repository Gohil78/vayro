// Random-access reads from a file this phone sends: a normal path, or a
// content:// document the picker returned without copying it (big files).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

abstract class ByteSource {
  /// Up to [length] bytes from [offset] (shorter only at the end of the file).
  Future<Uint8List> read(int offset, int length);
  Future<void> close();

  static bool isContent(String p) => p.startsWith('content://');

  static ByteSource open(String pathOrUri) => isContent(pathOrUri) ? ContentSource(pathOrUri) : FileSource(pathOrUri);

  /// Still readable? (a content:// grant can be revoked, a cache file deleted)
  static Future<bool> exists(String pathOrUri) async {
    if (!isContent(pathOrUri)) return File(pathOrUri).exists();
    final st = await ContentSource.stat(pathOrUri);
    return st != null && st.$1 >= 0;
  }

  /// Read the whole thing (only for files under the upload limit).
  static Future<Uint8List> readAll(String pathOrUri, int size) async {
    if (!isContent(pathOrUri)) return File(pathOrUri).readAsBytes();
    final s = ContentSource(pathOrUri);
    try {
      final b = BytesBuilder(copy: false);
      var off = 0;
      while (off < size) {
        final part = await s.read(off, size - off < ContentSource.block ? size - off : ContentSource.block);
        if (part.isEmpty) break;
        b.add(part);
        off += part.length;
      }
      return b.takeBytes();
    } finally {
      await s.close();
    }
  }
}

class FileSource implements ByteSource {
  FileSource(this.path);
  final String path;
  RandomAccessFile? _f;

  @override
  Future<Uint8List> read(int offset, int length) async {
    final f = _f ??= await File(path).open();
    await f.setPosition(offset);
    return f.read(length);
  }

  @override
  Future<void> close() async {
    final f = _f;
    _f = null;
    await f?.close();
  }
}

class ContentSource implements ByteSource {
  ContentSource(this.uri);
  final String uri;
  static const block = 1024 * 1024;
  static const _ch = MethodChannel('vayro/content');

  /// (size, display name) of a content:// document, null when unreadable.
  static Future<(int, String?)?> stat(String uri) async {
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('stat', {'uri': uri});
      if (m == null) return null;
      return ((m['size'] as num?)?.toInt() ?? -1, m['name'] as String?);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Uint8List> read(int offset, int length) async {
    final r = await _ch.invokeMethod<Uint8List>('read', {'uri': uri, 'offset': offset, 'length': length});
    if (r == null) throw const FileSystemException('content read failed');
    return r;
  }

  @override
  Future<void> close() async {
    try {
      await _ch.invokeMethod<void>('close', {'uri': uri});
    } catch (_) {}
  }
}
