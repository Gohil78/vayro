// Hidden-chats lock, the same format as js/prefs.js so a PIN set on the
// website opens hidden chats in the app and the other way round:
// {v:1, kind:'pin'|'password', salt:<b64 16 bytes>, iter:210000, hash:<b64 PBKDF2-SHA256 256 bits>}
// It syncs through profile_private.hidden_lock (2026-12-19 migration).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart' as pc;

import '../crypto/e2e.dart' show randomBytes;

class HiddenLock {
  HiddenLock(this.raw);
  final Map<String, dynamic> raw;

  String get kind => (raw['kind'] as String?) ?? 'pin';
  bool get isPin => kind == 'pin';

  static const iterations = 210000;

  /// New lock for `secret`. Slow on purpose (runs in a background isolate).
  static Future<HiddenLock> create(String secret, String kind) async {
    final salt = randomBytes(16);
    final hash = await compute(_hashArgs, (secret, salt, iterations));
    return HiddenLock({'v': 1, 'kind': kind, 'salt': base64.encode(salt), 'iter': iterations, 'hash': hash});
  }

  /// Verified secrets of this session, in memory only: lock hash → a quick
  /// SHA-256 of (salt, secret). After one slow PBKDF2 check the same PIN /
  /// password opens instantly until the app process ends; a wrong secret
  /// always pays the full PBKDF2 cost, and nothing is ever written to disk.
  static final Map<String, String> _verified = {};

  @visibleForTesting
  static void clearSessionCache() => _verified.clear();

  static String _quick(Uint8List salt, String secret) {
    final d = pc.SHA256Digest();
    return base64.encode(d.process(Uint8List.fromList([...salt, ...utf8.encode(secret)])));
  }

  Future<bool> check(String secret) async {
    try {
      final salt = base64.decode(raw['salt'] as String);
      final iter = (raw['iter'] as num?)?.toInt() ?? iterations;
      final want = raw['hash'] as String;
      final quick = _quick(salt, secret);
      final known = _verified[want];
      if (known != null && _same(known, quick)) return true;
      final h = await compute(_hashArgs, (secret, salt, iter));
      final ok = _same(h, want);
      if (ok) _verified[want] = quick;
      return ok;
    } catch (_) {
      return false;
    }
  }

  static bool _same(String a, String b) {
    if (a.length != b.length) return false;
    var x = 0;
    for (var i = 0; i < a.length; i++) {
      x |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return x == 0;
  }

  static bool validPin(String v) => RegExp(r'^\d{4,8}$').hasMatch(v);
  static bool validPassword(String v) => v.length >= 6;
}

String _hashArgs((String, Uint8List, int) a) => pbkdf2Sha256B64(a.$1, a.$2, a.$3);

/// PBKDF2-SHA256 → 32 bytes, base64 (same as crypto.subtle.deriveBits there).
///
/// 1.0.19: a fast loop instead of pointycastle's PBKDF2KeyDerivator, which
/// re-keyed HMAC and copied byte buffers on every one of the 210 000 rounds
/// (several seconds per unlock on a phone). Here the HMAC inner / outer pad
/// states are computed once and every round is exactly two SHA-256
/// compressions on 32-bit words. Same output, bit for bit.
String pbkdf2Sha256B64(String secret, Uint8List salt, int iter) => base64.encode(pbkdf2Sha256(Uint8List.fromList(utf8.encode(secret)), salt, iter));

/// The old (slow) implementation, kept for the equality test.
@visibleForTesting
String pbkdf2Sha256B64Reference(String secret, Uint8List salt, int iter) {
  final d = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))..init(pc.Pbkdf2Parameters(salt, iter, 32));
  return base64.encode(d.process(Uint8List.fromList(utf8.encode(secret))));
}

const _k256 = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, //
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];
const _h256 = <int>[0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];

