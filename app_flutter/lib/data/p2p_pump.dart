// The data path of a phone-to-phone transfer, apart from WebRTC so it can be
// tested with a big synthetic file: the sender streams the file from disk in
// 1 MB blocks (never the whole file in memory), split into DataChannel
// messages; it waits while the channel queue is above [P2pProto.high]
// (woken by bufferedAmountLow) or while more than [P2pProto.window] bytes are
// not yet on the receiver's disk (woken by acks). The receiver appends to the
// file and acks every [P2pProto.ackEvery] bytes; a stall watchdog drops a
// connection that stopped moving so it reconnects and resumes from disk.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'byte_source.dart';
import 'p2p_protocol.dart';

/// The open DataChannel as the pump sees it.
abstract class ChunkChannel {
  bool get isOpen;

  /// Bytes queued in the channel, not yet handed to the network (asked
  /// from the native channel once per block, so it is exact).
  Future<int> buffered();
  Future<void> sendBinary(Uint8List data);
  Future<void> sendText(String text);
}

class SendPump {
  SendPump({required this.source, required this.size, required this.channel, int? chunk, this.block = 1024 * 1024, this.waitCap = const Duration(seconds: 20)})
      : chunk = chunk ?? P2pProto.chunk;

  final ByteSource source;
  final int size;
  final ChunkChannel channel;
  final int chunk;
  final int block;
  final Duration waitCap;

  int sent = 0;
  int acked = 0;
  bool stopped = false;
  bool endSent = false;
  bool running = false;
  DateTime lastProgress = DateTime.now();
  Completer<void>? _wake;

  /// The receiver said where to start (bytes it already has).
  void start(int offset) {
    sent = acked = offset.clamp(0, size);
    lastProgress = DateTime.now();
  }

  void onAck(int n) {
    final v = n.clamp(0, size);
    if (v > acked) {
      acked = v;
      lastProgress = DateTime.now();
    }
    wake();
  }

  /// bufferedAmountLow / bufferedAmount went down.
  void wake() {
    final w = _wake;
    _wake = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  void stop() {
    stopped = true;
    wake();
  }

  Future<bool> _blocked() async => sent - acked >= P2pProto.window || await channel.buffered() >= P2pProto.high;

  /// Runs until the whole file is queued and `end` is sent, or the channel
  /// closes / [stop] is called. Throws a FileSystemException when the file
  /// can't be read (the sender must pick it again).
  Future<void> run({bool Function()? paused}) async {
    if (running) return;
    running = true;
    try {
      while (!stopped && channel.isOpen && sent < size && !(paused?.call() ?? false)) {
        if (await _blocked()) {
          final w = _wake = Completer<void>();
          await w.future.timeout(waitCap, onTimeout: () {});
          continue;
        }
        final want = size - sent < block ? size - sent : block;
        final buf = await source.read(sent, want);
        if (buf.isEmpty) throw const FileSystemException('file is shorter than expected');
        var o = 0;
        while (o < buf.length && !stopped && channel.isOpen) {
          final end = o + chunk < buf.length ? o + chunk : buf.length;
          await channel.sendBinary(Uint8List.sublistView(buf, o, end));
          o = end;
        }
        sent += o;
        if (o < buf.length) break;
      }
      if (!stopped && sent >= size && !endSent && channel.isOpen) {
        endSent = true;
        await channel.sendText(P2pProto.end(size));
      }
    } finally {
      running = false;
    }
  }
}

/// Receiver: appends chunks in order and says when to ack.
class RecvWriter {
  RecvWriter(this.file, this.size, this.have)
      : written = have,
        lastAck = have;
  final RandomAccessFile file;
  final int size;
  final int have;
  int written;
  int lastAck;
  DateTime lastProgress = DateTime.now();
  Future<void> _chain = Future.value();

  static Future<RecvWriter> open(String path, int size) async {
    final f = File(path);
    final have = await f.exists() ? await f.length() : 0;
    if (have > size) throw const FileSystemException('local file is larger than expected');
    return RecvWriter(await f.open(mode: FileMode.append), size, have);
  }

  /// Queue a chunk; [onAck] gets the byte count to ack every 4 MB.
  Future<void> add(Uint8List data, void Function(int n) onAck) {
    return _chain = _chain.then((_) async {
      if (written + data.length > size) throw const FileSystemException('more bytes than the file size');
      await file.writeFrom(data);
      written += data.length;
      lastProgress = DateTime.now();
      if (written - lastAck >= P2pProto.ackEvery) {
        lastAck = written;
        onAck(written);
      }
    });
  }

  Future<void> get idle => _chain;

  Future<void> close() async {
    try {
      await _chain;
    } catch (_) {}
    try {
      await file.flush();
    } catch (_) {}
    await file.close();
  }
}

/// No bytes moved for this long while active: drop and resume.
const p2pStall = Duration(seconds: 45);

bool p2pStalled(DateTime lastProgress, [DateTime? now]) => (now ?? DateTime.now()).difference(lastProgress) > p2pStall;
