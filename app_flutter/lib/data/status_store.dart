// Status (Updates tab), like WhatsApp: text (with a background colour), photo
// or video posts that last 24 hours, seen by the poster's contacts (people
// with a one-to-one chat with them). Same tables and format as the website
// (js/status.js), from supabase/migrations/2026-12-22-groups-status.sql.
//
// End-to-end encrypted with the message scheme: the payload
//   {t: text, bg: '#rrggbb', m: {k, iv, mime, w, h, th, dur}}
// is AES-GCM encrypted with AAD "status:<owner>|<id>" and the content key is
// wrapped for every contact's current device key (+ the poster's own).
// Photos / videos are encrypted files in the private "status" bucket.
// Contacts who get a new device key after the post can't open it (lock).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart' show ChangeNotifier, debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../crypto/e2e.dart' as e2e;
import '../util/format.dart';
import 'media_prep.dart';
import 'media_store.dart';
import 'status_uploads.dart';
import 'vayro_app.dart';

/// Background colours offered for text statuses (same list on the website).
const statusColors = ['#128C7E', '#25D366', '#34B7F1', '#7E57C2', '#EC407A', '#FF7043', '#5C6BC0', '#26A69A', '#8D6E63', '#455A64'];

const statusLife = Duration(hours: 24);

/// Biggest photo / video for a status (same as the website).
const maxStatusBytes = 50 * 1024 * 1024;

/// Is a status still visible?
bool statusAlive(DateTime? expiresAt, DateTime now) => expiresAt != null && expiresAt.isAfter(now);

/// "5h left" style remaining time, in whole hours/minutes (never negative).
Duration statusLeft(DateTime? expiresAt, DateTime now) {
  if (expiresAt == null) return Duration.zero;
  final d = expiresAt.difference(now);
  return d.isNegative ? Duration.zero : d;
}

/// Statuses of one person, newest last, with which ones I have seen.
class StatusGroup {
  StatusGroup(this.userId, this.items);
  final String userId;
  final List<StatusItem> items;
  bool get allSeen => items.every((s) => s.seen);
  int get unseen => items.where((s) => !s.seen).length;
  DateTime get latest => items.isEmpty ? DateTime(2000) : items.last.createdAt;

  /// First status to open: the first unseen one, else the first.
  int get startIndex {
    final i = items.indexWhere((s) => !s.seen);
    return i < 0 ? 0 : i;
  }
}

/// Only the statuses still alive at [now]; null when none are left.
StatusGroup? activeGroup(StatusGroup? g, DateTime now) {
  if (g == null) return null;
  final alive = g.items.where((s) => statusAlive(s.expiresAt, now)).toList();
  return alive.isEmpty ? null : StatusGroup(g.userId, alive);
}

/// Colours of the ring around a contact's photo: one arc per status,
/// green while not seen, grey once seen (WhatsApp). Empty = no ring.
List<bool> ringOf(StatusGroup? g) => g == null ? const [] : [for (final s in g.items) s.seen];

/// Order of the Updates list: unseen people first (newest first), then seen ones.
List<StatusGroup> orderGroups(Iterable<StatusGroup> groups) {
  final list = groups.where((g) => g.items.isNotEmpty).toList();
  list.sort((a, b) {
    if (a.allSeen != b.allSeen) return a.allSeen ? 1 : -1;
    return b.latest.compareTo(a.latest);
  });
  return list;
}

class StatusItem {
  StatusItem(this.row);
  final Map<String, dynamic> row;
  Map<String, dynamic>? payload;
  String? err;
  bool seen = false;

  /// Own statuses: who saw it (viewer id → time).
  final Map<String, DateTime> views = {};
  String? localPath;

  String get id => row['id'] as String;
  String get userId => row['user_id'] as String;
  String get kind => (row['kind'] as String?) ?? 'text';
  DateTime get createdAt => parseTs(row['created_at']) ?? DateTime.now();
  DateTime? get expiresAt => parseTs(row['expires_at']);
  String? get mediaPath => row['media_path'] as String?;
  String get text => (payload?['t'] as String?) ?? '';
  String get bg => (payload?['bg'] as String?) ?? statusColors.first;
  Map? get media => payload?['m'] as Map?;

