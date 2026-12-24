// Layout audit (1.0.13): every screen at phone sizes (360×740 and 412×860),
// light and dark, must draw without overflow ("RenderFlex overflowed") or
// other layout errors, and form fields / buttons must not sit on top of each
// other. Screenshots for a human look:
//   VAYRO_SHOTS=1 flutter test test/layout_audit_test.dart  → build/shots/audit/*.png
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:vayro/calls/call_manager.dart';
import 'package:vayro/data/admin_api.dart';
import 'package:vayro/data/group_rules.dart';
import 'package:vayro/data/models.dart';
import 'package:vayro/data/privacy.dart';
import 'package:vayro/data/status_store.dart';
import 'package:vayro/data/update_checker.dart';
import 'package:vayro/data/vayro_app.dart';
import 'package:vayro/ui/admin_screen.dart';
import 'package:vayro/ui/auth_screen.dart';
import 'package:vayro/ui/chat_screen.dart';
import 'package:vayro/ui/hidden_chats.dart';
import 'package:vayro/ui/profile_screen.dart';
import 'package:vayro/ui/home_screen.dart';
import 'package:vayro/ui/new_chat_screen.dart';
import 'package:vayro/ui/pick_chats_screen.dart';
import 'package:vayro/ui/profile_setup_screen.dart';
import 'package:vayro/ui/requests_screen.dart';
import 'package:vayro/ui/settings_screen.dart';
import 'package:vayro/ui/theme.dart';

const _sizes = [Size(360, 740), Size(412, 860)];
final _shots = Platform.environment['VAYRO_SHOTS'] == '1';

SupabaseClient _client() => SupabaseClient('https://x.supabase.co', 'k', authOptions: const AuthClientOptions(autoRefreshToken: false));

class _FakeAdmin extends AdminApi {
  _FakeAdmin() : super(_client());
  final _t = DateTime.utc(2026, 12, 22, 10).toIso8601String();
  @override
  Future<AdminStats> stats(String tz) async => AdminStats({
        'users': 1234567, 'new_7d': 5, 'active_24h': 9, 'messages_total': 100000000, 'blocked': 1, 'push_devices': 7, 'broadcasts': 2, 'admins': 1,
        'timezone': 'Asia/Kolkata',
        'per_day': [for (var i = 0; i < 14; i++) {'day': '2026-12-${10 + i}', 'messages': i * 10, 'signups': i}],
      });
  @override
  Future<(List<AdminUser>, int)> users(String q, int offset) async => ([
        AdminUser({'id': 'me', 'username': 'boss', 'email': 'boss@example.com', 'is_admin': true, 'total': 120, 'created_at': _t}),
        AdminUser({'id': 'u2', 'username': 'ravi_patel_long_username', 'display_name': 'Ravi Patel with a very long display name', 'email': 'ravi.patel.long.address@example.com', 'devices': 2, 'created_at': _t, 'last_seen': _t}),
        AdminUser({'id': 'u3', 'email': 's@x.in', 'blocked_at': _t, 'block_reason': 'spam and more spam, a long reason text', 'created_at': _t}),
      ], 120);
  @override
  Future<List<Map<String, dynamic>>> audit() async => [
        {'action': 'broadcast', 'admin_id': 'me', 'details': {'title': 'Hi', 'audience': 'all'}, 'created_at': _t},
        {'action': 'block', 'admin_id': 'me', 'details': {'username': 'ravi', 'reason': 'spam'}, 'created_at': _t},
      ];
  @override
  Future<List<Map<String, dynamic>>> broadcasts() async => [
        {'id': 'b1', 'title': 'New feature: status videos and a much longer announcement title', 'body': 'Hello all ' * 30, 'audience': 'all', 'created_at': _t},
        {'id': 'b2', 'title': 'Hi', 'body': 'Short', 'audience': 'selected', 'created_at': _t},
      ];
  @override
  Future<List<Map<String, dynamic>>> ygApps() async => [
        {'id': 'a', 'name': 'PDF Editor', 'url': 'https://example.com/a/very/long/link/that/goes/on', 'icon': 'pdf', 'sort': 1, 'enabled': true},
        {'id': 'b', 'name': 'Scanner', 'url': 'https://e.com', 'icon': 'scan', 'logo_url': 'https://e.com/l.png', 'sort': 2, 'enabled': false},
      ];
  @override
  String avatarUrl(String path) => 'https://x/$path';
}

