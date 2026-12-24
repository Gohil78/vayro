// The app (lib/data/privacy.dart) and the website (js/privacy.js) must agree
// on who is private, what is hidden and how server answers are read.
//   flutter test test/privacy_interop_test.dart   (needs node 20+, skipped otherwise)
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/models.dart';
import 'package:vayro/data/privacy.dart';

bool get _hasNode {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

Map<String, dynamic> r(String id, String from, String to, String status, [String at = '2026-12-23T10:00:00Z']) =>
    {'id': id, 'from_user': from, 'to_user': to, 'status': status, 'created_at': at};

void main() {
  test('website and app give the same answers', () async {
    const me = 'me';
    final priv = {'id': 'p1', 'account_type': 'private'};
    final pub = {'id': 'p2', 'account_type': 'public'};
    final old = {'id': 'p3'};
    final hidden = [
      {'me': me, 'p': priv, 'supported': true, 'directChat': false, 'requests': []},
      {'me': me, 'p': priv, 'supported': false, 'directChat': false, 'requests': []},
      {'me': me, 'p': priv, 'supported': true, 'directChat': true, 'requests': []},
      {'me': me, 'p': pub, 'supported': true, 'directChat': false, 'requests': []},
      {'me': me, 'p': old, 'supported': true, 'directChat': false, 'requests': []},
      {'me': me, 'p': priv, 'supported': true, 'directChat': false, 'requests': [r('a', me, 'p1', 'pending')]},
      {'me': me, 'p': priv, 'supported': true, 'directChat': false, 'requests': [r('a', 'p1', me, 'accepted')]},
      {'me': me, 'p': priv, 'supported': true, 'directChat': false, 'requests': [r('a', 'x', 'p1', 'accepted')]},
      {'me': 'p1', 'p': priv, 'supported': true, 'directChat': false, 'requests': []},
      // 1.0.15: vayro_people's can_reach decides when present
      {'me': me, 'p': {...priv, 'can_reach': true}, 'supported': true, 'directChat': false, 'requests': []},
      {'me': me, 'p': {...priv, 'can_reach': false}, 'supported': true, 'directChat': false, 'requests': []},
      {'me': me, 'p': {...pub, 'can_reach': false}, 'supported': true, 'directChat': false, 'requests': []},
    ];
    final privErr = ['P0001: private_account', 'permission denied for table profiles', 'no such user'];
    final friendly = ['permission denied for table profiles (42501)', 'private_account'];
    final people = [
      [{'id': 'a', 'can_reach': true, 'avatar_path': null, 'about': null}, {'avatar_path': 'old.jpg', 'about': 'hi'}],
      [{'id': 'a', 'can_reach': false, 'avatar_path': null, 'about': null}, {'avatar_path': 'old.jpg', 'about': 'hi'}],
      [{'id': 'a', 'can_reach': true, 'avatar_path': 'new.jpg', 'about': 'yo'}, {'avatar_path': 'old.jpg'}],
      [{'id': 'a', 'can_reach': true, 'avatar_path': null, 'about': null}, null],
    ];
    final reach = [
      {'status': 'accepted'},
      {'status': 'pending'},
      {'status': 'declined'},
      {'status': 'blocked'},
    ];
    final missing = ['PGRST202 Could not find the function', 'relation "contact_requests" does not exist', 'permission denied', 'network down'];
    final all = [r('a', 'x', me, 'pending', '2026-12-23T09:00:00Z'), r('b', 'y', me, 'pending', '2026-12-23T11:00:00Z'), r('c', me, 'p1', 'pending'), r('d', me, 'p2', 'accepted')];
    final supported = [
      {'id': me},
      {'id': me, 'account_type': 'public'},
    ];

    final dart = {
      'hidden': [
        for (final c in hidden)
          Privacy.detailsHidden(
            me: c['me'] as String,
            p: Profile((c['p'] as Map).cast<String, dynamic>()),
            supported: c['supported'] as bool,
            directChat: c['directChat'] as bool,
            requests: [for (final x in c['requests'] as List) ContactRequest((x as Map).cast<String, dynamic>())],
          )
      ],
      'reach': [for (final x in reach) Privacy.parseReach(x).name],
      'missing': [for (final m in missing) Privacy.serverMissing(Exception(m))],
      'incoming': Privacy.incoming(me, all.map(ContactRequest.new)).map((x) => x.id).toList(),
      'sent': Privacy.sent(me, all.map(ContactRequest.new)).map((x) => x.id).toList(),
      'supported': [for (final p in supported) Privacy.supported(p)],
      'privErr': [for (final e in privErr) Privacy.isPrivateAccountError(Exception(e))],
      'friendly': [for (final e in friendly) Privacy.friendlyError(Exception(e))],
      'people': [for (final x in people) Privacy.peopleRow((x[0] as Map).cast<String, dynamic>(), (x[1] as Map?)?.cast<String, dynamic>())],
    };

    final p = await Process.start('node', ['test/js/privacy.mjs']);
    p.stdin.write(jsonEncode({'hidden': hidden, 'reach': reach, 'missing': missing, 'me': me, 'all': all, 'supported': supported, 'privErr': privErr, 'friendly': friendly, 'people': people}));
    await p.stdin.close();
    final out = await p.stdout.transform(utf8.decoder).join();
    final err = await p.stderr.transform(utf8.decoder).join();
    expect(await p.exitCode, 0, reason: err);
    expect(jsonDecode(out), dart);
  }, skip: _hasNode ? false : 'node is not installed');
}