  /// Row shape the message decryptor understands.
  Map<String, dynamic> get cryptoRow => {...row, 'chat_id': 'status:$userId', 'kind': 'status'};
}

class StatusStore extends ChangeNotifier {
  StatusStore(this.app);
  final VayroApp app;

  /// False until the server has the statuses table (SQL not run yet).
  bool available = true;
  bool loaded = false;
  bool loading = false;
  List<StatusItem> mine = [];
  Map<String, StatusGroup> others = {};
  RealtimeChannel? _ch;
  DateTime _loadedAt = DateTime(2000);

  /// Photo / video statuses being uploaded in the background (My status ring).
  late final StatusUploadQueue uploads = StatusUploadQueue(_upload);

  /// Posts a picked photo / video in the background and returns at once.
  StatusUpload postInBackground(String path, {String caption = '', String? name}) {
    final n = name ?? path.split(Platform.pathSeparator).last;
    final kind = mimeOf(n).startsWith('video/') ? 'video' : 'image';
    return uploads.add(StatusUpload(id: const Uuid().v4(), kind: kind, path: path, caption: caption, name: n));
  }

  Future<String?> _upload(StatusUpload u, void Function(double) onProgress) async {
    final f = File(u.path);
    if (!await f.exists()) return 'This file is no longer on this device';
    if (await f.length() > maxStatusBytes) return 'Status files can be up to 50 MB';
    final bytes = await f.readAsBytes();
    if (u.kind == 'video') {
      return postMedia('video', bytes, {'mime': mimeOf(u.name)}, caption: u.caption, onProgress: onProgress);
    }
    final p = await prepareImage(bytes, mimeOf(u.name));
    return postMedia('image', p.bytes, {'mime': p.mime, if (p.w > 0) 'w': p.w, if (p.h > 0) 'h': p.h, if (p.th != null) 'th': p.th}, caption: u.caption, onProgress: onProgress);
  }

  static bool _missing(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('42p01') || s.contains('pgrst205') || s.contains('pgrst202') || (s.contains('statuses') && (s.contains('does not exist') || s.contains('could not find')));
  }

  void reset() {
    final ch = _ch;
    if (ch != null) app.sb.removeChannel(ch);
    _ch = null;
    mine = [];
    others = {};
    loaded = false;
    available = true;
    for (final u in [...uploads.items]) {
      uploads.discard(u);
    }
  }

  List<StatusGroup> get groups => orderGroups(others.values);

  /// Active statuses of one contact (not expired), or null: drives the ring
  /// around their photo in the chat list / chat header and the avatar tap.
  StatusGroup? of(String? userId, [DateTime? now]) => activeGroup(others[userId], now ?? DateTime.now());

  // ------------------------------------------------ offline cache
  static Map<String, dynamic> encodeItem(StatusItem s) => {
        'r': {for (final e in s.row.entries) if (e.key != 'ciphertext' && e.key != 'keys') e.key: e.value},
        if (s.payload != null) 'p': s.payload,
        if (s.err != null) 'e': s.err,
        if (s.seen) 's': true,
        if (s.views.isNotEmpty) 'v': {for (final e in s.views.entries) e.key: e.value.toUtc().toIso8601String()},
      };

  static StatusItem? decodeItem(Object? j) {
    if (j is! Map || j['r'] is! Map) return null;
    final it = StatusItem((j['r'] as Map).cast<String, dynamic>())
      ..payload = (j['p'] as Map?)?.cast<String, dynamic>()
      ..err = j['e'] as String?
      ..seen = j['s'] == true;
    final v = j['v'];
    if (v is Map) {
      for (final e in v.entries) {
        final at = parseTs(e.value);
        if (at != null) it.views[e.key as String] = at;
      }
    }
    return it;
  }

  void _save() {
    final all = [...mine, for (final g in others.values) ...g.items];
    unawaited(app.offline?.write('status', {'available': available, 'items': [for (final s in all) encodeItem(s)]}));
  }

