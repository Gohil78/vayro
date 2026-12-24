// The admin panel's server calls, the same RPCs / tables / Edge Function as
// js/admin.js. Only accounts in public.admins can use them: the server checks
// every call again and writes the append-only audit log. Admins can't read
// messages (end-to-end encrypted): only accounts, counts and times.
import 'package:supabase_flutter/supabase_flutter.dart';

class AdminStats {
  AdminStats(this.raw);
  final Map<String, dynamic> raw;
  int n(String k) => (raw[k] as num?)?.toInt() ?? 0;
  List<({String day, int messages, int signups})> get perDay => [
        for (final d in (raw['per_day'] as List? ?? const []))
          if (d is Map) (day: '${d['day']}', messages: (d['messages'] as num?)?.toInt() ?? 0, signups: (d['signups'] as num?)?.toInt() ?? 0),
      ];
  String get timezone => '${raw['timezone'] ?? ''}';

  /// Cards in the same order as the website.
  static const cards = [
    ('users', 'Users'),
    ('new_7d', 'New this week'),
    ('active_24h', 'Active in 24 h'),
    ('messages_total', 'Messages (encrypted)'),
    ('blocked', 'Blocked'),
    ('push_devices', 'Push devices'),
    ('broadcasts', 'Announcements'),
    ('admins', 'Admins'),
  ];
}

class AdminUser {
  AdminUser(this.raw);
  final Map<String, dynamic> raw;
  String get id => raw['id'] as String;
  String? get username => raw['username'] as String?;
  String get email => (raw['email'] as String?) ?? '';
  String get name => (raw['display_name'] as String?)?.trim().isNotEmpty == true ? raw['display_name'] as String : (username ?? email);
  String get label => username != null && username!.isNotEmpty ? '@$username' : email;
  bool get isAdmin => raw['is_admin'] == true;
  bool get blocked => raw['blocked_at'] != null;
  String? get blockReason => raw['block_reason'] as String?;
  int get devices => (raw['devices'] as num?)?.toInt() ?? 0;
  String? get avatarPath => raw['avatar_path'] as String?;
  DateTime? get createdAt => DateTime.tryParse('${raw['created_at']}')?.toLocal();
  DateTime? get lastSeen => DateTime.tryParse('${raw['last_seen'] ?? ''}')?.toLocal();
}

const adminActions = {
  'block': 'Blocked',
  'unblock': 'Unblocked',
  'delete_user': 'Deleted account',
  'broadcast': 'Sent announcement',
  'delete_broadcast': 'Deleted announcement',
  'auth_ban': 'Banned login',
  'auth_unban': 'Unbanned login',
};

/// One audit row as (action, who, extra) text, like the website.
(String, String, String) auditLine(Map<String, dynamic> r) {
  final d = (r['details'] as Map?)?.cast<String, dynamic>() ?? const {};
  final target = r['target_user'] as String?;
  final who = d['username'] != null ? '@${d['username']}' : (target != null && target.length >= 8 ? target.substring(0, 8) : '');
  final action = r['action'] as String? ?? '';
  final extra = action == 'broadcast'
      ? '“${d['title']}” → ${d['audience'] == 'all' ? 'all' : '${d['recipients']} user(s)'}'
      : action == 'delete_broadcast'
          ? '“${d['title']}”'
          : d['reason'] != null
          ? 'Reason: ${d['reason']}'
          : d['error'] != null
              ? 'Error: ${d['error']}'
              : '';
  return (adminActions[action] ?? action, who, extra);
}

/// "26–50 of 120"
String pagerText(int offset, int count, int total) => '${offset + 1}–${offset + count} of $total';

/// Icon names the app knows for "Also from YG" (same list as admin.js).
const ygIcons = ['apps', 'pdf', 'print', 'scan', 'web', 'tools', 'chat', 'photo', 'video', 'music', 'shop', 'money'];

/// SQL file that adds admin_delete_broadcast (owner runs it in Supabase).
const announcementDeleteSql = 'supabase/migrations/2026-12-23-announcement-delete.sql';

