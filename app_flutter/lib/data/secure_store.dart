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

  /// Set only by an explicit "Sign out" / "Delete account" in this app.
  /// Anything else that asks to drop the session (an expired token at start,
  /// a failed refresh, the supabase_flutter recovery) is ignored, so the
  /// phone stays signed in until the person signs out themselves.
  static bool explicitSignOut = false;

  /// Hand supabase_flutter only a session that is still valid. An expired
  /// one would make gotrue (auto refresh is off) sign out and wipe it at
  /// start; SessionSync refreshes it with its refresh token instead.
  @override
  Future<bool> hasAccessToken() async => (await accessToken()) != null;

  @override
  Future<String?> accessToken() async {
    final raw = await SecureStore.read(key);
    if (raw == null) return null;
    final s = SessionSync.parse(raw);
    if (s == null || SessionSync.isStale(s)) return null;
    return raw;
  }

  @override
  Future<void> removePersistedSession() async {
    if (!explicitSignOut) return;
    await SecureStore.delete(key);
  }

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

/// What [SessionSync.restore] could do with the stored session.
enum RestoreResult {
  /// Signed in with a fresh (or still valid) token.
  ok,

  /// No network (or the server is down): the stored session is set as the
  /// current one so the app opens offline; refresh again later.
  offline,

  /// The server refused the refresh token (revoked / signed out elsewhere).
  invalid,

  /// Nothing stored (never signed in, or signed out on purpose).
  none,
}

/// Keeps one refresh-token chain for the main app and the background push
/// isolate. Supabase rotates refresh tokens, so whoever refreshes must store
/// the new session where the other one will find it.
///
/// Auto refresh is off (main.dart), so nothing here may ever let gotrue's
/// `recoverSession` see an expired session: that path signs out and deletes
/// it. Expired sessions are refreshed with `setSession(refreshToken)`.
class SessionSync {
  static Session? parse(String raw) {
    try {
      return Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Expired, or expiring within [margin] (wider than gotrue's own 30 s).
  static bool isStale(Session s, [Duration margin = const Duration(seconds: 60)]) {
    final exp = s.expiresAt;
    if (exp == null) return false;
    return DateTime.fromMillisecondsSinceEpoch(exp * 1000).isBefore(DateTime.now().add(margin));
  }

  /// A refresh that failed because there is no network / the server is
  /// down, rather than because the token was refused.
  static bool isTransient(Object e) {
    if (e is AuthRetryableFetchException) return true;
    if (e is AuthSessionMissingException) return false;
    if (e is AuthException) {
      final code = int.tryParse(e.statusCode ?? '') ?? 0;
      return code >= 500 || code == 429;
    }
    return true; // socket / timeout / anything unexpected: try again later
  }

  /// Adopt a newer session saved by the other isolate, then refresh when the
  /// access token is about to expire. Safe to call often. Throws on a failed
  /// refresh (network or refused) and leaves the stored session in place.
  static Future<Session?> ensureFresh(GoTrueClient auth, {Duration margin = const Duration(minutes: 2)}) async {
    final raw = await SecureStore.read(SecureSessionStorage.key);
    final stored = raw == null ? null : parse(raw);
    final cur = auth.currentSession;
    if (stored != null && stored.refreshToken != null) {
      final newer = cur == null || (stored.refreshToken != cur.refreshToken && (stored.expiresAt ?? 0) >= (cur.expiresAt ?? 0));
      if (newer) {
        if (!isStale(stored)) {
          await auth.recoverSession(raw!); // valid: just adopted, no network
        } else {
          final r = await auth.setSession(stored.refreshToken!); // expired: refresh it
          return r.session;
        }
      }
    }
    final now = auth.currentSession;
    if (now == null) return null;
    if (isStale(now, margin)) {
      final r = await auth.setSession(now.refreshToken!);
      return r.session;
    }
    return now;
  }

  /// [ensureFresh], and when that fails for lack of network, set the stored
  /// session as current anyway so the app can open offline (calls fail
  /// until the next refresh, which the app retries every few minutes).
  static Future<RestoreResult> restore(GoTrueClient auth) async {
    try {
      final s = await ensureFresh(auth);
      if (s != null) return RestoreResult.ok;
    } catch (e) {
      if (!isTransient(e)) return RestoreResult.invalid;
    }
    if (auth.currentSession != null) return RestoreResult.offline;
    final raw = await SecureStore.read(SecureSessionStorage.key);
    if (raw == null || parse(raw) == null) return RestoreResult.none;
    try {
      await auth.setInitialSession(raw); // sets it without any network call
    } catch (_) {
      return RestoreResult.none;
    }
    return auth.currentSession != null ? RestoreResult.offline : RestoreResult.none;
  }
}
