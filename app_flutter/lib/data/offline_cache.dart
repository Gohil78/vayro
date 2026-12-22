// Offline cache (WhatsApp-style): everything last loaded is kept on this
// phone so the app opens and shows chats, messages, profiles, Updates and
// statuses without a network.
//
// Files live in the app's private support directory (offline/<uid>/*.vc),
// one JSON document per file, AES-256-GCM encrypted with a random key kept
// in the Android Keystore (flutter_secure_storage). The decrypted contents
// never leave the phone and are wiped on sign out / account deletion.
//
// File format: "VC1" + 12-byte IV + AES-GCM(ciphertext ‖ tag) of UTF-8 JSON.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../crypto/e2e.dart' as e2e;
import 'models.dart';

/// Most messages kept per chat for offline reading.
const offlineMsgsPerChat = 200;

class OfflineCache {
  OfflineCache(this.dir, this.key);

  /// Folder of this account's cache files.
  final Directory dir;

  /// 32-byte AES key, or null to store plain JSON (tests only).
  final Uint8List? key;

  static const _magic = [0x56, 0x43, 0x31]; // "VC1"

  /// Writes are queued per file so two saves never interleave.
  final Map<String, Future<void>> _chain = {};

  static String safeName(String name) => name.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

  File _file(String name) => File('${dir.path}/${safeName(name)}.vc');

  Future<Uint8List> _seal(Object json) async {
    final plain = utf8.encode(jsonEncode(json));
    final k = key;
    if (k == null) return Uint8List.fromList(plain);
    final iv = e2e.randomBytes(12);
    final ct = await e2e.aesGcmEncrypt(k, iv, plain, aad: _magic);
    return Uint8List.fromList([..._magic, ...iv, ...ct]);
  }

  Future<Object?> _open(Uint8List data) async {
    final k = key;
    if (k == null) return jsonDecode(utf8.decode(data));
    if (data.length < 3 + 12 + 16 || data[0] != _magic[0] || data[1] != _magic[1] || data[2] != _magic[2]) return null;
    final plain = await e2e.aesGcmDecrypt(k, data.sublist(3, 15), data.sublist(15), aad: _magic);
    return jsonDecode(utf8.decode(plain));
  }

