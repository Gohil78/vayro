// Admin deletes an announcement (1.0.13): error texts and the list update are
// the same in the app (admin_api.dart, vayro_app.dart) and the website
// (js/announce.js), and the SQL file the error names exists.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:vayro/data/admin_api.dart';
import 'package:vayro/data/vayro_app.dart';

final _hasNode = () {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}();

void main() {
  final errors = [
    {'code': 'PGRST202', 'message': 'Could not find the function public.admin_delete_broadcast(p_id) in the schema cache'},
    {'code': '42883', 'message': 'function public.admin_delete_broadcast(uuid) does not exist'},
    {'code': '42501', 'message': 'Only admins can delete announcements'},
    {'code': 'XX000', 'message': 'boom'},
  ];
  final list = [
    {'id': 'a', 'title': 'A'},
    {'id': 'b', 'title': 'B'},
    {'id': 3, 'title': 'C'},
  ];
  final without = [
    {'list': list, 'id': 'b'},
    {'list': list, 'id': '3'},
    {'list': list, 'id': 'zz'},
  ];

  test('withoutAnnouncement drops only the deleted one', () {
    expect(withoutAnnouncement(list, 'b').map((a) => a['id']), ['a', 3]);
    expect(withoutAnnouncement(list, '3').map((a) => a['id']), ['a', 'b']);
    expect(withoutAnnouncement(list, 'zz'), hasLength(3));
  });

  test('the SQL file the error names is in the repo and in vayro-setup.sql', () {
    final f = File('../$announcementDeleteSql');
    expect(f.existsSync(), isTrue);
    final sql = f.readAsStringSync();
    expect(sql, contains('create or replace function public.admin_delete_broadcast(p_id uuid)'));
    expect(sql, contains('public.is_admin()'));
    expect(File('../supabase/vayro-setup.sql').readAsStringSync(), contains(sql.trim()));
  });

  test('app and website give the same delete error texts and list result', () async {
    final dart = {
      'errors': [for (final e in errors) broadcastDeleteError(PostgrestException(message: e['message']!, code: e['code']))],
      'without': [
        for (final c in without) [for (final a in withoutAnnouncement((c['list'] as List).cast<Map<String, dynamic>>(), c['id'] as String)) a['id']],
      ],
      'sql': announcementDeleteSql,
    };
    final p = await Process.start('node', ['test/js/announce.mjs']);
    p.stdin.write(jsonEncode({'errors': errors, 'without': without}));
    await p.stdin.close();
    final out = await p.stdout.transform(utf8.decoder).join();
    final err = await p.stderr.transform(utf8.decoder).join();
    expect(await p.exitCode, 0, reason: err);
    expect(jsonDecode(out), dart);
  }, skip: _hasNode ? false : 'node is not installed');
}
