import '../util/format.dart';
import 'models.dart';

/// Public / private accounts and contact requests (1.0.11).
///
/// Server side: supabase/migrations/2026-12-23-private-accounts.sql
/// (profiles.account_type, contact_requests, vayro_request_contact,
/// vayro_answer_request). Until that SQL runs, everyone stays public and the
/// app behaves exactly as before.
class ContactRequest {
  ContactRequest(this.raw);
  final Map<String, dynamic> raw;

  String get id => raw['id'] as String;
  String get from => raw['from_user'] as String;
  String get to => raw['to_user'] as String;
  String get status => (raw['status'] as String?) ?? 'pending';
  DateTime? get createdAt => parseTs(raw['created_at']);
  bool get pending => status == 'pending';
  bool get accepted => status == 'accepted';
  bool get declined => status == 'declined';

  /// The other person, seen from [me].
  String other(String me) => from == me ? to : from;
}

/// Result of asking to chat with someone.
enum ReachResult { accepted, pending, blocked }

class Privacy {
  Privacy._();

  /// The column exists once the SQL ran: `select *` on my own profile has it.
  static bool supported(Map<String, dynamic>? myProfile) => myProfile != null && myProfile.containsKey('account_type');

  static bool isPrivate(Map<String, dynamic>? raw) => raw?['account_type'] == 'private';

  /// Photo, About and status of a private account stay hidden until the
  /// request is accepted (or a one-to-one chat already exists).
  static bool detailsHidden({
    required String? me,
    required Profile? p,
    required bool supported,
    required bool directChat,
    required Iterable<ContactRequest> requests,
  }) {
    if (!supported || p == null || me == null || p.id == me) return false;
    if (!isPrivate(p.raw)) return false;
    if (directChat) return false;
    return !requests.any((r) => r.accepted && r.other(me) == p.id && (r.from == me || r.to == me));
  }

  /// vayro_request_contact returns {status: accepted|pending|blocked|declined}.
  /// A declined request is sent again by the server, so it reads as pending.
  static ReachResult parseReach(dynamic r) {
    final s = r is Map ? r['status'] : r;
    return switch (s) {
      'accepted' => ReachResult.accepted,
      'blocked' => ReachResult.blocked,
      _ => ReachResult.pending,
    };
  }

  /// The SQL has not run yet (function / table / column missing): treat
  /// everyone as public instead of failing.
  static bool serverMissing(Object e) {
    final s = e.toString();
    return s.contains('PGRST202') ||
        s.contains('PGRST205') ||
        s.contains('42883') ||
        s.contains('42P01') ||
        s.contains('42703') ||
        s.contains('Could not find the function') ||
        s.contains('Could not find the table') ||
        (s.contains('does not exist') && (s.contains('function') || s.contains('relation') || s.contains('column')));
  }

  /// Incoming requests still waiting for my answer, newest first.
  static List<ContactRequest> incoming(String me, Iterable<ContactRequest> all) =>
      all.where((r) => r.to == me && r.pending).toList()..sort((a, b) => (b.createdAt ?? DateTime(2000)).compareTo(a.createdAt ?? DateTime(2000)));

  /// Requests I sent that are still pending.
  static List<ContactRequest> sent(String me, Iterable<ContactRequest> all) => all.where((r) => r.from == me && r.pending).toList();

  /// "Request sent" for a person I asked and who has not answered yet.
  static bool requestSentTo(String me, String other, Iterable<ContactRequest> all) => all.any((r) => r.from == me && r.to == other && r.pending);
}
