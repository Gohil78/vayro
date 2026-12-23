import 'package:flutter_test/flutter_test.dart';
import 'package:vayro/data/models.dart';
import 'package:vayro/data/privacy.dart';

ContactRequest req(String id, String from, String to, String status, {String at = '2026-12-23T10:00:00Z'}) =>
    ContactRequest({'id': id, 'from_user': from, 'to_user': to, 'status': status, 'created_at': at});

void main() {
  const me = 'me';
  final priv = Profile({'id': 'p1', 'account_type': 'private', 'about': 'hi', 'avatar_path': 'a.jpg'});
  final pub = Profile({'id': 'p2', 'account_type': 'public'});
  final old = Profile({'id': 'p3'}); // before the SQL: no column

  test('supported only when my own profile has account_type', () {
    expect(Privacy.supported(null), isFalse);
    expect(Privacy.supported({'id': me}), isFalse);
    expect(Privacy.supported({'id': me, 'account_type': 'public'}), isTrue);
  });

  test('before the SQL everyone is public (nothing hidden)', () {
    expect(Privacy.detailsHidden(me: me, p: priv, supported: false, directChat: false, requests: const []), isFalse);
    expect(Privacy.detailsHidden(me: me, p: old, supported: true, directChat: false, requests: const []), isFalse);
  });

  test('private details hidden until accepted or an existing chat', () {
    expect(Privacy.detailsHidden(me: me, p: priv, supported: true, directChat: false, requests: const []), isTrue);
    expect(Privacy.detailsHidden(me: me, p: pub, supported: true, directChat: false, requests: const []), isFalse);
    // existing 1:1 chat partners count as accepted
    expect(Privacy.detailsHidden(me: me, p: priv, supported: true, directChat: true, requests: const []), isFalse);
    // pending / declined keep it hidden
    expect(Privacy.detailsHidden(me: me, p: priv, supported: true, directChat: false, requests: [req('r', me, 'p1', 'pending')]), isTrue);
    expect(Privacy.detailsHidden(me: me, p: priv, supported: true, directChat: false, requests: [req('r', me, 'p1', 'declined')]), isTrue);
    // accepted either way round
    expect(Privacy.detailsHidden(me: me, p: priv, supported: true, directChat: false, requests: [req('r', me, 'p1', 'accepted')]), isFalse);
    expect(Privacy.detailsHidden(me: me, p: priv, supported: true, directChat: false, requests: [req('r', 'p1', me, 'accepted')]), isFalse);
    // someone else's accepted request does not count
    expect(Privacy.detailsHidden(me: me, p: priv, supported: true, directChat: false, requests: [req('r', 'x', 'p1', 'accepted')]), isTrue);
    // never hidden from myself
    expect(Privacy.detailsHidden(me: 'p1', p: priv, supported: true, directChat: false, requests: const []), isFalse);
  });

  test('parse vayro_request_contact result', () {
    expect(Privacy.parseReach({'status': 'accepted'}), ReachResult.accepted);
    expect(Privacy.parseReach({'status': 'pending', 'id': 'x'}), ReachResult.pending);
    expect(Privacy.parseReach({'status': 'declined'}), ReachResult.pending);
    expect(Privacy.parseReach({'status': 'blocked'}), ReachResult.blocked);
    expect(Privacy.parseReach('accepted'), ReachResult.accepted);
  });

  test('missing server pieces are recognised (fall back to public)', () {
    expect(Privacy.serverMissing(Exception('PGRST202: Could not find the function public.vayro_request_contact')), isTrue);
    expect(Privacy.serverMissing(Exception('relation "public.contact_requests" does not exist (42P01)')), isTrue);
    expect(Privacy.serverMissing(Exception('column profiles.account_type does not exist')), isTrue);
    expect(Privacy.serverMissing(Exception('permission denied')), isFalse);
    expect(Privacy.serverMissing(Exception('network down')), isFalse);
  });

  test('incoming / sent lists and "Request sent"', () {
    final all = [
      req('a', 'x', me, 'pending', at: '2026-12-23T09:00:00Z'),
      req('b', 'y', me, 'pending', at: '2026-12-23T11:00:00Z'),
      req('c', 'z', me, 'declined'),
      req('d', me, 'p1', 'pending'),
      req('e', me, 'p2', 'accepted'),
    ];
    expect(Privacy.incoming(me, all).map((r) => r.id), ['b', 'a']);
    expect(Privacy.sent(me, all).map((r) => r.id), ['d']);
    expect(Privacy.requestSentTo(me, 'p1', all), isTrue);
    expect(Privacy.requestSentTo(me, 'p2', all), isFalse);
    expect(all.first.other(me), 'x');
    expect(all[3].other(me), 'p1');
  });
}
