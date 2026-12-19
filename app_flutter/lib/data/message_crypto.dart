import 'package:pointycastle/export.dart' as pc;
import 'package:supabase/supabase.dart';

import '../crypto/e2e.dart';

/// Result of decrypting one message row (port of App.decrypt()).
class Decrypted {
  const Decrypted({this.payload, this.err, this.deleted = false});
  final Map<String, dynamic>? payload;

  /// nokey | otherdevice | nosender | bad
  final String? err;
  final bool deleted;
}

class PeerKey {
  PeerKey(this.uid, this.kid, this.pub, this.jwk);
  final String uid;
  final String kid;
  final pc.ECPublicKey pub;
  final Map jwk;
}

/// Public-key cache + decryption for one signed-in device. Used by the app
/// and by the background push handler (pure Dart, no Flutter imports).
class MessageCrypto {
  MessageCrypto(this.sb, this.uid, this.kid, this.keyPair) {
    pubs[kid] = PeerKey(uid, kid, keyPair.publicKey, keyPair.publicJwk);
  }

  final SupabaseClient sb;
  final String uid;
  final String kid;
  final DeviceKeyPair keyPair;
  final Map<String, PeerKey> pubs = {};
  final Map<String, Decrypted> _cache = {};

  Future<void> prefetchKeys(Iterable<String?> kids) async {
    final need = kids.whereType<String>().where((k) => k.isNotEmpty && !pubs.containsKey(k)).toSet().toList();
    if (need.isEmpty) return;
    for (var i = 0; i < need.length; i += 100) {
      final part = need.sublist(i, i + 100 > need.length ? need.length : i + 100);
      final data = await sb.from('device_keys').select('id,user_id,public_key').inFilter('id', part);
      for (final r in data) {
        try {
          final jwk = r['public_key'] as Map;
          pubs[r['id'] as String] = PeerKey(r['user_id'] as String, r['id'] as String, importPublicJwk(jwk), jwk);
        } catch (_) {}
      }
    }
  }

  /// Remember a payload this device just encrypted (so it shows instantly).
  void remember(Map<String, dynamic> row, Map<String, dynamic> payload) {
    _cache['${row['id']}|${row['edited_at'] ?? ''}'] = Decrypted(payload: payload);
  }

  Future<Decrypted> decrypt(Map<String, dynamic> row) async {
    if (row['deleted_at'] != null) return const Decrypted(deleted: true);
    if (row['kind'] == 'system') return const Decrypted(payload: {'t': ''});
    final ck = '${row['id']}|${row['edited_at'] ?? ''}';
    final hit = _cache[ck];
    if (hit != null) return hit;
    Decrypted res;
    try {
      await prefetchKeys([row['sender_kid'] as String?]);
      final payload = await decryptMessage(row, uid, kid, keyPair.privateKey, pubs[row['sender_kid']]?.pub);
      res = Decrypted(payload: payload);
    } on DecryptError catch (e) {
      res = Decrypted(err: e.code);
    } catch (_) {
      res = const Decrypted(err: 'bad');
    }
    if (_cache.length > 3000) _cache.remove(_cache.keys.first);
    _cache[ck] = res;
    return res;
  }
}
