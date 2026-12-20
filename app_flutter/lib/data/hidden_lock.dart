// Hidden-chats lock, the same format as js/prefs.js so a PIN set on the
// website opens hidden chats in the app and the other way round:
// {v:1, kind:'pin'|'password', salt:<b64 16 bytes>, iter:210000, hash:<b64 PBKDF2-SHA256 256 bits>}
// It syncs through profile_private.hidden_lock (2026-12-19 migration).
import 'dart:convert';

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

  Future<bool> check(String secret) async {
    try {
      final salt = base64.decode(raw['salt'] as String);
      final iter = (raw['iter'] as num?)?.toInt() ?? iterations;
      final h = await compute(_hashArgs, (secret, salt, iter));
      return h == raw['hash'];
    } catch (_) {
      return false;
    }
  }

  static bool validPin(String v) => RegExp(r'^\d{4,8}$').hasMatch(v);
  static bool validPassword(String v) => v.length >= 6;
}

String _hashArgs((String, Uint8List, int) a) => pbkdf2Sha256B64(a.$1, a.$2, a.$3);

/// PBKDF2-SHA256 → 32 bytes, base64 (same as crypto.subtle.deriveBits there).
String pbkdf2Sha256B64(String secret, Uint8List salt, int iter) {
  final d = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))..init(pc.Pbkdf2Parameters(salt, iter, 32));
  return base64.encode(d.process(Uint8List.fromList(utf8.encode(secret))));
}