late ChatSummary _chat;
late ChatSummary _group;

/// No server: group members / admin rights come from here.
class _FakeApp extends VayroApp {
  _FakeApp(super.sb);
  @override
  Future<List<Member>> members(String chatId, {bool fresh = false}) async => [
        for (final id in ['me', 'p1', 'p2']) Member(id, id == 'me' ? 'admin' : null, profiles[id], null),
      ];
  @override
  Future<GroupMeta?> groupMeta(String chatId) async => const GroupMeta(creator: 'me', admins: {'me', 'p1'}, isAdmin: true);
}

VayroApp _fakeApp() {
  final app = _FakeApp(_client());
  app.stage = AppStage.ready;
  app.me = User(id: 'me', appMetadata: const {}, userMetadata: const {}, aud: 'authenticated', email: 'yash@example.com', createdAt: DateTime.utc(2026).toIso8601String());
  app.profile = Profile({'id': 'me', 'username': 'yash', 'display_name': 'Yash Gohil', 'about': 'Hey there! I am using Vayro.', 'account_type': 'private'});
  app.profiles['p4'] = Profile({'id': 'p4', 'username': 'kiran_long_username_here', 'display_name': 'Kiran Bhai with a long name', 'account_type': 'public', 'can_reach': true});
  app.contactRequests.addAll([
    ContactRequest({'id': 'r1', 'from_user': 'p4', 'to_user': 'me', 'status': 'pending', 'created_at': DateTime.now().toIso8601String()}),
    ContactRequest({'id': 'r2', 'from_user': 'me', 'to_user': 'p2', 'status': 'pending', 'created_at': DateTime.now().toIso8601String()}),
  ]);
  final now = DateTime.now();
  app.profiles['p1'] = Profile({'id': 'p1', 'username': 'ravi', 'display_name': 'Ravi Patel with a very long display name'});
  app.profiles['p2'] = Profile({'id': 'p2', 'username': 'mira', 'display_name': 'Mira'});
  app.chats['c1'] = ChatSummary(id: 'c1', isGroup: false, peerId: 'p1', lastMessageAt: now, unread: 3, last: {'sender_id': 'p1', 'kind': 'text', 'created_at': now.toIso8601String()}, lastPayload: {'text': 'A long last message that should be cut with an ellipsis and never overflow the row'});
  app.chats['c2'] = ChatSummary(id: 'c2', isGroup: true, title: 'Family group with a long name', memberCount: 12, lastMessageAt: now.subtract(const Duration(days: 2)));
  app.chats['c3'] = ChatSummary(id: 'c3', isGroup: false, peerId: 'p2', lastMessageAt: now.subtract(const Duration(days: 30)));
  app.chatsLoaded = true;
  _chat = app.chats['c1']!;
  _group = app.chats['c2']!;
  app.announcements = [
    {'id': 'b1', 'title': 'Welcome', 'body': 'Hello from the team', 'created_at': now.toIso8601String(), 'is_read': false},
  ];
  return app;
}

/// Layout errors (overflow, unbounded sizes, ...) reported while drawing.
List<String> _layoutErrors(List<FlutterErrorDetails> errs) => [
      for (final e in errs)
        if (RegExp(r'overflow|consumes the entire tile width|RenderBox was not laid out|unbounded|Incorrect use of ParentDataWidget|BoxConstraints forces an infinite', caseSensitive: false).hasMatch(e.exceptionAsString())) e.exceptionAsString().split('\n').first,
    ];

/// Two text fields must never overlap: checks every pair of visible fields
/// and buttons for intersecting boxes.
/// Fields and buttons on top: inside the open dialog when there is one.
List<Finder> _controls() {
  final base = [find.byType(TextField), find.byType(FilledButton), find.byType(SegmentedButton<String>), find.byType(DropdownButtonFormField<String>)];
  final dialog = find.byType(Dialog);
  if (dialog.evaluate().isEmpty) return base;
  return [for (final f in base) find.descendant(of: dialog.last, matching: f)];
}

