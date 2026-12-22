import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/group_rules.dart';

void main() {
  const creator = 'c', admin = 'a', member = 'm', other = 'o';
  final meta = GroupMeta.fromJson({
    'creator': creator,
    'admins': [creator, admin],
    'is_admin': true,
  });

  test('server answer', () {
    expect(meta.creator, creator);
    expect(meta.adminOf(admin), isTrue);
    expect(meta.adminOf(member), isFalse);
    expect(GroupMeta.fromJson({}).isAdmin, isFalse);
  });

  test('creator (admin) can manage everyone but stays admin', () {
    final r = GroupRules(meta, creator);
    expect(r.canAdd, isTrue);
    expect(r.canRemove(member), isTrue);
    expect(r.canRemove(admin), isTrue);
    expect(r.canRemove(creator), isFalse, reason: 'not myself');
    expect(r.canMakeAdmin(member), isTrue);
    expect(r.canMakeAdmin(admin), isFalse, reason: 'already admin');
    expect(r.canDismiss(admin), isTrue);
  });

  test('another admin cannot remove or dismiss the creator', () {
    final r = GroupRules(meta, admin);
    expect(r.canRemove(creator), isFalse);
    expect(r.canDismiss(creator), isFalse);
    expect(r.canRemove(member), isTrue);
    expect(r.canMakeAdmin(other), isTrue);
  });

  test('members can only leave', () {
    final m = GroupMeta.fromJson({'creator': creator, 'admins': [creator], 'is_admin': false});
    final r = GroupRules(m, member);
    expect(r.canAdd, isFalse);
    expect(r.canRemove(other), isFalse);
    expect(r.canMakeAdmin(other), isFalse);
    expect(r.canDismiss(creator), isFalse);
    expect(r.canLeave, isTrue);
  });

  test('system notices', () {
    String name(String id) => {'c': 'Ravi', 'm': 'Mira'}[id] ?? 'You';
    String tr(String s, Map<String, String> v) => s.replaceAllMapped(RegExp(r'\{(\w+)\}'), (x) => v[x[1]] ?? '');
    final add = GroupSys.payload(GroupSys.added, user: 'm', fallback: 'Ravi added Mira');
    expect(add['t'], 'Ravi added Mira', reason: 'older apps show this text');
    expect(GroupSys.line(GroupSys.of(add)!, 'c', name, tr), 'Ravi added Mira');
    final left = GroupSys.payload(GroupSys.left, fallback: 'Mira left');
    expect((left['sys'] as Map).containsKey('u'), isFalse);
    expect(GroupSys.line(GroupSys.of(left)!, 'm', name, tr), 'Mira left');
    expect(GroupSys.line(GroupSys.of(GroupSys.payload(GroupSys.admin, user: 'm', fallback: ''))!, 'c', name, tr), 'Ravi made Mira an admin');
    expect(GroupSys.line(GroupSys.of(GroupSys.payload(GroupSys.unadmin, user: 'm', fallback: ''))!, 'c', name, tr), 'Ravi dismissed Mira as admin');
    expect(GroupSys.line(GroupSys.of(GroupSys.payload(GroupSys.removed, user: 'm', fallback: ''))!, 'c', name, tr), 'Ravi removed Mira');
    expect(GroupSys.of({'t': 'hi'}), isNull);
    expect(GroupSys.of(null), isNull);
  });
}
