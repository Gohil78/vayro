// End-to-end encryption, ported byte for byte from the web app's js/crypto.js.
//
// Device key: ECDH P-256. The public key is published as a JWK {kty,crv,x,y}
// in `device_keys.public_key`; the private key never leaves this device.
// Per message: random 256-bit content key (CEK) encrypts the JSON payload with
// AES-256-GCM (12-byte IV, 16-byte tag appended, AAD = "chatId|messageId").
// The CEK is wrapped for every member device with a per-chat pairwise key:
//     wrapKey = HKDF-SHA256( ECDH(myPriv, theirPub) (32-byte X),
//                            salt = "hush/v1/<chatId>", info = "hush message key wrap", L = 32 )
//     keys[slot] = { w: b64(AES-GCM(wrapKey, wiv, CEK, AAD = "msgId|slot")), iv: b64(wiv), kid }
// slot = the user id, or "uid#kid" for an extra copy (the sender's own device
// when the account's active key is on another device).
// Media: each file gets its own random AES-256-GCM key + IV (no AAD); key and
// IV travel inside the encrypted payload as `m.k` / `m.iv`.
// Base64 is standard base64 WITH padding (btoa); JWK x/y are base64url, no padding.
//
// Pure Dart (no Flutter imports) so it also runs in `dart test` and in the
// background push isolate.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as cg;
import 'package:pointycastle/export.dart' as pc;

final _rnd = Random.secure();
final _aes = cg.AesGcm.with256bits();

Uint8List randomBytes(int n) {
  final out = Uint8List(n);
  for (var i = 0; i < n; i++) {
    out[i] = _rnd.nextInt(256);
  }
  return out;
}

String toB64(List<int> bytes) => base64.encode(bytes);
Uint8List fromB64(String s) => base64.decode(s);

String _b64url(List<int> b) => base64Url.encode(b).replaceAll('=', '');
Uint8List _fromB64url(String s) {
  var t = s.replaceAll('-', '+').replaceAll('_', '/');
  while (t.length % 4 != 0) {
    t += '=';
  }
  return base64.decode(t);
}

Uint8List _bigToBytes(BigInt v, int len) {
  final out = Uint8List(len);
  var x = v;
  for (var i = len - 1; i >= 0; i--) {
    out[i] = (x & BigInt.from(0xff)).toInt();
    x = x >> 8;
  }
  return out;
}

BigInt _bytesToBig(List<int> b) {
  var r = BigInt.zero;
  for (final x in b) {
    r = (r << 8) | BigInt.from(x);
  }
  return r;
}

final pc.ECDomainParameters _p256 = pc.ECCurve_secp256r1();

/// A P-256 key pair for this device (private scalar kept only on the device).
class DeviceKeyPair {
  DeviceKeyPair(this.privateKey, this.publicKey);
  final pc.ECPrivateKey privateKey;
  final pc.ECPublicKey publicKey;

  /// Public JWK exactly as the web app stores it: {kty, crv, x, y}.
  Map<String, String> get publicJwk => publicKeyToJwk(publicKey);

  /// Private scalar as base64url (32 bytes), for secure storage on this device.
  String get d => _b64url(_bigToBytes(privateKey.d!, 32));

  static DeviceKeyPair generate() {
    final seed = randomBytes(32);
    final rnd = pc.FortunaRandom()..seed(pc.KeyParameter(seed));
    final gen = pc.ECKeyGenerator()
      ..init(pc.ParametersWithRandom(pc.ECKeyGeneratorParameters(_p256), rnd));
    final pair = gen.generateKeyPair();
    return DeviceKeyPair(pair.privateKey, pair.publicKey);
  }

  /// Rebuild from the stored private scalar (base64url) — the public key is derived.
  static DeviceKeyPair fromD(String d) {
    final priv = pc.ECPrivateKey(_bytesToBig(_fromB64url(d)), _p256);
    final q = (_p256.G * priv.d)!;
    return DeviceKeyPair(priv, pc.ECPublicKey(q, _p256));
  }
}

Map<String, String> publicKeyToJwk(pc.ECPublicKey pub) {
  final q = pub.Q!;
  return {
    'kty': 'EC',
    'crv': 'P-256',
    'x': _b64url(_bigToBytes(q.x!.toBigInteger()!, 32)),
    'y': _b64url(_bigToBytes(q.y!.toBigInteger()!, 32)),
  };
}

/// Import a peer's public JWK. Throws if it is not a valid P-256 point.
pc.ECPublicKey importPublicJwk(Map jwk) {
  if (jwk['kty'] != 'EC' || jwk['crv'] != 'P-256') {
    throw const FormatException('not a P-256 key');
  }
  final x = _bytesToBig(_fromB64url(jwk['x'] as String));
  final y = _bytesToBig(_fromB64url(jwk['y'] as String));
  if (!_onCurve(x, y)) throw const FormatException('point not on curve');
  return pc.ECPublicKey(_p256.curve.createPoint(x, y), _p256);
}

