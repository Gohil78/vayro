// 1.0.19: fast hidden-chat unlock, request search states, skipped-version
// updates (latest release + every What's new since the installed version).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/hidden_lock.dart';
import 'package:vayro/data/models.dart';
import 'package:vayro/data/privacy.dart';
import 'package:vayro/data/update_checker.dart';
import 'package:vayro/data/whats_new.dart';

Uint8List _hex(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

void main() {
  group('hidden lock PBKDF2', () {
    test('RFC 7914 vector: PBKDF2-HMAC-SHA256("passwd", "salt", 1)', () {
      final out = pbkdf2Sha256(Uint8List.fromList(utf8.encode('passwd')), Uint8List.fromList(utf8.encode('salt')), 1);
      expect(out, _hex('55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc'));
    });

    test('same bits as the old pointycastle version (PIN, password, Gujarati, long key)', () {
      final salt = Uint8List.fromList(List.generate(16, (i) => i * 7 + 3));
      for (final secret in ['1234', 'hunter22', 'પાસવર્ડ123', 'x' * 100]) {
        for (final iter in [1, 2, 3, 1000]) {
          expect(pbkdf2Sha256B64(secret, salt, iter), pbkdf2Sha256B64Reference(secret, salt, iter), reason: '$secret / $iter');
        }
      }
    });

    test('a 210 000-round check is fast, and the right PIN opens instantly the second time', () async {
      HiddenLock.clearSessionCache();
      final sw = Stopwatch()..start();
      final lock = await HiddenLock.create('2580', 'pin');
      final createMs = sw.elapsedMilliseconds;
      expect(createMs, lessThan(4000), reason: 'was several seconds with pointycastle');
      expect(await lock.check('0000'), isFalse);
      sw.reset();
      expect(await lock.check('2580'), isTrue);
      sw.reset();
      expect(await HiddenLock(Map.of(lock.raw)).check('2580'), isTrue);
      expect(sw.elapsedMilliseconds, lessThan(100), reason: 'cached for the session');
      expect(await lock.check('2581'), isFalse, reason: 'a wrong PIN is never taken from the cache');
      // A lock made by the website (same format) still opens.
      final web = HiddenLock({'v': 1, 'kind': 'pin', 'salt': lock.raw['salt'], 'iter': 1000, 'hash': pbkdf2Sha256B64Reference('7777', base64.decode(lock.raw['salt'] as String), 1000)});
      expect(await web.check('7777'), isTrue);
      HiddenLock.clearSessionCache();
    });
  });

  group('search: Send request / Requested', () {
    final priv = Profile({'id': 'p1', 'account_type': 'private'});
    final pub = Profile({'id': 'p2', 'account_type': 'public'});
    ContactRequest req(String to, String status) => ContactRequest({'id': 'r$to$status', 'from_user': 'me', 'to_user': to, 'status': status});

    test('private account: Send request, then Requested, then chat once accepted', () {
      expect(Privacy.searchAction(me: 'me', p: priv, supported: true, directChat: false, requests: const []), SearchAction.request);
      expect(Privacy.searchAction(me: 'me', p: priv, supported: true, directChat: false, requests: [req('p1', 'pending')]), SearchAction.requested);
      expect(Privacy.searchAction(me: 'me', p: priv, supported: true, directChat: false, requests: [req('p1', 'accepted')]), SearchAction.chat);
      expect(Privacy.searchAction(me: 'me', p: priv, supported: true, directChat: true, requests: const []), SearchAction.chat);
    });

    test('public account or no server support: chat', () {
      expect(Privacy.searchAction(me: 'me', p: pub, supported: true, directChat: false, requests: const []), SearchAction.chat);
      expect(Privacy.searchAction(me: 'me', p: priv, supported: false, directChat: false, requests: const []), SearchAction.chat);
    });

    test('new incoming requests are announced once', () {
      final r1 = ContactRequest({'id': 'a', 'from_user': 'x', 'to_user': 'me', 'status': 'pending'});
      final r2 = ContactRequest({'id': 'b', 'from_user': 'y', 'to_user': 'me', 'status': 'pending'});
      expect(Privacy.newIncoming('me', [r1, r2], {'a'}).map((r) => r.id), ['b']);
      expect(Privacy.newIncoming('me', [r1, r2], {'a', 'b'}), isEmpty);
    });
  });

  group('updates skip straight to the newest version', () {
    test('version comparison is numeric, not text', () {
      expect(isNewerVersion('Vayro Android 1.0.19', '1.0.9'), isTrue);
      expect(isNewerVersion('1.0.19', '1.0.15'), isTrue);
      expect(isNewerVersion('1.0.19', '1.0.18+100038'), isTrue);
      expect(isNewerVersion('1.0.19', '1.0.19'), isFalse);
      expect(isNewerVersion('1.0.18', '1.0.19'), isFalse);
      expect(isNewerVersion('2.0.0', '1.9.99'), isTrue);
    });

    test('the release `latest` is what a phone on an old version gets', () {
      final u = updateFromRelease({
        'name': 'Vayro Android 1.0.19',
        'tag_name': 'latest',
        'body': '## 1.0.19\n- newest',
        'assets': [
          {'name': 'vayro.apk', 'browser_download_url': 'https://github.com/Gohil78/vayro/releases/download/latest/vayro.apk', 'size': 10},
        ],
      })!;
      expect(u.version, '1.0.19');
      expect(u.apkUrl, endsWith('/releases/download/latest/vayro.apk'));
      expect(isNewerVersion(u.version, '1.0.12'), isTrue);
    });

    final all = [
      for (final v in ['1.0.19', '1.0.18', '1.0.17', '1.0.16', '1.0.15', '1.0.9'])
        WhatsNewEntry(version: v, items: ['change $v']),
    ];

    test('What\'s new lists every version since the installed one', () {
      expect(WhatsNew.entriesBetween(all, after: '1.0.15', upTo: '1.0.19').map((e) => e.version), ['1.0.19', '1.0.18', '1.0.17', '1.0.16']);
      expect(WhatsNew.entriesBetween(all, after: '1.0.18', upTo: '1.0.19').map((e) => e.version), ['1.0.19']);
      expect(WhatsNew.entriesBetween(all, after: null, upTo: '1.0.19').map((e) => e.version), ['1.0.19']);
      expect(WhatsNew.entriesBetween(all, after: '1.0.9', upTo: '1.0.16').map((e) => e.version), ['1.0.16', '1.0.15']);
      final notes = updateNotesSince(all, installed: '1.0.16', latest: '1.0.19');
      expect(notes, contains('1.0.19'));
      expect(notes, contains('• change 1.0.17'));
      expect(notes, isNot(contains('change 1.0.16')));
    });
  });
}
