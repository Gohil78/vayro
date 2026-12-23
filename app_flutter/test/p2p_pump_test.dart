// A 1.5 GB synthetic file through the sender pump and the receiver writer,
// with a dropped connection in the middle that resumes from the bytes on
// disk. Checks: same bytes at the end, the channel queue never goes over
// libwebrtc's 16 MB limit, the sender never runs more than the window ahead
// of the receiver's disk, and the file is read in blocks (never whole).
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/byte_source.dart';
import 'package:vayro/data/p2p_protocol.dart';
import 'package:vayro/data/p2p_pump.dart';

class _CountingSource implements ByteSource {
  _CountingSource(this.inner);
  final ByteSource inner;
  int maxRead = 0;
  @override
  Future<Uint8List> read(int offset, int length) {
    maxRead = max(maxRead, length);
    return inner.read(offset, length);
  }

  @override
  Future<void> close() => inner.close();
}

/// In-memory DataChannel: queued bytes drain asynchronously into the writer.
class _FakeChannel implements ChunkChannel {
  _FakeChannel(this.writer, {this.dropAt});
  final RecvWriter writer;
  final int? dropAt;
  late SendPump pump;
  bool open = true;
  int queued = 0;
  int maxQueued = 0;
  int maxAhead = 0;
  int delivered = 0;

  @override
  bool get isOpen => open;
  @override
  Future<int> buffered() async => queued;

  @override
  Future<void> sendBinary(Uint8List data) async {
    if (!open) throw StateError('closed');
    queued += data.length;
    maxQueued = max(maxQueued, queued);
    maxAhead = max(maxAhead, pump.sent + data.length - pump.acked);
    // the network drains in the background
    unawaited(Future<void>(() async {
      if (!open) return;
      queued -= data.length;
      delivered += data.length;
      if (dropAt != null && writer.written + data.length > dropAt!) {
        open = false; // connection lost mid-file
        pump.stop();
        return;
      }
      await writer.add(data, (n) => pump.onAck(n));
      if (queued < P2pProto.low) pump.wake();
    }));
  }

  @override
  Future<void> sendText(String text) async {}
}

Future<void> _makeSource(File f, int size) async {
  final r = await f.open(mode: FileMode.write);
  // Sparse file with a stamped 64 KB block every 32 MB (fast to create).
  for (var off = 0; off < size; off += 32 * 1024 * 1024) {
    final b = Uint8List(64 * 1024);
    for (var i = 0; i < b.length; i++) {
      b[i] = (off ~/ 1048576 + i * 31) & 0xff;
    }
    await r.setPosition(off);
    await r.writeFrom(b, 0, min(b.length, size - off));
  }
  await r.truncate(size);
  await r.close();
}

Future<bool> _same(File a, File b) async {
  if (await a.length() != await b.length()) return false;
  final ra = await a.open(), rb = await b.open();
  try {
    const blk = 8 * 1024 * 1024;
    while (true) {
      final x = await ra.read(blk), y = await rb.read(blk);
      if (x.length != y.length) return false;
      if (x.isEmpty) return true;
      for (var i = 0; i < x.length; i += 4096) {
        if (x[i] != y[i]) return false;
      }
      // full compare of the stamped blocks
      for (var i = 0; i < x.length; i++) {
        if (x[i] != y[i]) return false;
      }
    }
  } finally {
    await ra.close();
    await rb.close();
  }
}

void main() {
  test('1.5 GB file: streamed, backpressured, resumes after a drop', () async {
    const size = 1536 * 1024 * 1024 + 12345; // 1.5 GB and an odd tail
    final dir = await Directory.systemTemp.createTemp('p2p');
    final src = File('${dir.path}/big.bin');
    final dst = File('${dir.path}/recv.bin');
    try {
      await _makeSource(src, size);
      final source = _CountingSource(FileSource(src.path));

      // 1st connection: drops at ~40 %.
      var w = await RecvWriter.open(dst.path, size);
      var ch = _FakeChannel(w, dropAt: (size * 0.4).toInt());
      var pump = ch.pump = SendPump(source: source, size: size, channel: ch, chunk: 256 * 1024);
      pump.start(w.have);
      await pump.run();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await w.idle;
      await w.close();
      final firstPart = await dst.length();
      expect(firstPart, greaterThan(0));
      expect(firstPart, lessThan(size));
      expect(pump.endSent, isFalse);

      // 2nd connection: the receiver says how much it has, the sender resumes.
      w = await RecvWriter.open(dst.path, size);
      expect(w.have, firstPart);
      ch = _FakeChannel(w);
      pump = ch.pump = SendPump(source: source, size: size, channel: ch, chunk: 64 * 1024);
      pump.start(w.have);
      await pump.run();
      while (w.written < size) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await w.close();
      expect(pump.endSent, isTrue);
      expect(ch.delivered, size - firstPart, reason: 'resumed, not restarted');
      expect(ch.maxQueued, lessThanOrEqualTo(16 * 1024 * 1024), reason: 'channel queue stays under the 16 MB limit');
      expect(ch.maxAhead, lessThanOrEqualTo(P2pProto.window + 1024 * 1024));
      expect(source.maxRead, lessThanOrEqualTo(1024 * 1024), reason: 'read in 1 MB blocks');
      expect(await _same(src, dst), isTrue);
    } finally {
      await dir.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('receiver refuses more bytes than the file size', () async {
    final dir = await Directory.systemTemp.createTemp('p2p');
    try {
      final w = await RecvWriter.open('${dir.path}/x', 10);
      await w.add(Uint8List(8), (_) {});
      expect(w.add(Uint8List(8), (_) {}), throwsA(isA<FileSystemException>()));
      await w.close().catchError((Object _) {});
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('stall detection', () {
    final now = DateTime(2026, 1, 1, 12);
    expect(p2pStalled(now.subtract(const Duration(seconds: 10)), now), isFalse);
    expect(p2pStalled(now.subtract(const Duration(seconds: 50)), now), isTrue);
  });
}