/// One SHA-256 compression: `out` = compress(`h`, `w`[0..15]); w is expanded in place.
void _compress(Uint32List h, Uint32List w, Uint32List out) {
  for (var t = 16; t < 64; t++) {
    final x = w[t - 15], y = w[t - 2];
    final s0 = ((x >> 7) | (x << 25)) ^ ((x >> 18) | (x << 14)) ^ (x >> 3);
    final s1 = ((y >> 17) | (y << 15)) ^ ((y >> 19) | (y << 13)) ^ (y >> 10);
    w[t] = (s1 + w[t - 7] + s0 + w[t - 16]) & 0xffffffff;
  }
  var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
  for (var t = 0; t < 64; t++) {
    final s1 = (((e >> 6) | (e << 26)) ^ ((e >> 11) | (e << 21)) ^ ((e >> 25) | (e << 7))) & 0xffffffff;
    final ch = (e & f) ^ (~e & 0xffffffff & g);
    final t1 = (hh + s1 + ch + _k256[t] + w[t]) & 0xffffffff;
    final s0 = (((a >> 2) | (a << 30)) ^ ((a >> 13) | (a << 19)) ^ ((a >> 22) | (a << 10))) & 0xffffffff;
    final maj = (a & b) ^ (a & c) ^ (b & c);
    final t2 = (s0 + maj) & 0xffffffff;
    hh = g;
    g = f;
    f = e;
    e = (d + t1) & 0xffffffff;
    d = c;
    c = b;
    b = a;
    a = (t1 + t2) & 0xffffffff;
  }
  out[0] = h[0] + a;
  out[1] = h[1] + b;
  out[2] = h[2] + c;
  out[3] = h[3] + d;
  out[4] = h[4] + e;
  out[5] = h[5] + f;
  out[6] = h[6] + g;
  out[7] = h[7] + hh;
}

/// PBKDF2-HMAC-SHA256, 32-byte output (one block).
Uint8List pbkdf2Sha256(Uint8List password, Uint8List salt, int iter) {
  var key = password;
  if (key.length > 64) key = Uint8List.fromList(pc.SHA256Digest().process(key));
  final w = Uint32List(64);
  final h0 = Uint32List.fromList(_h256);
  final ipad = Uint32List(8), opad = Uint32List(8);
  for (final (state, pad) in [(ipad, 0x36), (opad, 0x5c)]) {
    for (var i = 0; i < 16; i++) {
      var v = 0;
      for (var j = 0; j < 4; j++) {
        final k = i * 4 + j;
        v = (v << 8) | ((k < key.length ? key[k] : 0) ^ pad);
      }
      w[i] = v;
    }
    _compress(h0, w, state);
  }
  // U1 = HMAC(P, salt || INT(1)): short message, done the ordinary way.
  final mac = pc.HMac(pc.SHA256Digest(), 64)..init(pc.KeyParameter(password));
  final u1 = mac.process(Uint8List.fromList([...salt, 0, 0, 0, 1]));
  final u = Uint32List(8), t = Uint32List(8), inner = Uint32List(8);
  for (var i = 0; i < 8; i++) {
    u[i] = (u1[i * 4] << 24) | (u1[i * 4 + 1] << 16) | (u1[i * 4 + 2] << 8) | u1[i * 4 + 3];
    t[i] = u[i];
  }
  for (var n = 1; n < iter; n++) {
    // inner = SHA256 state after (ipad block, u || padding for 96 bytes)
    for (var i = 0; i < 8; i++) {
      w[i] = u[i];
    }
    w[8] = 0x80000000;
    for (var i = 9; i < 15; i++) {
      w[i] = 0;
    }
    w[15] = 768;
    _compress(ipad, w, inner);
    for (var i = 0; i < 8; i++) {
      w[i] = inner[i];
    }
    w[8] = 0x80000000;
    for (var i = 9; i < 15; i++) {
      w[i] = 0;
    }
    w[15] = 768;
    _compress(opad, w, u);
    for (var i = 0; i < 8; i++) {
      t[i] ^= u[i];
    }
  }
  final out = Uint8List(32);
  for (var i = 0; i < 8; i++) {
    out[i * 4] = t[i] >> 24;
    out[i * 4 + 1] = (t[i] >> 16) & 0xff;
    out[i * 4 + 2] = (t[i] >> 8) & 0xff;
    out[i * 4 + 3] = t[i] & 0xff;
  }
  return out;
}
