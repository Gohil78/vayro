import '../util/format.dart';

class Profile {
  Profile(this.raw);
  final Map<String, dynamic> raw;

  String get id => raw['id'] as String;
  String? get username => raw['username'] as String?;
  String? get displayName => raw['display_name'] as String?;
  String? get about => raw['about'] as String?;
  String? get avatarPath => raw['avatar_path'] as String?;
  String? get currentKeyId => raw['current_key_id'] as String?;
  DateTime? get lastSeen => parseTs(raw['last_seen']);

  String get name {
    final d = displayName;
    if (d != null && d.trim().isNotEmpty) return d;
    final u = username;
    return u != null && u.isNotEmpty ? '@$u' : 'Someone';
  }

  Profile merge(Map<String, dynamic> other) => Profile({...raw, ...other});
}

/// One read receipt row: {message_id, user_id, delivered_at, read_at}.
typedef Receipt = Map<String, dynamic>;

enum Tick { none, pending, sent, delivered, read, failed }

/// Port of tickOf()/ticks() in the web app.
Tick tickFor(Iterable<Receipt> receipts, int memberCount) {
  final rs = receipts.toList();
  final n = (memberCount - 1).clamp(1, 1 << 20);
  if (rs.length >= n && rs.isNotEmpty && rs.every((r) => r['read_at'] != null)) return Tick.read;
  if (rs.length >= n && rs.isNotEmpty && rs.every((r) => r['delivered_at'] != null)) return Tick.delivered;
  return Tick.sent;
}

class ChatSummary {
  ChatSummary({
    required this.id,
    required this.isGroup,
    this.title,
    this.lastMessageAt,
    this.unread = 0,
    this.peerId,
    this.memberCount = 2,
    this.last,
    this.lastPayload,
    this.lastErr,
  });

  final String id;
  final bool isGroup;
  String? title;
  DateTime? lastMessageAt;
  int unread;
  String? peerId;
  int memberCount;
  Map<String, dynamic>? last;
  Map<String, dynamic>? lastPayload;
  String? lastErr;
  Map<String, Receipt> lastReceipts = {};

  factory ChatSummary.fromRpc(Map<String, dynamic> c) => ChatSummary(
        id: c['chat_id'] as String,
        isGroup: c['is_group'] == true,
        title: c['title'] as String?,
        lastMessageAt: parseTs(c['last_message_at']),
        unread: (c['unread'] as num?)?.toInt() ?? 0,
        peerId: c['peer_id'] as String?,
        memberCount: (c['member_count'] as num?)?.toInt() ?? 2,
        last: (c['last_msg'] as Map?)?.cast<String, dynamic>(),
      );
}

/// Per-user chat settings from `chat_prefs` (2026-12-19 migration).
class ChatPref {
  ChatPref(this.raw);
  final Map<String, dynamic> raw;
  DateTime? get mutedUntil => parseTs(raw['muted_until']);
  bool get muted => mutedUntil != null && mutedUntil!.isAfter(DateTime.now());
  bool get hidden => raw['hidden'] == true;
  bool get archived => raw['archived'] == true;
  bool get markedUnread => raw['marked_unread'] == true;
  DateTime? get pinnedAt => parseTs(raw['pinned_at']);
  DateTime? get clearedAt => parseTs(raw['cleared_at']);
  DateTime? get deletedAt => parseTs(raw['deleted_at']);

  static const fields = ['pinned_at', 'muted_until', 'archived', 'hidden', 'marked_unread', 'cleared_at', 'deleted_at'];

  /// Full chat_prefs row, like Prefs.push() on the website.
  Map<String, dynamic> toRow(String uid, String chatId) => {
        'user_id': uid,
        'chat_id': chatId,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        for (final f in fields) f: raw[f] ?? (f == 'archived' || f == 'hidden' || f == 'marked_unread' ? false : null),
      };
}

/// A message in an open chat.
class ChatMessage {
  ChatMessage(this.row, {this.payload, this.err, this.deleted = false, this.pending = false});
  Map<String, dynamic> row;
  Map<String, dynamic>? payload;
  String? err;
  bool deleted;
  bool pending;
  bool failed = false;
  double? progress; // upload/download 0..1
  String? localPath; // decrypted media on this device
  final Map<String, Receipt> receipts = {};

  /// user id → emoji (reactions table).
  final Map<String, String> reactions = {};

  /// Kept so a failed send can be retried without re-encrypting.
  Future<void> Function()? retry;

  String get id => row['id'] as String;
  String get senderId => row['sender_id'] as String;
  String get kind => (row['kind'] as String?) ?? 'text';
  DateTime get createdAt => parseTs(row['created_at']) ?? DateTime.now();
  Map? get media => payload?['m'] as Map?;
  bool get isP2p => media?['p2p'] != null;
}