  /// The stored JSON, or null when missing / unreadable (never throws).
  Future<Object?> read(String name) async {
    try {
      await _chain[name];
      final f = _file(name);
      if (!await f.exists()) return null;
      return await _open(await f.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> readMap(String name) async {
    final v = await read(name);
    return v is Map ? v.cast<String, dynamic>() : null;
  }

  Future<List<dynamic>?> readList(String name) async {
    final v = await read(name);
    return v is List ? v : null;
  }

  /// Save atomically (temp file + rename). Never throws.
  Future<void> write(String name, Object json) {
    final prev = _chain[name] ?? Future<void>.value();
    final next = prev.then((_) async {
      try {
        await dir.create(recursive: true);
        final f = _file(name);
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsBytes(await _seal(json), flush: true);
        await tmp.rename(f.path);
      } catch (_) {}
    });
    _chain[name] = next;
    return next;
  }

  /// Read-modify-write in the same queue (no lost updates).
  Future<void> update(String name, Object Function(Object? current) change) {
    final prev = _chain[name] ?? Future<void>.value();
    final next = prev.then((_) async {
      try {
        final f = _file(name);
        Object? cur;
        if (await f.exists()) {
          try {
            cur = await _open(await f.readAsBytes());
          } catch (_) {}
        }
        await dir.create(recursive: true);
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsBytes(await _seal(change(cur)), flush: true);
        await tmp.rename(f.path);
      } catch (_) {}
    });
    _chain[name] = next;
    return next;
  }

  Future<void> delete(String name) async {
    try {
      await _chain[name];
      final f = _file(name);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Remove every cache file of this account.
  Future<void> wipe() async {
    try {
      await Future.wait(_chain.values);
    } catch (_) {}
    _chain.clear();
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  // ------------------------------------------------ messages of one chat
  static String msgsName(String chatId) => 'msgs_$chatId';

  /// Keep the newest [offlineMsgsPerChat] messages, oldest first.
  Future<void> saveMessages(String chatId, Iterable<ChatMessage> ms) {
    final list = ms.where((m) => !m.pending && !m.failed).map(encodeMessage).toList();
    final keep = list.length > offlineMsgsPerChat ? list.sublist(list.length - offlineMsgsPerChat) : list;
    return write(msgsName(chatId), keep);
  }

  Future<List<ChatMessage>> loadMessages(String chatId) async {
    final l = await readList(msgsName(chatId));
    if (l == null) return [];
    final out = <ChatMessage>[];
    for (final j in l) {
      final m = decodeMessage(j);
      if (m != null) out.add(m);
    }
    out.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return out;
  }

  /// Add / replace one message (one that arrived while its chat was closed).
  Future<void> putMessage(String chatId, ChatMessage m) => update(msgsName(chatId), (cur) {
        final list = cur is List ? List<dynamic>.from(cur) : <dynamic>[];
        final j = encodeMessage(m);
        final i = list.indexWhere((x) => x is Map && (x['r'] as Map?)?['id'] == m.id);
        if (i >= 0) {
          list[i] = j;
        } else {
          list.add(j);
        }
        list.sort((a, b) => '${(a as Map)['r']?['created_at']}'.compareTo('${(b as Map)['r']?['created_at']}'));
        return list.length > offlineMsgsPerChat ? list.sublist(list.length - offlineMsgsPerChat) : list;
      });

  /// Big columns the offline view never needs (it keeps the plaintext).
  static const _dropCols = {'ciphertext', 'keys'};

  static Map<String, dynamic> encodeMessage(ChatMessage m) => {
        'r': {for (final e in m.row.entries) if (!_dropCols.contains(e.key) && !e.key.startsWith('_')) e.key: e.value},
        if (m.payload != null) 'p': m.payload,
        if (m.err != null) 'e': m.err,
        if (m.deleted) 'd': true,
        if (m.receipts.isNotEmpty) 'rc': m.receipts,
        if (m.reactions.isNotEmpty) 'rx': m.reactions,
      };

  static ChatMessage? decodeMessage(Object? j) {
    if (j is! Map) return null;
    final r = j['r'];
    if (r is! Map || r['id'] is! String) return null;
    final m = ChatMessage(r.cast<String, dynamic>(), payload: (j['p'] as Map?)?.cast<String, dynamic>(), err: j['e'] as String?, deleted: j['d'] == true);
    final rc = j['rc'];
    if (rc is Map) {
      for (final e in rc.entries) {
        if (e.value is Map) m.receipts[e.key as String] = (e.value as Map).cast<String, dynamic>();
      }
    }
    final rx = j['rx'];
    if (rx is Map) {
      for (final e in rx.entries) {
        if (e.value is String) m.reactions[e.key as String] = e.value as String;
      }
    }
    return m;
  }

  // ------------------------------------------------ chat list
  static Map<String, dynamic> encodeChat(ChatSummary c) => {
        'chat_id': c.id,
        'is_group': c.isGroup,
        'title': c.title,
        'last_message_at': c.lastMessageAt?.toUtc().toIso8601String(),
        'unread': c.unread,
        'peer_id': c.peerId,
        'member_count': c.memberCount,
        if (c.last != null) 'last_msg': {for (final e in c.last!.entries) if (!_dropCols.contains(e.key)) e.key: e.value},
        if (c.lastPayload != null) 'p': c.lastPayload,
        if (c.lastErr != null) 'e': c.lastErr,
        if (c.lastReceipts.isNotEmpty) 'rc': c.lastReceipts,
      };

  static ChatSummary? decodeChat(Object? j) {
    if (j is! Map || j['chat_id'] is! String) return null;
    final c = ChatSummary.fromRpc(j.cast<String, dynamic>());
    c.lastPayload = (j['p'] as Map?)?.cast<String, dynamic>();
    c.lastErr = j['e'] as String?;
    final rc = j['rc'];
    if (rc is Map) {
      for (final e in rc.entries) {
        if (e.value is Map) c.lastReceipts[e.key as String] = (e.value as Map).cast<String, dynamic>();
      }
    }
    return c;
  }
}

/// Does this error mean "no network" (as opposed to the server refusing)?
/// Network errors keep a message queued; anything else marks it failed.
bool isNetworkError(Object e) {
  if (e is SocketException || e is TimeoutException || e is HandshakeException || e is HttpException) return true;
  final s = e.toString().toLowerCase();
  const hints = [
    'socketexception',
    'failed host lookup',
    'clientexception',
    'connection refused',
    'connection reset',
    'connection closed',
    'connection abort',
    'network is unreachable',
    'no address associated',
    'software caused connection abort',
    'timed out',
    'timeoutexception',
    'xmlhttprequest error',
    'handshakeexception',
    'os error',
  ];
  return hints.any(s.contains);
}
