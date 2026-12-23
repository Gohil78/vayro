import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:vayro/data/admin_api.dart';
import 'package:vayro/ui/admin_screen.dart';
import 'package:vayro/ui/theme.dart';

class _FakeApi extends AdminApi {
  _FakeApi() : super(SupabaseClient('https://x.supabase.co', 'k', authOptions: const AuthClientOptions(autoRefreshToken: false)));
  final calls = <String>[];
  @override
  Future<AdminStats> stats(String tz) async => AdminStats({
        'users': 1234, 'new_7d': 5, 'active_24h': 9, 'messages_total': 100000, 'blocked': 1, 'push_devices': 7, 'broadcasts': 2, 'admins': 1,
        'timezone': tz,
        'per_day': [for (var i = 0; i < 14; i++) {'day': '2026-12-${10 + i}', 'messages': i * 10, 'signups': i}],
      });
  @override
  Future<(List<AdminUser>, int)> users(String q, int offset) async => ([
        AdminUser({'id': 'me', 'username': 'boss', 'email': 'b@x.in', 'is_admin': true, 'total': 3, 'created_at': '2026-01-01T00:00:00Z'}),
        AdminUser({'id': 'u2', 'username': 'ravi', 'display_name': 'Ravi', 'email': 'r@x.in', 'devices': 2, 'created_at': '2026-02-01T00:00:00Z', 'last_seen': '2026-12-22T10:00:00Z'}),
        AdminUser({'id': 'u3', 'email': 's@x.in', 'blocked_at': '2026-12-01T00:00:00Z', 'block_reason': 'spam', 'created_at': '2026-03-01T00:00:00Z'}),
      ], 3);
  @override
  Future<void> setBlock(String uid, bool block, String? reason) async => calls.add('block $uid $block ${reason ?? ''}');
  @override
  Future<void> broadcast(String title, String body, List<String>? users) async => calls.add('bc $title ${users?.join(',') ?? 'all'}');
  @override
  Future<List<Map<String, dynamic>>> audit() async => [
        {'action': 'broadcast', 'admin_id': 'me', 'details': {'title': 'Hi', 'audience': 'all'}, 'created_at': '2026-12-22T10:00:00Z'},
      ];
  @override
  Future<List<Map<String, dynamic>>> broadcasts() async => [
        {'title': 'Hi', 'body': 'Hello all', 'audience': 'all', 'created_at': '2026-12-22T10:00:00Z'},
      ];
  @override
  Future<List<Map<String, dynamic>>> ygApps() async => [
        {'id': 'a', 'name': 'PDF', 'url': 'https://e.com', 'icon': 'pdf', 'sort': 1, 'enabled': true},
      ];
  @override
  String avatarUrl(String path) => 'https://x/$path';
}

void main() {
  test('helpers match the website', () {
    expect(pagerText(25, 25, 120), '26–50 of 120');
    expect(auditLine({'action': 'block', 'details': {'username': 'ravi', 'reason': 'spam'}}), ('Blocked', '@ravi', 'Reason: spam'));
    expect(auditLine({'action': 'broadcast', 'details': {'title': 'T', 'audience': 'some', 'recipients': 3}}).$3, '“T” → 3 user(s)');
    expect(adminTz(const Duration(hours: 5, minutes: 30)), 'Asia/Kolkata');
    expect(adminTz(const Duration(hours: -5)), 'Etc/GMT+5');
    expect(adminTz(Duration.zero), 'UTC');
    expect(validHttpUrl('https://a.b'), isTrue);
    expect(validHttpUrl('ftp://a.b'), isFalse);
    expect(AdminUser({'id': 'x', 'email': 'e@x'}).label, 'e@x');
  });

  for (final theme in [vayroLight, vayroDark]) {
    testWidgets('admin panel draws, blocks and announces (${theme.brightness.name})', (tester) async {
      tester.view.physicalSize = const Size(1080, 16000);
      tester.view.devicePixelRatio = 2.6;
      addTearDown(tester.view.reset);
      final api = _FakeApi();
      await tester.pumpWidget(MaterialApp(theme: theme, home: AdminPanel(api: api, myId: 'me')));
      await tester.pumpAndSettle();
      expect(find.text('1,234'), findsOneWidget);
      expect(find.text('Ravi'), findsOneWidget);
      expect(find.text('1–3 of 3'), findsOneWidget);
      expect(find.textContaining('Blocked: spam'), findsOneWidget);
      // own row and admins have no actions
      expect(find.text('Block'), findsOneWidget);
      expect(find.text('Unblock'), findsOneWidget);
      await tester.ensureVisible(find.text('Block'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Block'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'spam');
      await tester.tap(find.widgetWithText(FilledButton, 'Block'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('block u2 true spam'));
      // announcement to selected users
      await tester.ensureVisible(find.byType(Checkbox).at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).at(1));
      await tester.pumpAndSettle();
      expect(find.text('Selected users (1)'), findsOneWidget);
      await tester.ensureVisible(find.text('Selected users (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Selected users (1)'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(TextField, 'Title (e.g. New feature)'));
      await tester.enterText(find.widgetWithText(TextField, 'Title (e.g. New feature)'), 'News');
      await tester.enterText(find.widgetWithText(TextField, 'Message to users (plain text, max 1000 characters)'), 'Body');
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Send'));
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Send'));
      await tester.pumpAndSettle();
      expect(api.calls, contains('bc News u2'));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 10)); // snack bars, deferred disposes
      await tester.pumpAndSettle();
    });
  }
}