// P-256: y² = x³ − 3x + b (mod p)
final BigInt _pP = BigInt.parse('ffffffff00000001000000000000000000000000ffffffffffffffffffffffff', radix: 16);
final BigInt _pB = BigInt.parse('5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b', radix: 16);
bool _onCurve(BigInt x, BigInt y) {
  if (x < BigInt.zero || x >= _pP || y < BigInt.zero || y >= _pP) return false;
  final lhs = (y * y) % _pP;
  final rhs = (x * x * x - BigInt.from(3) * x + _pB) % _pP;
  return lhs == rhs;
}

/// WebCrypto deriveBits({name:'ECDH'}, 256): the 32-byte big-endian X coordinate.
Uint8List ecdh(pc.ECPrivateKey priv, pc.ECPublicKey pub) {
  final agreement = pc.ECDHBasicAgreement()..init(priv);
  return _bigToBytes(agreement.calculateAgreement(pub), 32);
}

Uint8List _hmac(List<int> key, List<int> data) {
  final h = pc.HMac(pc.SHA256Digest(), 64)..init(pc.KeyParameter(Uint8List.fromList(key)));
  return h.process(Uint8List.fromList(data));
}

/// RFC 5869 HKDF-SHA256 (what WebCrypto's HKDF deriveKey does).
Uint8List hkdfSha256(List<int> ikm, List<int> salt, List<int> info, int length) {
  final prk = _hmac(salt.isEmpty ? Uint8List(32) : salt, ikm);
  final out = BytesBuilder();
  var t = Uint8List(0);
  var i = 1;
  while (out.length < length) {
    t = _hmac(prk, [...t, ...info, i]);
    out.add(t);
    i++;
  }
  return Uint8List.fromList(out.toBytes().sublist(0, length));
}

/// AES-256-GCM like WebCrypto: returns ciphertext || 16-byte tag.
Future<Uint8List> aesGcmEncrypt(List<int> key, List<int> iv, List<int> plain, {List<int> aad = const []}) async {
  final box = await _aes.encrypt(plain, secretKey: cg.SecretKey(key), nonce: iv, aad: aad);
  final out = Uint8List(box.cipherText.length + 16);
  out.setAll(0, box.cipherText);
  out.setAll(box.cipherText.length, box.mac.bytes);
  return out;
}

/// AES-256-GCM decrypt of ciphertext || tag. Throws on a bad tag.
Future<Uint8List> aesGcmDecrypt(List<int> key, List<int> iv, List<int> data, {List<int> aad = const []}) async {
  if (data.length < 16) throw const FormatException('ciphertext too short');
  final ct = data.sublist(0, data.length - 16);
  final mac = cg.Mac(data.sublist(data.length - 16));
  final pt = await _aes.decrypt(cg.SecretBox(ct, nonce: iv, mac: mac), secretKey: cg.SecretKey(key), aad: aad);
  return pt is Uint8List ? pt : Uint8List.fromList(pt);
}

List<int> _utf8(String s) => utf8.encode(s);

// Wrap keys are cached per "senderKid>recipientKid@chat" like the web app.
final Map<String, Uint8List> _wrapCache = {};
Uint8List _wrapKey(pc.ECPrivateKey myPriv, pc.ECPublicKey theirPub, String chatId, String? cacheId) {
  if (cacheId != null) {
    final hit = _wrapCache[cacheId];
    if (hit != null) return hit;
  }
  final bits = ecdh(myPriv, theirPub);
  final key = hkdfSha256(bits, _utf8('hush/v1/$chatId'), _utf8('hush message key wrap'), 32);
  if (cacheId != null) {
    if (_wrapCache.length > 500) _wrapCache.remove(_wrapCache.keys.first);
    _wrapCache[cacheId] = key;
  }
  return key;
}

void clearKeyCache() {
  _wrapCache.clear();
  _draftCache.clear();
}

class Recipient {
  Recipient({required this.uid, required this.kid, required this.pub, this.slot});
  final String uid;
  final String kid;
  final pc.ECPublicKey pub;
  final String? slot;
}

class EncryptedMessage {
  EncryptedMessage(this.ciphertext, this.iv, this.keys);
  final String ciphertext;
  final String iv;
  final Map<String, Map<String, String>> keys;
}

/// Port of encryptMessage(). `recipients` must include the sender.
Future<EncryptedMessage> encryptMessage({
  required String chatId,
  required String msgId,
  required Map<String, dynamic> payload,
  required pc.ECPrivateKey senderPriv,
  required String senderKid,
  required List<Recipient> recipients,
}) async {
  final cek = randomBytes(32);
  final iv = randomBytes(12);
  final ct = await aesGcmEncrypt(cek, iv, _utf8(jsonEncode(payload)), aad: _utf8('$chatId|$msgId'));
  final keys = <String, Map<String, String>>{};
  for (final r in recipients) {
    final slot = r.slot ?? r.uid;
    final wk = _wrapKey(senderPriv, r.pub, chatId, '$senderKid>${r.kid}@$chatId');
    final wiv = randomBytes(12);
    final w = await aesGcmEncrypt(wk, wiv, cek, aad: _utf8('$msgId|$slot'));
    keys[slot] = {'w': toB64(w), 'iv': toB64(wiv), 'kid': r.kid};
  }
  cek.fillRange(0, cek.length, 0);
  return EncryptedMessage(toB64(ct), toB64(iv), keys);
}

