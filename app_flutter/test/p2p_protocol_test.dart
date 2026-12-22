import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/p2p_protocol.dart';

/// The phone-to-phone file protocol must match the website's js/p2p.js byte
/// for byte (same JSON keys, same message types), so app ⇄ web works.
void main() {
  group('DataChannel control messages (same JSON as JSON.stringify in js/p2p.js)', () {
    test('start / ack / done / end', () {
      expect(P2pProto.start(0), '{"t":"start","offset":0}');
      expect(P2pProto.start(4194304), '{"t":"start","offset":4194304}');
      expect(P2pProto.ack(8388608), '{"t":"ack","n":8388608}');
      expect(P2pProto.done(), '{"t":"done"}');
      expect(P2pProto.end(734003200), '{"t":"end","size":734003200}');
    });

    test('parses what the website sends', () {
      expect(P2pProto.parseControl('{"t":"start","offset":123}'), {'t': 'start', 'offset': 123});
      expect(P2pProto.parseControl('{"t":"end","size":5}')?['size'], 5);
      expect(P2pProto.parseControl('not json'), isNull);
      expect(P2pProto.parseControl('[1,2]'), isNull);
      expect(P2pProto.parseControl('{"x":1}'), isNull);
    });

    test('resume offset is clamped to the file', () {
      expect(P2pProto.clampOffset(-5, 100), 0);
      expect(P2pProto.clampOffset(50, 100), 50);
      expect(P2pProto.clampOffset(500, 100), 100);
      expect(P2pProto.clampOffset(null, 100), 0);
      expect(P2pProto.clampOffset(12.0, 100), 12);
    });
  });

  group('signalling (Realtime inbox event "ft")', () {
    test('shapes', () {
      expect(P2pProto.req('id1', 'c2Vj'), {'t': 'req', 'id': 'id1', 'sec': 'c2Vj'});
      expect(P2pProto.ready('id1', 'chat1', 'msg1'), {'t': 'ready', 'id': 'id1', 'chat': 'chat1', 'msg': 'msg1'});
      expect(P2pProto.offer('id1', {'type': 'offer', 'sdp': 'v=0'}), {'t': 'offer', 'id': 'id1', 'sdp': {'type': 'offer', 'sdp': 'v=0'}});
      expect(P2pProto.simple('pause', 'id1'), {'t': 'pause', 'id': 'id1'});
      expect(P2pProto.signalEvent, 'ft');
      expect(P2pProto.channelLabel, 'ft');
    });

    test('accepts website signals, rejects junk', () {
      final web = jsonDecode('{"t":"req","id":"a","sec":"b","from":"u2"}');
      expect(P2pProto.parseSignal(web)?['t'], 'req');
      expect(P2pProto.parseSignal({'t': 'answer', 'id': 'a', 'from': 'u2', 'sdp': {'type': 'answer', 'sdp': 'x'}}), isNotNull);
      expect(P2pProto.parseSignal({'t': 'answer', 'id': 'a', 'from': 'u2'}), isNull, reason: 'answer without sdp');
      expect(P2pProto.parseSignal({'t': 'req', 'id': 'a'}), isNull, reason: 'no sender');
      expect(P2pProto.parseSignal({'t': 'hack', 'id': 'a', 'from': 'u'}), isNull);
      expect(P2pProto.parseSignal('x'), isNull);
    });
  });

  group('chat message payload', () {
    test('same as the website: {t, m:{name,mime,size,p2p:{id,sec}}}', () {
      final p = P2pProto.payload(caption: 'movie', name: 'a.mkv', mime: 'video/x-matroska', size: 734003200, id: 'T', sec: 'S');
      expect(jsonEncode(p), '{"t":"movie","m":{"name":"a.mkv","mime":"video/x-matroska","size":734003200,"p2p":{"id":"T","sec":"S"}}}');
      expect(P2pProto.fromPayload(p), (id: 'T', sec: 'S'));
      expect(P2pProto.fromPayload({'t': 'x'}), isNull);
      expect(P2pProto.fromPayload({'m': {'name': 'a'}}), isNull);
    });

    test('secret is 16 random bytes in base64 (like the website)', () {
      final s = P2pProto.newSecret(Random(1));
      expect(base64.decode(s).length, 16);
      expect(P2pProto.newSecret(), isNot(P2pProto.newSecret()));
    });
  });

  group('chunking and flow control', () {
    test('pieces cover the file exactly, from any offset', () {
      for (final (from, size) in [(0, 0), (0, 1), (0, P2pProto.chunk), (0, P2pProto.chunk * 3 + 7), (P2pProto.chunk + 5, P2pProto.chunk * 4)]) {
        final ps = P2pProto.pieces(from, size).toList();
        var at = from;
        for (final (a, b) in ps) {
          expect(a, at);
          expect(b - a, inInclusiveRange(1, P2pProto.chunk));
          at = b;
        }
        expect(at, size < from ? from : size);
      }
    });

    test('sender waits for the receiver (64 MB window) and the channel buffer (8 MB)', () {
      const size = 1 << 30;
      expect(P2pProto.canSend(sent: 0, acked: 0, size: size, buffered: 0), isTrue);
      expect(P2pProto.canSend(sent: P2pProto.window, acked: 0, size: size, buffered: 0), isFalse);
      expect(P2pProto.canSend(sent: P2pProto.window, acked: 4 << 20, size: size, buffered: 0), isTrue);
      expect(P2pProto.canSend(sent: 10, acked: 0, size: size, buffered: P2pProto.high), isFalse);
      expect(P2pProto.canSend(sent: size, acked: 0, size: size, buffered: 0), isFalse);
      expect(P2pProto.chunk, lessThanOrEqualTo(256 * 1024), reason: 'browsers accept at most 256 KB per message');
    });
  });

  group('saved records', () {
    test('round trip; a live transfer is waiting again after a restart', () {
      final r = P2pRecord(id: 'i', role: 'recv', chatId: 'c', peer: 'p', name: 'n.zip', size: 100, mime: 'application/zip', sec: 's', status: 'active', done: 40, path: '/x');
      final back = P2pRecord.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
      expect(back.status, 'waiting');
      expect(back.done, 40);
      expect(back.path, '/x');
      expect(back.fraction, .4);
      expect(back.sending, isFalse);
      expect(back.finished, isFalse);
    });
  });
}
