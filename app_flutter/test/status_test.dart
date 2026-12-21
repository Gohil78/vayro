import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/status_store.dart';

void main() {
  final now = DateTime.utc(2026, 12, 22, 12);

  StatusItem item(String id, String user, DateTime created, {bool seen = false}) => StatusItem({
        'id': id,
        'user_id': user,
        'kind': 'text',
        'created_at': created.toIso8601String(),
        'expires_at': created.add(statusLife).toIso8601String(),
      })..seen = seen;

  test('a status lasts 24 hours', () {
    final s = item('1', 'u', now.subtract(const Duration(hours: 23)));
    expect(statusAlive(s.expiresAt, now), isTrue);
    expect(statusLeft(s.expiresAt, now), const Duration(hours: 1));
    final old = item('2', 'u', now.subtract(const Duration(hours: 24, seconds: 1)));
    expect(statusAlive(old.expiresAt, now), isFalse);
    expect(statusLeft(old.expiresAt, now), Duration.zero);
    expect(statusAlive(null, now), isFalse);
  });

  test('crypto row: same AAD scheme as the website (status:<owner>)', () {
    final s = item('abc', 'owner', now);
    expect(s.cryptoRow['chat_id'], 'status:owner');
    expect(s.cryptoRow['id'], 'abc');
    expect(s.cryptoRow['kind'], isNot('system'));
  });

  test('rings: unseen people first, newest first; opens at the first unseen', () {
    final a = StatusGroup('a', [item('1', 'a', now.subtract(const Duration(hours: 3)), seen: true), item('2', 'a', now.subtract(const Duration(hours: 1)))]);
    final b = StatusGroup('b', [item('3', 'b', now.subtract(const Duration(minutes: 5)), seen: true)]);
    final c = StatusGroup('c', [item('4', 'c', now.subtract(const Duration(minutes: 30)))]);
    final empty = StatusGroup('d', []);
    final order = orderGroups([a, b, c, empty]).map((g) => g.userId).toList();
    expect(order, ['c', 'a', 'b']);
    expect(a.startIndex, 1);
    expect(b.startIndex, 0);
    expect(a.unseen, 1);
    expect(b.allSeen, isTrue);
  });

  test('colours are valid #rrggbb', () {
    for (final c in statusColors) {
      expect(RegExp(r'^#[0-9A-F]{6}$').hasMatch(c), isTrue, reason: c);
    }
  });
}
