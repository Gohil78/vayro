// Checks the Dart port (lib/crypto/e2e.dart) against the web app's real
// js/crypto.js, run in Node. Needs `node` (20+) on PATH; skipped otherwise.
//   flutter test test/crypto_interop_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/crypto/e2e.dart';

String get _script => '${Directory.current.path}/test/js/interop.mjs';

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

  test('JS → Dart: decrypt a message, blob and typing draft made by crypto.js', () async {
    final j = await _node(['gen']);
    final a = DeviceKeyPair.fromD(j['A']['d'] as String);
    final b = DeviceKeyPair.fromD(j['B']['d'] as String);
    // The public key derived from the stored scalar equals the JS public JWK.
    expect(a.publicJwk['x'], j['A']['x']);
    expect(a.publicJwk['y'], j['A']['y']);
    final row = (j['row'] as Map).cast<String, dynamic>();
    final senderPub = importPublicJwk({'kty': 'EC', 'crv': 'P-256', 'x': j['A']['x'], 'y': j['A']['y']});

    // Recipient B (slot = uid)
    final asB = await decryptMessage(row, j['uidB'], j['kidB'], b.privateKey, senderPub);
    expect(asB, j['payload']);
    // Sender's own copy (slot = "uid#kid")
    final asA = await decryptMessage(row, j['uidA'], j['kidA'], a.privateKey, senderPub);
    expect(asA, j['payload']);
    // Wrong device → otherdevice
    await expectLater(
      decryptMessage(row, j['uidB'], 'some-other-kid', b.privateKey, senderPub),
      throwsA(isA<DecryptError>().having((e) => e.code, 'code', 'otherdevice')),
    );

    final blob = j['blob'] as Map;
    final pt = await decryptBlob(fromB64(blob['data']), blob['key'], blob['iv']);
    expect(toB64(pt), blob['plain']);

    final bPubFromA = importPublicJwk({'kty': 'EC', 'crv': 'P-256', 'x': j['A']['x'], 'y': j['A']['y']});
    final dk = draftKey(b.privateKey, bPubFromA, j['chatId']);
    expect(await openText(dk, j['draft']['iv'], j['draft']['c']), 'typing…');

    final aJwk = {'x': j['A']['x'], 'y': j['A']['y']};
    final bJwk = {'x': j['B']['x'], 'y': j['B']['y']};
    expect(safetyNumber(j['uidA'], aJwk, j['uidB'], bJwk), j['safety']);
    expect(keyFingerprint(aJwk), j['fp']);
  }, skip: skip);

  test('Dart → JS: crypto.js decrypts what the Dart port encrypted', () async {
    final j = await _node(['gen']);
    final aPub = importPublicJwk({'kty': 'EC', 'crv': 'P-256', 'x': j['A']['x'], 'y': j['A']['y']});
    final bPub = importPublicJwk({'kty': 'EC', 'crv': 'P-256', 'x': j['B']['x'], 'y': j['B']['y']});
    final c = DeviceKeyPair.generate(); // a fresh key made by the Dart app
    const kidC = 'cccccccc-0000-4000-8000-000000000003';
    final chatId = j['chatId'] as String;
    const msgId = '66666666-6666-4666-8666-666666666666';
    final payload = {'t': 'Hello from Flutter ✅ નમસ્તે', 'm': {'name': 'b.bin', 'size': 42}};
    final enc = await encryptMessage(
      chatId: chatId,
      msgId: msgId,
      payload: payload,
      senderPriv: c.privateKey,
      senderKid: kidC,
      recipients: [
        Recipient(uid: j['uidA'], kid: j['kidA'], pub: aPub),
        Recipient(uid: j['uidB'], kid: j['kidB'], pub: bPub),
      ],
    );
    final row = {
      'id': msgId,
      'chat_id': chatId,
      'sender_kid': kidC,
      'ciphertext': enc.ciphertext,
      'iv': enc.iv,
      'keys': enc.keys,
    };
    final blobPlain = utf8.encode('file bytes ${'y' * 70000}');
    final blob = await encryptBlob(blobPlain);
    final dk = draftKey(c.privateKey, aPub, chatId);
    final draft = await sealText(dk, 'live draft ✍️');
    final f = File('${Directory.systemTemp.path}/vayro_interop_${DateTime.now().microsecondsSinceEpoch}.json');
    await f.writeAsString(jsonEncode({
      'A': j['A'],
      'B': j['B'],
      'uidA': j['uidA'],
      'kidA': j['kidA'],
      'uidB': j['uidB'],
      'kidB': j['kidB'],
      'Cpub': c.publicJwk,
      'row': row,
      'blob': {'data': toB64(blob.data), 'key': blob.key, 'iv': blob.iv},
      'draft': draft,
    }));
    final out = await _node(['verify', f.path]);
    await f.delete();
    expect(out['asA'], payload);
    expect(out['asB'], payload);
    expect(out['blob'] == toB64(blobPlain), isTrue, reason: 'blob decrypted by crypto.js differs');
    expect(out['draft'], 'live draft ✍️');
    expect(out['tamper'], 'bad');
  }, skip: skip);

  test('DeviceKeyPair round-trips through its stored scalar', () {
    final k = DeviceKeyPair.generate();
    final k2 = DeviceKeyPair.fromD(k.d);
    expect(k2.publicJwk, k.publicJwk);
    expect(k.publicJwk['x']!.length, 43); // 32 bytes base64url, no padding
  });

  test('HKDF-SHA256 matches RFC 5869 test case 1', () {
    List<int> hex(String s) => [for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];
    final okm = hkdfSha256(hex('0b' * 22), hex('000102030405060708090a0b0c'), hex('f0f1f2f3f4f5f6f7f8f9'), 42);
    expect(okm.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865');
  });
}
