// WhatsApp group rules, shared by the group info screen (the server enforces
// the same rules in supabase/migrations/2026-12-22-groups-status.sql):
// - the creator is the first admin and can't be removed or dismissed;
// - admins add members, remove members, make admins and dismiss admins;
// - anyone can leave.
// Plus the small "system" notices sent as normal encrypted messages
// (payload {t: fallback text, sys: {a: action, u: user id}}), so older apps
// show the fallback text and new ones show a centred grey line.

/// What the server says about a group (RPC vayro_group_meta), or null when
/// the server doesn't have the group admin update yet.
class GroupMeta {
  const GroupMeta({this.creator, this.admins = const {}, this.isAdmin = false});
  final String? creator;
  final Set<String> admins;
  final bool isAdmin;

  factory GroupMeta.fromJson(Map j) => GroupMeta(
        creator: j['creator'] as String?,
        admins: {for (final a in (j['admins'] as List? ?? const [])) '$a'},
        isAdmin: j['is_admin'] == true,
      );

  bool adminOf(String uid) => admins.contains(uid);
}

class GroupRules {
  const GroupRules(this.meta, this.me);
  final GroupMeta meta;
  final String me;

  bool get canAdd => meta.isAdmin;
  bool canRemove(String uid) => meta.isAdmin && uid != me && uid != meta.creator;
  bool canMakeAdmin(String uid) => meta.isAdmin && uid != me && !meta.adminOf(uid);
  bool canDismiss(String uid) => meta.isAdmin && uid != me && meta.adminOf(uid) && uid != meta.creator;
  bool get canLeave => true;
}

/// System notice actions.
abstract final class GroupSys {
  static const added = 'added';
  static const removed = 'removed';
  static const left = 'left';
  static const admin = 'admin';
  static const unadmin = 'unadmin';

  /// Payload for a notice about [user] (null for "left", which is about the sender).
  static Map<String, dynamic> payload(String action, {String? user, required String fallback}) => {
        't': fallback,
        'sys': {'a': action, 'u': ?user},
      };

  static Map? of(Map? payload) {
    final s = payload?['sys'];
    return s is Map && s['a'] is String ? s : null;
  }

  /// Line shown in the chat, e.g. "Ravi added Mira". [name] resolves ids to names
  /// ("You" for me).
  static String line(Map sys, String sender, String Function(String id) name, String Function(String, Map<String, String>) t) {
    final who = name(sender);
    final u = sys['u'] is String ? name(sys['u'] as String) : '';
    switch (sys['a']) {
      case added:
        return t('{a} added {b}', {'a': who, 'b': u});
      case removed:
        return t('{a} removed {b}', {'a': who, 'b': u});
      case left:
        return t('{a} left', {'a': who});
      case admin:
        return t('{a} made {b} an admin', {'a': who, 'b': u});
      case unadmin:
        return t('{a} dismissed {b} as admin', {'a': who, 'b': u});
      default:
        return '';
    }
  }
}
