// Offline mode: the encrypted cache on the phone, the outbox of messages
// written without a network, the network-error check, and the status ring
// logic used by the chat list / chat header avatars.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/avatar_cache.dart';
import 'package:vayro/data/models.dart';
import 'package:vayro/data/offline_cache.dart';
import 'package:vayro/data/outbox.dart';
import 'package:vayro/data/status_store.dart';

ChatMessage msg(String id, String at, {String text = 'hi', bool pending = false}) => ChatMessage(
      {'id': id, 'chat_id': 'c1', 'sender_id': 'u1', 'kind': 'text', 'created_at': at, 'ciphertext': 'xxxx', 'keys': {'a': 'b'}},
      payload: {'t': text},
      pending: pending,
    );

StatusItem st(String id, String user, DateTime exp, {bool seen = false}) => StatusItem({
      'id': id,
      'user_id': user,
      'kind': 'text',
      'created_at': exp.subtract(const Duration(hours: 24)).toUtc().toIso8601String(),
      'expires_at': exp.toUtc().toIso8601String(),
    })..seen = seen;

void main() {
  late Directory tmp;
  final key = Uint8List.fromList(List.generate(32, (i) => i));

  setUp(() async => tmp = await Directory.systemTemp.createTemp('vayro-offline'));
  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('OfflineCache', () {
    test('round trip, encrypted at rest', () async {
      final c = OfflineCache(tmp, key);
      await c.write('boot', {'profile': {'id': 'u1', 'username': 'yash', 'about': 'ગુજરાતી નમસ્તે'}});
      final back = await c.readMap('boot');
      expect(back?['profile']['username'], 'yash');
      expect(back?['profile']['about'], 'ગુજરાતી નમસ્તે');
      final raw = await File('${tmp.path}/boot.vc').readAsBytes();
      expect(String.fromCharCodes(raw.sublist(0, 3)), 'VC1');
      expect(String.fromCharCodes(raw).contains('yash'), isFalse, reason: 'plaintext must not be on disk');
    });

    test('wrong key or broken file reads as null (never throws)', () async {
      await OfflineCache(tmp, key).write('chats', [1, 2, 3]);
      final other = OfflineCache(tmp, Uint8List(32));
      expect(await other.read('chats'), isNull);
      await File('${tmp.path}/x.vc').writeAsBytes([1, 2, 3]);
      expect(await other.read('x'), isNull);
      expect(await other.read('missing'), isNull);
    });

    test('messages: big columns dropped, pending / failed not saved, newest kept', () async {
      final c = OfflineCache(tmp, key);
      final ms = [for (var i = 0; i < offlineMsgsPerChat + 20; i++) msg('m$i', '2026-12-22T10:${(i ~/ 60).toString().padLeft(2, '0')}:${(i % 60).toString().padLeft(2, '0')}Z')];
      ms.first.receipts['u2'] = {'message_id': 'm0', 'user_id': 'u2', 'read_at': '2026-12-22T11:00:00Z'};
      ms.last.reactions['u2'] = '👍';
      final queued = msg('q1', '2026-12-22T12:00:00Z', pending: true);
      final failed = msg('f1', '2026-12-22T12:00:01Z')..failed = true;
      await c.saveMessages('c1', [...ms, queued, failed]);
      final back = await c.loadMessages('c1');
      expect(back.length, offlineMsgsPerChat);
      expect(back.first.id, 'm20');
      expect(back.last.id, 'm${offlineMsgsPerChat + 19}');
      expect(back.last.reactions['u2'], '👍');
      expect(back.last.row.containsKey('ciphertext'), isFalse);
      expect(back.last.row.containsKey('keys'), isFalse);
      expect(back.last.payload?['t'], 'hi');
      expect(back.any((m) => m.id == 'q1' || m.id == 'f1'), isFalse);
    });

    test('putMessage adds, replaces and keeps time order (concurrent writes)', () async {
      final c = OfflineCache(tmp, key);
      await Future.wait([
        c.putMessage('c1', msg('b', '2026-12-22T10:00:02Z')),
        c.putMessage('c1', msg('a', '2026-12-22T10:00:01Z')),
        c.putMessage('c1', msg('c', '2026-12-22T10:00:03Z')),
      ]);
      await c.putMessage('c1', msg('b', '2026-12-22T10:00:02Z', text: 'edited'));
      final back = await c.loadMessages('c1');
      expect(back.map((m) => m.id), ['a', 'b', 'c']);
      expect(back[1].payload?['t'], 'edited');
    });

    test('chat summary round trip', () {
      final s = ChatSummary(id: 'c1', isGroup: false, peerId: 'u2', unread: 3, lastMessageAt: DateTime.utc(2026, 12, 22, 10), last: {'id': 'm1', 'sender_id': 'u1', 'ciphertext': 'x'})
        ..lastPayload = {'t': 'hello'}
        ..lastReceipts['u2'] = {'read_at': 'x'};
      final back = OfflineCache.decodeChat(OfflineCache.encodeChat(s))!;
      expect(back.id, 'c1');
      expect(back.peerId, 'u2');
      expect(back.unread, 3);
      expect(back.lastPayload?['t'], 'hello');
      expect(back.last?['ciphertext'], isNull);
      expect(back.lastReceipts['u2']?['read_at'], 'x');
      expect(back.lastMessageAt!.isAtSameMomentAs(DateTime.utc(2026, 12, 22, 10)), isTrue);
    });

    test('wipe removes everything', () async {
      final c = OfflineCache(tmp, key);
      await c.write('chats', []);
      await c.wipe();
      expect(await tmp.exists(), isFalse);
    });
  });

  group('Outbox', () {
    test('oldest first, one entry per message, survives a restart (json)', () {
      final o = Outbox();
      o.add(OutboxEntry('c1', msg('2', '2026-12-22T10:00:02Z', pending: true)));
      o.add(OutboxEntry('c2', msg('1', '2026-12-22T10:00:01Z', pending: true), file: '/data/x.jpg'));
      o.add(OutboxEntry('c1', msg('2', '2026-12-22T10:00:02Z', pending: true)));
      expect(o.items.map((e) => e.id), ['1', '2']);
      expect(o.forChat('c1').single.id, '2');
      final again = Outbox()..load(o.toJson());
      expect(again.items.map((e) => e.id), ['1', '2']);
      expect(again.byId('1')!.file, '/data/x.jpg');
      expect(again.byId('1')!.m.pending, isTrue);
      expect(again.byId('1')!.m.localPath, '/data/x.jpg');
      expect(again.remove('1')?.chatId, 'c2');
      expect(again.has('1'), isFalse);
      expect(again.length, 1);
    });

    test('local error notes are not saved', () {
      final m = msg('1', '2026-12-22T10:00:01Z')..row['_error'] = 'Not sent';
      expect(OutboxEntry('c1', m).toJson()['r'].containsKey('_error'), isFalse);
    });

    test('bad saved data is skipped', () {
      final o = Outbox()..load([null, 3, {'chat': 'c1'}, {'chat': 'c1', 'r': {'no': 'id'}}]);
      expect(o.isEmpty, isTrue);
    });
  });

  group('network errors', () {
    test('no network → queue, server refusal → failed', () {
      expect(isNetworkError(const SocketException('Failed host lookup: x')), isTrue);
      expect(isNetworkError(TimeoutException('t')), isTrue);
      expect(isNetworkError(Exception('ClientException with SocketException: Connection refused')), isTrue);
      expect(isNetworkError(Exception('new row violates row-level security policy')), isFalse);
      expect(isNetworkError(Exception('You are blocked')), isFalse);
    });
  });

  group('status ring', () {
    final now = DateTime.utc(2026, 12, 22, 12);
    test('no status → no ring; expired ones drop out', () {
      expect(ringOf(null), isEmpty);
      final g = StatusGroup('u2', [st('a', 'u2', now.subtract(const Duration(minutes: 1))), st('b', 'u2', now.add(const Duration(hours: 3)))]);
      final live = activeGroup(g, now)!;
      expect(live.items.map((s) => s.id), ['b']);
      expect(activeGroup(StatusGroup('u2', [st('a', 'u2', now)]), now), isNull);
    });

    test('green while unseen, grey when seen (one arc each)', () {
      final g = StatusGroup('u2', [st('a', 'u2', now.add(const Duration(hours: 1)), seen: true), st('b', 'u2', now.add(const Duration(hours: 2)))]);
      expect(ringOf(activeGroup(g, now)), [true, false]);
      expect(activeGroup(g, now)!.startIndex, 1);
      g.items[1].seen = true;
      expect(ringOf(activeGroup(g, now)), [true, true]);
    });

    test('status cache round trip', () {
      final s = st('a', 'u2', now.add(const Duration(hours: 1)), seen: true)
        ..payload = {'t': 'hello', 'bg': '#128C7E'}
        ..views['u3'] = now;
      final back = StatusStore.decodeItem(StatusStore.encodeItem(s))!;
      expect(back.seen, isTrue);
      expect(back.text, 'hello');
      expect(back.views['u3']!.isAtSameMomentAs(now), isTrue);
      expect(back.expiresAt!.isAtSameMomentAs(now.add(const Duration(hours: 1))), isTrue);
    });
  });

  test('avatar file names are stable and file-safe', () {
    final a = AvatarCache.keyOf('https://x.supabase.co/storage/v1/object/public/avatars/u1/1.jpg');
    expect(a, AvatarCache.keyOf('https://x.supabase.co/storage/v1/object/public/avatars/u1/1.jpg'));
    expect(a, isNot(AvatarCache.keyOf('https://x.supabase.co/storage/v1/object/public/avatars/u1/2.jpg')));
    expect(RegExp(r'^[0-9a-f]{16}$').hasMatch(a), isTrue);
  });
}