List<String> _overlaps(WidgetTester tester) {
  final boxes = <(String, Rect)>[];
  for (final f in _controls()) {
    for (final e in f.evaluate()) {
      final ro = e.renderObject;
      if (ro is! RenderBox || !ro.attached || !ro.hasSize) continue;
      final r = ro.localToGlobal(Offset.zero) & ro.size;
      if (r.isEmpty) continue;
      boxes.add((e.widget.runtimeType.toString(), r));
    }
  }
  final out = <String>[];
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      final a = boxes[i].$2, b = boxes[j].$2;
      final inter = a.intersect(b);
      // contained (e.g. a TextField inside a DropdownButtonFormField) is not an overlap
      final contained = inter == a || inter == b;
      if (!contained && inter.width > 1 && inter.height > 1) out.add('${boxes[i].$1} ${boxes[i].$2} overlaps ${boxes[j].$1} ${boxes[j].$2}');
    }
  }
  return out;
}

/// Vertical gap between stacked form fields and buttons (same column):
/// at least 8 px between any two that sit one above the other.
List<String> _tightGaps(WidgetTester tester) {
  final rects = <Rect>[];
  for (final f in _controls()) {
    for (final e in f.evaluate()) {
      final ro = e.renderObject;
      if (ro is RenderBox && ro.attached && ro.hasSize) rects.add(ro.localToGlobal(Offset.zero) & ro.size);
    }
  }
  rects.sort((a, b) => a.top.compareTo(b.top));
  final out = <String>[];
  for (var i = 0; i < rects.length; i++) {
    for (var j = i + 1; j < rects.length; j++) {
      final a = rects[i], b = rects[j];
      final sameCol = a.left < b.right && b.left < a.right;
      if (!sameCol || b.top < a.bottom - 1) continue; // overlap handled elsewhere / nested
      final gap = b.top - a.bottom;
      if (gap < 8) out.add('gap ${gap.toStringAsFixed(1)} px between $a and $b');
      break;
    }
  }
  return out;
}

/// Text squeezed into a sliver so it wraps one or two letters per line
/// (the "Add members" bug in 1.0.13): a label of 4+ characters whose box is
/// narrower than two letters but taller than three lines.
List<String> _squeezedTexts(WidgetTester tester) {
  final out = <String>[];
  for (final e in find.byType(RichText).evaluate()) {
    final ro = e.renderObject;
    if (ro is! RenderParagraph || !ro.attached || !ro.hasSize) continue;
    final text = ro.text.toPlainText().trim();
    if (text.runes.length < 4) continue;
    final fs = (ro.text.style?.fontSize ?? 14) * ro.textScaler.scale(1);
    if (ro.size.width < fs * 2 && ro.size.height > fs * 3.5) out.add('"$text" is ${ro.size.width.toStringAsFixed(0)}x${ro.size.height.toStringAsFixed(0)} px');
  }
  return out;
}

Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final dir = Directory('$root/bin/cache/artifacts/material_fonts');
  if (!dir.existsSync()) return;
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      final file = File('${dir.path}/$f');
      if (file.existsSync()) l.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await l.load();
  }

  await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
}

Widget _wrap(VayroApp app, ThemeData theme, Widget child, GlobalKey key) => MultiProvider(
      providers: [
        ChangeNotifierProvider<VayroApp>.value(value: app),
        ChangeNotifierProvider<CallManager>.value(value: app.calls),
        ChangeNotifierProvider<StatusStore>.value(value: app.status),
        ChangeNotifierProvider<ValueNotifier<ThemeMode>>.value(value: ValueNotifier(theme.brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light)),
        ChangeNotifierProvider<UpdateChecker>.value(value: UpdateChecker.instance),
      ],
      child: RepaintBoundary(
        key: key,
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: theme, home: child),
      ),
    );

Future<void> _shot(WidgetTester tester, GlobalKey key, String name) async {
  if (!_shots) return;
  await tester.runAsync(() async {
    final ro = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await ro.toImage(pixelRatio: 1);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    final f = File('build/shots/audit/$name.png');
    await f.parent.create(recursive: true);
    await f.writeAsBytes(png!.buffer.asUint8List());
  });
}

