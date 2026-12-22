// Status made on the website opens in the app and the other way round:
// js/status.js (via the real js/crypto.js under Node) ⇄ lib/data/status_store.dart.
//   flutter test test/status_interop_test.dart   (needs node 20+, skipped otherwise)
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/crypto/e2e.dart';
import 'package:vayro/data/status_store.dart';

String get _script => '${Directory.current.path}/test/js/status.mjs';

bool get _hasNode {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

Future<Map<String, dynamic>> _node(List<String> args) async {
  final r = await Process.run('node', [_script, ...args]);
  if (r.exitCode != 0) fail('node failed: ${r.stderr}');
  return (jsonDecode((r.stdout as String).trim()) as Map).cast<String, dynamic>();
}

void main() {
  final skip = _hasNode ? false : 'node is not installed';

  test('web → app: text and photo statuses posted by the website open in the app', () async {
    final j = await _node(['gen']);
    final b = DeviceKeyPair.fromD(j['B']['d'] as String);
    final a = DeviceKeyPair.fromD(j['A']['d'] as String);
    final aPub = importPublicJwk({'kty': 'EC', 'crv': 'P-256', 'x': j['A']['x'], 'y': j['A']['y']});
    for (final k in ['text', 'photo']) {
      final it = StatusItem(((j[k] as Map)['row'] as Map).cast<String, dynamic>());
      expect(it.cryptoRow['chat_id'], 'status:${j['uidA']}');
      final asB = await decryptMessage(it.cryptoRow, j['uidB'], j['kidB'], b.privateKey, aPub);
      expect(asB, (j[k] as Map)['payload']);
      // the poster's own copy
      expect(await decryptMessage(it.cryptoRow, j['uidA'], j['kidA'], a.privateKey, aPub), (j[k] as Map)['payload']);
      it.payload = asB;
      if (k == 'text') {
        expect(it.text, 'Good morning ☀️ સુપ્રભાત');
        expect(it.bg, '#7E57C2');
      } else {
        expect(it.kind, 'image');
        expect(it.mediaPath, '${j['uidA']}/${it.id}.bin');
        final m = it.media!;
        final plain = await decryptBlob(fromB64(j['photo']['data'] as String), m['k'] as String, m['iv'] as String);
        expect(toB64(plain), j['photo']['plain']);
      }
    }
  }, skip: skip);

  test('app → web: a status posted by the app opens on the website', () async {
    final j = await _node(['gen']);
    final bPub = importPublicJwk({'kty': 'EC', 'crv': 'P-256', 'x': j['B']['x'], 'y': j['B']['y']});
    final c = DeviceKeyPair.generate();
    const kidC = 'cccccccc-0000-4000-8000-000000000003', owner = '99999999-9999-4999-8999-999999999999', id = '12121212-1212-4121-8121-121212121212';
    final payload = {'t': 'From the app 📱', 'bg': statusColors[3]};
    final enc = await encryptMessage(chatId: 'status:$owner', msgId: id, payload: payload, senderPriv: c.privateKey, senderKid: kidC, recipients: [
      Recipient(uid: j['uidB'], kid: j['kidB'], pub: bPub),
      Recipient(uid: owner, kid: kidC, pub: c.publicKey),
    ]);
    final row = {'id': id, 'user_id': owner, 'kind': 'text', 'sender_kid': kidC, 'ciphertext': enc.ciphertext, 'iv': enc.iv, 'keys': enc.keys};
    final f = File('${Directory.systemTemp.path}/vayro_status_${DateTime.now().microsecondsSinceEpoch}.json');
    await f.writeAsString(jsonEncode({'B': j['B'], 'uidB': j['uidB'], 'kidB': j['kidB'], 'Cpub': c.publicJwk, 'row': row}));
    final out = await _node(['verify', f.path]);
    await f.delete();
    expect(out['asB'], payload);
    expect(out['otherOwner'], 'bad');
  }, skip: skip);
}
