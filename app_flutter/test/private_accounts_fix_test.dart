// 1.0.15: Public / Private failed on the live server ("permission denied for
// table profiles": account_type had no UPDATE grant) and request names were
// hidden by profiles RLS. The apps now use RPCs; these checks keep the names
// the clients call identical to what the SQL creates.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/privacy.dart';

void main() {
  final fix = File('../supabase/migrations/2026-12-24-private-accounts-fix.sql').readAsStringSync();
  final setup = File('../supabase/vayro-setup.sql').readAsStringSync();
  final app = File('lib/data/vayro_app.dart').readAsStringSync();
  final web = File('../js/privacy.js').readAsStringSync();

  test('the fix SQL is in vayro-setup.sql and is safe to run again', () {
    expect(setup, contains('I. Private accounts: fixes'));
    expect(fix, contains('grant update (account_type) on public.profiles to authenticated'));
    expect(fix, isNot(contains(RegExp(r'\bdrop table\b|\bdelete from\b|\btruncate\b', caseSensitive: false))));
    expect(fix, contains("notify pgrst, 'reload schema'"));
  });

  test('RPC names and argument names match the SQL (app + web)', () {
    final rpcs = {
      'vayro_set_account_type': ['p_type'],
      'vayro_people': ['p_ids'],
      'vayro_request_contact': ['p_to'],
      'vayro_answer_request': ['p_id', 'p_accept'],
      'start_direct_chat': ['other'],
    };
    final allSql = '$setup\n$fix';
    for (final e in rpcs.entries) {
      final def = RegExp('function public\\.${e.key}\\(([^)]*)\\)').firstMatch(allSql);
      expect(def, isNotNull, reason: '${e.key} is defined');
      for (final a in e.value) {
        expect(def!.group(1), contains(a), reason: '${e.key}($a)');
        expect(app, contains("'$a'"), reason: 'app passes $a');
        expect(web, anyOf(contains('$a:'), contains("'$a'")), reason: 'web passes $a');
      }
      expect(app, contains("'${e.key}'"));
      expect(web, contains("'${e.key}'"));
    }
  });

  test('start_direct_chat checks vayro_can_reach for new chats only', () {
    final body = fix.substring(fix.indexOf('function public.start_direct_chat'));
    final newChat = body.indexOf('if cid is null then');
    expect(newChat, greaterThan(0));
    expect(body.indexOf('vayro_can_reach(me, other)'), greaterThan(newChat));
    expect(body, contains("raise exception 'private_account'"));
  });

  test('errors read well', () {
    expect(Privacy.isPrivateAccountError(Exception('PostgrestException(message: private_account, code: P0001)')), isTrue);
    expect(Privacy.friendlyError(Exception('PostgrestException(message: permission denied for table profiles, code: 42501)')), isNot(contains('42501')));
    expect(ReachException(ReachResult.pending).toString(), 'Request sent');
    expect(ReachException(ReachResult.blocked).toString(), contains('message this person'));
    expect(PrivacyError('x').toString(), 'x');
  });
}