/// Clear text for a refused announcement delete (same wording as js/admin.js).
String broadcastDeleteError(Object e) {
  final code = e is PostgrestException ? e.code : null;
  final msg = e is PostgrestException ? e.message : '$e';
  if (code == 'PGRST202' || code == '42883' || (RegExp(r'admin_delete_broadcast', caseSensitive: false).hasMatch(msg) && RegExp(r'could not find|does not exist', caseSensitive: false).hasMatch(msg))) {
    return 'Can’t delete yet: the server needs the update in $announcementDeleteSql (run it in the Supabase SQL editor).';
  }
  if (code == '42501') return 'Delete refused: only admins can delete announcements.';
  return 'Delete failed: $msg';
}

bool validHttpUrl(String v) => RegExp(r'^https?://', caseSensitive: false).hasMatch(v.trim());

class AdminApi {
  AdminApi(this.sb);
  final SupabaseClient sb;
  static const page = 25;

  Future<AdminStats> stats(String tz) async {
    final r = await sb.rpc('admin_stats', params: {'p_days': 14, 'p_tz': tz});
    return AdminStats((r as Map).cast<String, dynamic>());
  }

  /// (users, total)
  Future<(List<AdminUser>, int)> users(String q, int offset) async {
    final r = await sb.rpc('admin_list_users', params: {'p_q': q, 'p_limit': page, 'p_offset': offset});
    final list = [for (final u in (r as List)) AdminUser((u as Map).cast<String, dynamic>())];
    final total = list.isEmpty ? 0 : (list.first.raw['total'] as num?)?.toInt() ?? list.length;
    return (list, total);
  }

  Future<void> setBlock(String uid, bool block, String? reason) =>
      sb.rpc('admin_set_block', params: {'p_user': uid, 'p_block': block, 'p_reason': (reason?.trim().isEmpty ?? true) ? null : reason!.trim()});

  /// Deletes the account (Edge Function admin-users). Returns files removed.
  Future<int> deleteUser(String uid) async {
    final r = await sb.functions.invoke('admin-users', body: {'action': 'delete', 'user_id': uid});
    final d = r.data;
    return d is Map ? (d['files_removed'] as num?)?.toInt() ?? 0 : 0;
  }

  Future<void> broadcast(String title, String body, List<String>? users) =>
      sb.rpc('admin_send_broadcast', params: {'p_title': title, 'p_body': body, 'p_users': users});

  /// Deletes one announcement for everyone (needs $announcementDeleteSql).
  /// Returns false when it was already gone.
  Future<bool> deleteBroadcast(String id) async {
    final r = await sb.rpc('admin_delete_broadcast', params: {'p_id': id});
    return r != false;
  }

  Future<List<Map<String, dynamic>>> audit() async =>
      (await sb.from('admin_audit').select('id,admin_id,action,target_user,details,created_at').order('created_at', ascending: false).limit(50)).cast<Map<String, dynamic>>();

  Future<List<Map<String, dynamic>>> broadcasts() async =>
      (await sb.from('broadcasts').select('id,title,body,audience,created_at').order('created_at', ascending: false).limit(20)).cast<Map<String, dynamic>>();

  Future<List<Map<String, dynamic>>> ygApps() async =>
      (await sb.from('yg_apps').select('id,name,url,icon,logo_url,sort,enabled').order('sort').order('created_at')).cast<Map<String, dynamic>>();

  Future<void> ygAdd({required String name, required String url, required String icon, String? logo, required int sort}) =>
      sb.from('yg_apps').insert({'name': name, 'url': url, 'icon': icon, 'logo_url': (logo?.isEmpty ?? true) ? null : logo, 'sort': sort});

  Future<void> ygUpdate(String id, Map<String, dynamic> patch) =>
      sb.from('yg_apps').update({...patch, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', id);

  Future<void> ygDelete(String id) => sb.from('yg_apps').delete().eq('id', id);

  String avatarUrl(String path) => sb.storage.from('avatars').getPublicUrl(path);
}
