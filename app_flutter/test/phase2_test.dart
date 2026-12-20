// Phase 2: hidden-chats lock compatible with the website, chat_prefs rows,
// languages, voice-note waveform.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/hidden_lock.dart';
import 'package:vayro/data/models.dart';
import 'package:vayro/i18n/i18n.dart';
import 'package:vayro/ui/widgets/voice.dart';

bool get _hasNode {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  final skip = _hasNode ? false : 'node is not installed';

  test('hidden-chats lock made by the website opens in the app (and wrong PIN fails)', () async {
    final r = await Process.run('node', ['${Directory.current.path}/test/js/lock.mjs', '4821', 'pin']);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    final lock = HiddenLock((jsonDecode((r.stdout as String).trim()) as Map).cast<String, dynamic>());
    expect(lock.isPin, isTrue);
    expect(await lock.check('4821'), isTrue);
    expect(await lock.check('4822'), isFalse);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('lock made by the app has the website format and checks', () async {
    final lock = await HiddenLock.create('secret-pass', 'password');
    expect(lock.raw['v'], 1);
    expect(lock.raw['kind'], 'password');
    expect(lock.raw['iter'], 210000);
    expect(base64.decode(lock.raw['salt'] as String).length, 16);
    expect(base64.decode(lock.raw['hash'] as String).length, 32);
    expect(await lock.check('secret-pass'), isTrue);
    expect(await lock.check('secret-pas'), isFalse);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('PIN / password rules match the website', () {
    expect(HiddenLock.validPin('1234'), isTrue);
    expect(HiddenLock.validPin('12345678'), isTrue);
    expect(HiddenLock.validPin('123'), isFalse);
    expect(HiddenLock.validPin('12a4'), isFalse);
    expect(HiddenLock.validPassword('abcdef'), isTrue);
    expect(HiddenLock.validPassword('abcde'), isFalse);
  });

  test('chat_prefs row has every field, booleans default to false', () {
    final row = ChatPref({'hidden': true, 'pinned_at': null}).toRow('u1', 'c1');
    expect(row['user_id'], 'u1');
    expect(row['chat_id'], 'c1');
    expect(row['hidden'], true);
    expect(row['archived'], false);
    expect(row['marked_unread'], false);
    for (final f in ChatPref.fields) {
      expect(row.containsKey(f), isTrue, reason: f);
    }
    expect(row.containsKey('updated_at'), isTrue);
    expect(ChatPref({'muted_until': '9999-12-31T00:00:00Z'}).muted, isTrue);
    expect(ChatPref({'muted_until': '2000-01-01T00:00:00Z'}).muted, isFalse);
  });

  test('translations: website dictionary + app strings, {vars}, English fallback', () {
    for (final code in ['gu', 'hi']) {
      final web = (jsonDecode(File('assets/i18n/$code.json').readAsStringSync()) as Map).cast<String, String>();
      final app = (jsonDecode(File('assets/i18n/app_$code.json').readAsStringSync()) as Map).cast<String, String>();
      expect(web.length, greaterThan(400));
      I18n.use(code, {...web, ...app});
      expect(t('Settings'), isNot('Settings'));
      expect(t('Hidden chats'), web['Hidden chats']);
      expect(t('Voice message'), app['Voice message']);
      expect(t('{name} is blocked', {'name': 'Ravi'}), contains('Ravi'));
      expect(t('a string nobody translated'), 'a string nobody translated');
    }
    I18n.use('en', const {});
    expect(t('Block {name}?', {'name': 'Ravi'}), 'Block Ravi?');
  });

  test('every t() string in the app is translated (website dictionary or app file)', () {
    final keys = <String>{};
    final re = RegExp(r"\bt\(\s*'((?:[^'\\]|\\.)*)'");
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final m in re.allMatches(f.readAsStringSync())) {
        keys.add(m[1]!.replaceAll(r"\'", "'"));
      }
    }
    for (final code in ['gu', 'hi']) {
      final d = {
        ...(jsonDecode(File('assets/i18n/$code.json').readAsStringSync()) as Map),
        ...(jsonDecode(File('assets/i18n/app_$code.json').readAsStringSync()) as Map),
      };
      final missing = keys.where((k) => !d.containsKey(k)).toList();
      expect(missing, isEmpty, reason: '$code missing: $missing');
    }
  });

  test('voice-note waveform like downsample() on the website', () {
    final w = downsampleLevels([for (var i = 0; i < 200; i++) (i % 20) / 20], 48);
    expect(w.length, 48);
    expect(w.every((v) => v >= 2 && v <= 31), isTrue);
    expect(w.reduce((a, b) => a > b ? a : b), 31);
    expect(downsampleLevels([], 48), List.filled(48, 4));
    expect(levelFromDb(-160), 0);
    expect(levelFromDb(0), 1);
  });
}
