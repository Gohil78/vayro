import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/calls/call_manager.dart';
import 'package:vayro/config.dart';

void main() {
  test('call log entries read the website shape (hush.calls.<uid>)', () {
    final e = CallLogEntry({'id': 'c1', 'peer': 'u1', 'video': true, 'out': false, 'result': 'declined-in', 'at': 1700000000000, 'dur': 0});
    expect(e.peer, 'u1');
    expect(e.video, isTrue);
    expect(e.out, isFalse);
    expect(e.missed, isTrue);
    expect(e.at.millisecondsSinceEpoch, 1700000000000);
    final a = CallLogEntry({'id': 'c2', 'peer': 'u2', 'video': false, 'out': true, 'result': 'answered', 'at': 1700000000000, 'dur': 65});
    expect(a.missed, isFalse);
    expect(a.dur, 65);
  });

  test('ICE servers are the same as config.js (Google STUN, TURN only when set)', () {
    final s = VayroConfig.iceServers;
    expect(s.first['urls'], containsAll(['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302']));
    expect(s.length, (VayroConfig.turn['urls'] ?? '').isEmpty ? 1 : 2);
  });
}
