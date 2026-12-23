import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:vayro/data/secure_store.dart';

String _jwt(int exp) {
  String b(Map m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${b({'alg': 'HS256', 'typ': 'JWT'})}.${b({'sub': 'u1', 'exp': exp, 'role': 'authenticated'})}.sig';
}

Map<String, dynamic> _session({required int exp, String refresh = 'r1'}) => {
      'access_token': _jwt(exp),
      'token_type': 'bearer',
      'expires_in': 3600,
      'expires_at': exp,
      'refresh_token': refresh,
      'user': {
        'id': 'u1',
        'aud': 'authenticated',
        'email': 'a@b.c',
        'app_metadata': {},
        'user_metadata': {},
        'created_at': '2026-01-01T00:00:00Z',
      },
    };

int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

GoTrueClient _client(Future<http.Response> Function(http.Request) h) =>
    GoTrueClient(url: 'https://x.supabase.co/auth/v1', headers: {'apikey': 'k'}, autoRefreshToken: false, httpClient: MockClient(h));

void main() {
  setUp(() {
    SecureSessionStorage.explicitSignOut = false;
  });

  test('expired stored session is not handed to supabase_flutter (no sign-out at start)', () async {
    FlutterSecureStorage.setMockInitialValues({SecureSessionStorage.key: jsonEncode(_session(exp: _now() - 100))});
    final st = SecureSessionStorage();
    expect(await st.hasAccessToken(), isFalse);
    expect(await st.accessToken(), isNull);
    FlutterSecureStorage.setMockInitialValues({SecureSessionStorage.key: jsonEncode(_session(exp: _now() + 3000))});
    expect(await st.hasAccessToken(), isTrue);
  });

  test('removePersistedSession keeps the session unless Sign out was pressed', () async {
    final raw = jsonEncode(_session(exp: _now() - 100));
    FlutterSecureStorage.setMockInitialValues({SecureSessionStorage.key: raw});
    final st = SecureSessionStorage();
    await st.removePersistedSession();
    expect(await SecureStore.read(SecureSessionStorage.key), raw);
    SecureSessionStorage.explicitSignOut = true;
    await st.removePersistedSession();
    expect(await SecureStore.read(SecureSessionStorage.key), isNull);
  });

  test('ensureFresh refreshes an expired stored session with its refresh token', () async {
    FlutterSecureStorage.setMockInitialValues({SecureSessionStorage.key: jsonEncode(_session(exp: _now() - 5000, refresh: 'old'))});
    String? sent;
    final auth = _client((req) async {
      expect(req.url.path, endsWith('/token'));
      sent = (jsonDecode(req.body) as Map)['refresh_token'] as String?;
      return http.Response(jsonEncode(_session(exp: _now() + 3600, refresh: 'new')), 200, headers: {'content-type': 'application/json'});
    });
    final s = await SessionSync.ensureFresh(auth);
    expect(sent, 'old');
    expect(s?.refreshToken, 'new');
    expect(auth.currentSession?.refreshToken, 'new');
  });

  test('no network: restore opens offline with the stored session', () async {
    FlutterSecureStorage.setMockInitialValues({SecureSessionStorage.key: jsonEncode(_session(exp: _now() - 5000))});
    final auth = _client((req) async => throw http.ClientException('Failed host lookup'));
    final r = await SessionSync.restore(auth);
    expect(r, RestoreResult.offline);
    expect(auth.currentUser?.id, 'u1');
    expect(await SecureStore.read(SecureSessionStorage.key), isNotNull);
  });

  test('server down (5xx) also counts as offline, refused token as invalid', () async {
    FlutterSecureStorage.setMockInitialValues({SecureSessionStorage.key: jsonEncode(_session(exp: _now() - 5000))});
    var auth = _client((req) async => http.Response('{"msg":"down"}', 503, headers: {'content-type': 'application/json'}));
    expect(await SessionSync.restore(auth), RestoreResult.offline);
    auth = _client((req) async => http.Response('{"code":400,"error_code":"refresh_token_not_found","msg":"Invalid Refresh Token"}', 400,
        headers: {'content-type': 'application/json'}));
    expect(await SessionSync.restore(auth), RestoreResult.invalid);
    // Still stored: only "Sign out" deletes it.
    expect(await SecureStore.read(SecureSessionStorage.key), isNotNull);
  });

  test('nothing stored: none', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final auth = _client((req) async => http.Response('{}', 500));
    expect(await SessionSync.restore(auth), RestoreResult.none);
  });

  test('valid stored session is adopted without a network call', () async {
    FlutterSecureStorage.setMockInitialValues({SecureSessionStorage.key: jsonEncode(_session(exp: _now() + 3000))});
    var calls = 0;
    final auth = _client((req) async {
      calls++;
      return http.Response('{}', 500);
    });
    expect(await SessionSync.restore(auth), RestoreResult.ok);
    expect(calls, 0);
  });

  test('isTransient', () {
    expect(SessionSync.isTransient(AuthRetryableFetchException()), isTrue);
    expect(SessionSync.isTransient(const AuthApiException('x', statusCode: '400')), isFalse);
    expect(SessionSync.isTransient(const AuthApiException('x', statusCode: '502')), isTrue);
    expect(SessionSync.isTransient(Exception('socket')), isTrue);
  });
}
