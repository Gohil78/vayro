import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../crypto/e2e.dart';

/// Encrypted key/value storage (Android Keystore / iOS Keychain). Reads go to
/// the platform each time, so the main isolate and the background push
/// isolate always see the same values.
class SecureStore {
  static const _s = FlutterSecureStorage();

  static Future<String?> read(String key) async {
    try {
      return await _s.read(key: key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String key, String? value) => _s.write(key: key, value: value);
  static Future<void> delete(String key) => _s.delete(key: key);
}

/// Where the Supabase session lives. Shared with the background push isolate,
/// which may refresh the token while the app is closed (see SessionSync).
class SecureSessionStorage extends LocalStorage {
  static const key = 'vayro.session';

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => (await SecureStore.read(key)) != null;

  @override
  Future<String?> accessToken() => SecureStore.read(key);

  @override
  Future<void> removePersistedSession() => SecureStore.delete(key);

  @override
  Future<void> persistSession(String persistSessionString) => SecureStore.write(key, persistSessionString);
}

/// This device's E2E key for one account: {kid, d}. `kid` is the id of the
/// public key row in `device_keys`; `d` is the private scalar (never uploaded).
class StoredDeviceKey {
  StoredDeviceKey(this.kid, this.pair);
  final String kid;
  final DeviceKeyPair pair;

  static String _k(String uid) => 'vayro.device.$uid';

  static Future<StoredDeviceKey?> load(String uid) async {
    final raw = await SecureStore.read(_k(uid));
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map;
      return StoredDeviceKey(j['kid'] as String, DeviceKeyPair.fromD(j['d'] as String));
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String uid) => SecureStore.write(_k(uid), jsonEncode({'kid': kid, 'd': pair.d}));

  static Future<void> forget(String uid) => SecureStore.delete(_k(uid));
}

/// Keeps one refresh-token chain for the main app and the background push
/// isolate. Supabase rotates refresh tokens, so whoever refreshes must store
/// the new session where the other one will find it.
class SessionSync {
  /// Adopt a newer session saved by the other isolate, then refresh when the
  /// access token is about to expire. Safe to call often.
  static Future<Session?> ensureFresh(GoTrueClient auth, {Duration margin = const Duration(minutes: 2)}) async {
    final stored = await SecureStore.read(SecureSessionStorage.key);
    final cur = auth.currentSession;
    if (stored != null) {
      try {
        final s = Session.fromJson(jsonDecode(stored) as Map<String, dynamic>);
        if (s != null && (cur == null || (s.refreshToken != cur.refreshToken && (s.expiresAt ?? 0) >= (cur.expiresAt ?? 0)))) {
          await auth.recoverSession(stored);
        }
      } catch (_) {}
    }
    final now = auth.currentSession;
    if (now == null) return null;
    final exp = now.expiresAt;
    if (exp != null && DateTime.fromMillisecondsSinceEpoch(exp * 1000).isBefore(DateTime.now().add(margin))) {
      final r = await auth.refreshSession();
      return r.session;
    }
    return now;
  }
}