/// Scrolls the page until [f] is built, then brings its first match on screen.
Future<void> _reveal(WidgetTester t, Finder f) async {
  for (var i = 0; i < 40 && f.evaluate().isEmpty; i++) {
    await t.drag(find.byType(Scrollable).first, const Offset(0, -200), warnIfMissed: false);
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.ensureVisible(f.first);
}

typedef _Screen = ({String name, Widget Function() build, Future<void> Function(WidgetTester t)? act, bool scroll});

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Plugins (secure storage, package info, ...) are absent in tests.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), null);
    await _loadFonts();
  });

  testWidgets('squeeze check catches the 1.0.13 "Add members" header', (tester) async {
    tester.view.physicalSize = const Size(360, 740) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    // The old sheet header: the theme's full-width FilledButton as a trailing.
    await tester.pumpWidget(MaterialApp(
      theme: vayroLight,
      home: Scaffold(body: ListTile(title: const Text('Add members'), trailing: FilledButton(onPressed: () {}, child: const Text('Add')))),
    ));
    final errs = <Object>[];
    while (true) {
      final e = tester.takeException();
      if (e == null) break;
      errs.add(e);
    }
    expect(errs.isNotEmpty || _squeezedTexts(tester).isNotEmpty, isTrue);
    // The fix: a compact button keeps the title on one line.
    await tester.pumpWidget(MaterialApp(
      theme: vayroLight,
      home: Scaffold(body: ListTile(title: const Text('Add members'), trailing: FilledButton(style: compactFilledStyle(), onPressed: () {}, child: const Text('Add')))),
    ));
    expect(tester.takeException(), isNull);
    expect(_squeezedTexts(tester), isEmpty);
    expect(tester.getSize(find.text('Add members')).height, lessThan(30));
  });

  final screens = <_Screen>[
    (name: 'admin', build: () => AdminPanel(api: _FakeAdmin(), myId: 'me'), act: null, scroll: true),
    (
      name: 'admin_block_dialog',
      build: () => AdminPanel(api: _FakeAdmin(), myId: 'me'),
      act: (t) async {
        await _reveal(t, find.text('Block'));
        await t.pumpAndSettle();
        await t.tap(find.text('Block').first);
      },
      scroll: false,
    ),
    (
      name: 'admin_delete_user_dialog',
      build: () => AdminPanel(api: _FakeAdmin(), myId: 'me'),
      act: (t) async {
        await _reveal(t, find.text('Delete'));
        await t.pumpAndSettle();
        await t.tap(find.text('Delete').first);
      },
      scroll: false,
    ),
    (
      name: 'admin_delete_announcement_dialog',
      build: () => AdminPanel(api: _FakeAdmin(), myId: 'me'),
      act: (t) async {
        await _reveal(t, find.byTooltip('Delete announcement'));
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('Delete announcement').first);
      },
      scroll: false,
    ),
    (
      name: 'admin_edit_app_dialog',
      build: () => AdminPanel(api: _FakeAdmin(), myId: 'me'),
      act: (t) async {
        await _reveal(t, find.text('Edit'));
        await t.pumpAndSettle();
        await t.tap(find.text('Edit').first);
      },
      scroll: false,
    ),
    (name: 'auth', build: () => const AuthScreen(), act: null, scroll: true),
    (name: 'profile_setup', build: () => const ProfileSetupScreen(), act: null, scroll: true),
    (name: 'home_chats', build: () => const HomeScreen(), act: null, scroll: false),
    (name: 'home_updates', build: () => const HomeScreen(), act: (t) async => t.tap(find.text('Updates').last), scroll: false),
    (name: 'home_calls', build: () => const HomeScreen(), act: (t) async => t.tap(find.text('Calls').last), scroll: false),
    (name: 'home_you', build: () => const HomeScreen(), act: (t) async => t.tap(find.text('You').last), scroll: true),
    (name: 'settings', build: () => const SettingsScreen(), act: null, scroll: true),
    (name: 'new_chat', build: () => const NewChatScreen(), act: null, scroll: false),
    (name: 'new_group', build: () => const NewGroupScreen(), act: null, scroll: false),
    (name: 'requests', build: () => const RequestsScreen(), act: null, scroll: false),
    (name: 'chat', build: () => ChatScreen(chat: _chat), act: null, scroll: false),
    (name: 'profile', build: () => const ProfileScreen(uid: 'p1'), act: null, scroll: true),
    (name: 'hidden_chats', build: () => const HiddenChatsScreen(), act: null, scroll: false),
    (name: 'group_info', build: () => GroupInfoScreen(chat: _group), act: null, scroll: true),
    (
      name: 'add_members_sheet',
      build: () => const Scaffold(body: AddMembersSheet(options: ['p1', 'p2', 'p4'])),
      act: (t) async => t.tap(find.byType(Checkbox).first),
      scroll: false,
    ),
  ];

  for (final s in screens) {
    for (final size in _sizes) {
      for (final theme in [vayroLight, vayroDark]) {
        // keyboard up too for forms: fields must stay reachable, nothing overflows
        for (final kb in s.name.contains('dialog') || s.name == 'auth' || s.name == 'profile_setup' ? [false, true] : [false]) {
          final label = '${s.name}_${size.width.toInt()}x${size.height.toInt()}_${theme.brightness.name}${kb ? '_keyboard' : ''}';
          testWidgets('layout: $label', (tester) async {
            tester.view.physicalSize = size * 2;
            tester.view.devicePixelRatio = 2;
            if (kb) tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 2);
            addTearDown(tester.view.reset);
            final errs = <FlutterErrorDetails>[];
            final prev = FlutterError.onError;
            FlutterError.onError = errs.add;
            final key = GlobalKey();
            final app = _fakeApp();
            try {
              await tester.pumpWidget(_wrap(app, theme, s.build(), key));
              for (var i = 0; i < 6; i++) {
                await tester.pump(const Duration(milliseconds: 100));
              }
              if (s.act != null) {
                await s.act!(tester);
                for (var i = 0; i < 8; i++) {
                  await tester.pump(const Duration(milliseconds: 100));
                }
              }
              final overlaps = <String>[], gaps = <String>[];
              overlaps.addAll(_overlaps(tester));
              gaps.addAll(_tightGaps(tester));
              final squeezed = _squeezedTexts(tester);
              await _shot(tester, key, label);
              if (s.scroll) {
                // walk down the page: every part must lay out cleanly
                final sc = find.byType(Scrollable);
                for (var i = 1; i <= 12 && sc.evaluate().isNotEmpty; i++) {
                  await tester.drag(sc.first, const Offset(0, -500), warnIfMissed: false);
                  await tester.pump(const Duration(milliseconds: 300));
                  await tester.pump(const Duration(seconds: 1)); // let overscroll stretch settle
                  overlaps.addAll(_overlaps(tester));
                  gaps.addAll(_tightGaps(tester));
                  if (i <= 4) await _shot(tester, key, '${label}_$i');
                }
              }
              FlutterError.onError = prev;
              // Build errors draw the red error box: never allowed either.
              final buildErrs = [for (final e in errs) if (e.library == 'widgets library' || e.exception is FlutterError && '${e.exception}'.contains('build')) e.exceptionAsString().split('\n').first];
              expect(buildErrs, isEmpty, reason: 'build errors on $label');
              expect(_layoutErrors(errs), isEmpty, reason: 'layout errors on $label');
              expect(overlaps.toSet(), isEmpty, reason: 'overlapping widgets on $label');
              expect(gaps.toSet(), isEmpty, reason: 'fields/buttons closer than 8 px on $label');
              expect(squeezed, isEmpty, reason: 'text squeezed to a letter per line on $label');
            } finally {
              FlutterError.onError = prev;
              await tester.pumpWidget(const SizedBox.shrink());
              // The fake client's realtime socket keeps reconnect timers: close it.
              await tester.runAsync(() async {
                try {
                  await app.sb.removeAllChannels();
                  await app.sb.realtime.disconnect();
                } catch (_) {}
              });
              await tester.pump(const Duration(seconds: 30));
            }
          });
        }
      }
    }
  }
}