  /// Statuses saved on this phone (offline start), without the expired ones.
  Future<void> loadCached() async {
    if (loaded) return;
    final j = await app.offline?.readMap('status');
    if (j == null) return;
    final now = DateTime.now();
    final items = [for (final x in (j['items'] as List?) ?? const []) ?decodeItem(x)].where((s) => statusAlive(s.expiresAt, now)).toList();
    available = j['available'] != false;
    _apply(items);
    loaded = true;
    notifyListeners();
  }

  void _apply(List<StatusItem> items) {
    mine = items.where((s) => s.userId == app.uid).toList();
    final o = <String, List<StatusItem>>{};
    for (final s in items.where((s) => s.userId != app.uid)) {
      o.putIfAbsent(s.userId, () => []).add(s);
    }
    others = {for (final e in o.entries) e.key: StatusGroup(e.key, e.value)};
  }
  int get unseenPeople => others.values.where((g) => !g.allSeen && g.items.isNotEmpty).length;

  /// Load (or refresh) every visible status. Quiet when the server has no table yet.
  Future<void> load({bool force = false}) async {
    if (app.me == null || app.crypto == null || loading) return;
    if (!force && DateTime.now().difference(_loadedAt).inSeconds < 20) return;
    loading = true;
    try {
      final now = DateTime.now().toUtc().toIso8601String();
      final rows = (await app.sb.from('statuses').select().gt('expires_at', now).order('created_at', ascending: true).limit(500)).cast<Map<String, dynamic>>();
      available = true;
      final items = <StatusItem>[];
      for (final r in rows) {
        if (app.isBlocked(r['user_id'] as String?)) continue;
        final it = StatusItem(r);
        final d = await app.crypto!.decrypt(it.cryptoRow);
        it.payload = d.payload;
        it.err = d.err;
        items.add(it);
      }
      final ids = items.map((s) => s.id).toList();
      final views = ids.isEmpty ? <Map<String, dynamic>>[] : (await app.sb.from('status_views').select().inFilter('status_id', ids)).cast<Map<String, dynamic>>();
      final byId = {for (final s in items) s.id: s};
      for (final v in views) {
        final s = byId[v['status_id']];
        if (s == null) continue;
        if (v['viewer'] == app.uid) s.seen = true;
        if (s.userId == app.uid && v['viewer'] != app.uid) s.views[v['viewer'] as String] = parseTs(v['viewed_at']) ?? DateTime.now();
      }
      _apply(items);
      _save();
      await app.ensureProfiles([...others.keys, for (final s in mine) ...s.views.keys]);
      loaded = true;
      _loadedAt = DateTime.now();
      _subscribe();
      unawaited(_cleanupMine());
    } catch (e) {
      if (_missing(e)) {
        available = false;
        loaded = true;
      } else {
        debugPrint('status load: $e');
        app.noteError(e);
      }
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void _subscribe() {
    if (_ch != null) return;
    _ch = app.sb
        .channel('status-${app.uid}')
        .onPostgresChanges(event: PostgresChangeEvent.insert, schema: 'public', table: 'statuses', callback: (_) => load(force: true))
        .onPostgresChanges(event: PostgresChangeEvent.delete, schema: 'public', table: 'statuses', callback: (_) => load(force: true))
        .onPostgresChanges(event: PostgresChangeEvent.insert, schema: 'public', table: 'status_views', callback: (_) => load(force: true))
        .subscribe();
  }

  /// My own expired statuses: delete the file, then the row.
  Future<void> _cleanupMine() async {
    try {
      final now = DateTime.now().toUtc().toIso8601String();
      final old = (await app.sb.from('statuses').select('id,media_path').eq('user_id', app.uid).lt('expires_at', now)).cast<Map<String, dynamic>>();
      if (old.isEmpty) return;
      final paths = [for (final r in old) if (r['media_path'] != null) r['media_path'] as String];
      if (paths.isNotEmpty) await app.sb.storage.from('status').remove(paths);
      await app.sb.from('statuses').delete().inFilter('id', old.map((r) => r['id']).toList());
    } catch (_) {}
  }

  // ------------------------------------------------ posting
  /// Text status with a background colour. Returns an error to show, or null.
  Future<String?> postText(String text, String bg) => _post('text', {'t': text.trim(), 'bg': bg});

  /// Photo or video status ([kind] 'image' | 'video'), [meta] = {mime, w, h, th, dur}.
  Future<String?> postMedia(String kind, Uint8List bytes, Map<String, dynamic> meta, {String caption = '', void Function(double)? onProgress}) async {
    final enc = await e2e.encryptBlob(bytes);
    final id = const Uuid().v4();
    final path = '${app.uid}/$id.bin';
    try {
      await MediaStore.upload(app.sb, path, enc.data, onProgress, bucket: 'status');
    } on UploadFailure catch (e) {
      return e.message;
    }
    final err = await _post(kind, {'t': caption, 'm': {...meta, 'k': enc.key, 'iv': enc.iv, 'size': bytes.length}}, id: id, mediaPath: path);
    if (err != null) {
      try {
        await app.sb.storage.from('status').remove([path]);
      } catch (_) {}
    } else {
      final it = mine.where((s) => s.id == id).firstOrNull;
      if (it != null) it.localPath = await MediaStore.saveLocal('status-$id', 'status.${kind == 'video' ? 'mp4' : 'jpg'}', bytes);
    }
    return err;
  }

  Future<String?> _post(String kind, Map<String, dynamic> payload, {String? id, String? mediaPath}) async {
    final c = app.crypto;
    if (c == null) return 'Not signed in';
    final sid = id ?? const Uuid().v4();
    try {
      final members = await app.contactMembers();
      final enc = await e2e.encryptMessage(
          chatId: 'status:${app.uid}', msgId: sid, payload: payload, senderPriv: c.keyPair.privateKey, senderKid: c.kid, recipients: app.recipientsFor(members));
      final row = await app.sb
          .from('statuses')
          .insert({'id': sid, 'kind': kind, 'ciphertext': enc.ciphertext, 'iv': enc.iv, 'keys': enc.keys, 'sender_kid': c.kid, 'media_path': mediaPath})
          .select()
          .single();
      final it = StatusItem(row)..payload = payload;
      c.remember(it.cryptoRow, payload);
      mine = [...mine, it];
      notifyListeners();
      return null;
    } catch (e) {
      if (_missing(e)) {
        available = false;
        notifyListeners();
        return 'Status needs a server update (the owner runs the Supabase SQL).';
      }
      return 'Could not post the status: $e';
    }
  }

  // ------------------------------------------------ viewing
  Future<void> markSeen(StatusItem s) async {
    if (s.seen || s.userId == app.uid) return;
    s.seen = true;
    _save();
    notifyListeners();
    try {
      await app.sb.from('status_views').upsert({'status_id': s.id, 'viewer': app.uid}, onConflict: 'status_id,viewer', ignoreDuplicates: true);
    } catch (e) {
      debugPrint('status seen: $e');
    }
  }

  /// Decrypted photo / video on this phone.
  Future<String> fileOf(StatusItem s, void Function(double) onProgress) async {
    final have = s.localPath ?? await MediaStore.localPath('status-${s.id}');
    if (have != null) return s.localPath = have;
    final m = s.media, path = s.mediaPath;
    if (m == null || path == null) throw Exception('No file');
    final data = await MediaStore.download(app.sb, path, onProgress, bucket: 'status');
    final plain = await e2e.decryptBlob(data, m['k'] as String, m['iv'] as String);
    return s.localPath = await MediaStore.saveLocal('status-${s.id}', 'status.${s.kind == 'video' ? 'mp4' : 'jpg'}', plain);
  }

  Future<String?> delete(StatusItem s) async {
    try {
      final p = s.mediaPath;
      if (p != null) await app.sb.storage.from('status').remove([p]);
      await app.sb.from('statuses').delete().eq('id', s.id);
      mine = mine.where((x) => x.id != s.id).toList();
      notifyListeners();
      return null;
    } catch (e) {
      return 'Could not delete: $e';
    }
  }
}