class DecryptError implements Exception {
  DecryptError(this.code);
  /// nokey | otherdevice | nosender | bad
  final String code;
  @override
  String toString() => 'DecryptError($code)';
}

/// Port of decryptMessage(). `row` is the message row from the server.
Future<Map<String, dynamic>> decryptMessage(
  Map<String, dynamic> row,
  String myUid,
  String myKid,
  pc.ECPrivateKey myPriv,
  pc.ECPublicKey? senderPub,
) async {
  final keys = row['keys'] is Map ? row['keys'] as Map : const {};
  var slot = myUid;
  var entry = keys[myUid] as Map?;
  final alt = keys['$myUid#$myKid'] as Map?;
  if (alt != null && (entry == null || entry['kid'] != myKid)) {
    entry = alt;
    slot = '$myUid#$myKid';
  }
  if (entry == null) throw DecryptError('nokey');
  if (entry['kid'] != myKid) throw DecryptError('otherdevice');
  if (senderPub == null) throw DecryptError('nosender');
  try {
    final chatId = row['chat_id'] as String;
    final id = row['id'] as String;
    final wk = _wrapKey(myPriv, senderPub, chatId, '$myKid<${row['sender_kid']}@$chatId');
    final cek = await aesGcmDecrypt(wk, fromB64(entry['iv'] as String), fromB64(entry['w'] as String), aad: _utf8('$id|$slot'));
    final pt = await aesGcmDecrypt(cek, fromB64(row['iv'] as String), fromB64(row['ciphertext'] as String), aad: _utf8('$chatId|$id'));
    final j = jsonDecode(utf8.decode(pt));
    return (j as Map).cast<String, dynamic>();
  } catch (_) {
    throw DecryptError('bad');
  }
}

class EncryptedBlob {
  EncryptedBlob(this.data, this.key, this.iv);
  final Uint8List data;
  final String key;
  final String iv;
}

/// Port of encryptBlob(): random key + IV, no AAD. Key/IV are base64.
Future<EncryptedBlob> encryptBlob(List<int> bytes) async {
  final raw = randomBytes(32);
  final iv = randomBytes(12);
  final data = await aesGcmEncrypt(raw, iv, bytes);
  return EncryptedBlob(data, toB64(raw), toB64(iv));
}

Future<Uint8List> decryptBlob(List<int> data, String keyB64, String ivB64) =>
    aesGcmDecrypt(fromB64(keyB64), fromB64(ivB64), data);

/// Safety number (60 digits as twelve 5-digit groups), same as the web app.
List<String> safetyNumber(String uidA, Map jwkA, String uidB, Map jwkB) {
  String part(String uid, Map jwk) {
    var h = Uint8List.fromList(_utf8('$uid|${jwk['x']}|${jwk['y']}'));
    for (var i = 0; i < 1024; i++) {
      h = pc.SHA512Digest().process(h);
    }
    final sb = StringBuffer();
    for (var i = 0; i < 6; i++) {
      final n = (h[i * 5] * 4294967296 + h[i * 5 + 1] * 16777216 + h[i * 5 + 2] * 65536 + h[i * 5 + 3] * 256 + h[i * 5 + 4]) % 100000;
      sb.write(n.toString().padLeft(5, '0'));
    }
    return sb.toString();
  }

  final a = part(uidA, jwkA), b = part(uidB, jwkB);
  final full = uidA.compareTo(uidB) < 0 ? a + b : b + a;
  return [for (var i = 0; i < full.length; i += 5) full.substring(i, i + 5)];
}

/// Short fingerprint of one key (shown in settings).
String keyFingerprint(Map jwk) {
  final h = pc.SHA256Digest().process(Uint8List.fromList(_utf8('${jwk['x']}${jwk['y']}')));
  final hex = h.sublist(0, 8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return [for (var i = 0; i < hex.length; i += 4) hex.substring(i, i + 4)].join(' ').toUpperCase();
}

// ---- live typing preview key (port of draftKey / sealText / openText)
final Map<String, Uint8List> _draftCache = {};
Uint8List draftKey(pc.ECPrivateKey myPriv, pc.ECPublicKey theirPub, String chatId, [String? cacheId]) {
  if (cacheId != null && _draftCache.containsKey(cacheId)) return _draftCache[cacheId]!;
  final key = hkdfSha256(ecdh(myPriv, theirPub), _utf8('hush/draft/v1/$chatId'), _utf8('hush typing preview'), 32);
  if (cacheId != null) {
    if (_draftCache.length > 100) _draftCache.remove(_draftCache.keys.first);
    _draftCache[cacheId] = key;
  }
  return key;
}

Future<Map<String, String>> sealText(List<int> key, String text) async {
  final iv = randomBytes(12);
  final c = await aesGcmEncrypt(key, iv, _utf8(text));
  return {'iv': toB64(iv), 'c': toB64(c)};
}

Future<String> openText(List<int> key, String iv, String c) async =>
    utf8.decode(await aesGcmDecrypt(key, fromB64(iv), fromB64(c)));
