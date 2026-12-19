import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../util/format.dart';
import 'media_prep.dart';
import 'models.dart';
import 'vayro_app.dart';

/// State of one open chat: messages, receipts, typing, presence, sending.
/// Port of the loading / realtime parts of js/chatview.js.
class ChatController extends ChangeNotifier {
  ChatController(this.app, this.chat);

  final VayroApp app;
  final ChatSummary chat;

  final List<ChatMessage> msgs = [];
  final Map<String, ChatMessage> _byId = {};
  bool loading = true;
  bool loadingOlder = false;
  bool hasMore = false;
  String? loadError;

  bool peerOnline = false;
  DateTime? lastSeen;
  final Map<String, Timer> _typing = {};
  Set<String> get typingUsers => _typing.keys.toSet();

  StreamSubscription<MsgEvent>? _sub;
  RealtimeChannel? _chatCh;
  RealtimeChannel? _presCh;
  DateTime _lastTypingSent = DateTime(2000);
  bool _alive = true;

  ChatMessage? replyTo;

  String get title => app.chatName(chat);

  Future<void> open() async {
    app.openChatId = chat.id;
    _sub = app.events.listen(_onEvent);
    _joinRealtime();
    await _loadInitial();
    unawaited(app.markRead(chat.id));
  }

  @override
  void dispose() {
    _alive = false;
    if (app.openChatId == chat.id) app.openChatId = null;
    _sub?.cancel();
    for (final t in _typing.values) {
      t.cancel();
    }
    if (_chatCh != null) app.sb.removeChannel(_chatCh!);
    if (_presCh != null) app.sb.removeChannel(_presCh!);
    super.dispose();
  }

  void changed() {
    if (_alive) notifyListeners();
  }

  // ------------------------------------------------------------ loading
  Future<List<ChatMessage>> _hydrate(List<Map<String, dynamic>> rows) async {
    await app.crypto!.prefetchKeys(rows.map((r) => r['sender_kid'] as String?));
    final out = <ChatMessage>[];
    for (final row in rows) {
      final d = await app.crypto!.decrypt(row);
      out.add(ChatMessage(row, payload: d.payload, err: d.err, deleted: d.deleted));
    }
    final mine = rows.where((r) => r['sender_id'] == app.uid).map((r) => r['id'] as String).toList();
    final rcs = await app.receiptsFor(mine);
    final byId = {for (final m in out) m.id: m};
    for (final r in rcs) {
      byId[r['message_id']]?.receipts[r['user_id'] as String] = r;
    }
    return out;
  }

  Future<void> _loadInitial() async {
    try {
      if (!chat.isGroup && chat.peerId != null) {
        final p = await app.refreshProfile(chat.peerId!);
        lastSeen = p?.lastSeen;
      }
      final rows = await app.fetchPage(chat.id);
      hasMore = rows.length >= VayroConfig.pageSize;
      final ms = await _hydrate(rows);
      for (final m in ms) {
        if (_byId.containsKey(m.id)) continue;
        _byId[m.id] = m;
        msgs.add(m);
      }
      msgs.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      loadError = null;
    } catch (e) {
      loadError = 'Could not load messages.';
    } finally {
      loading = false;
      changed();
    }
  }

  /// Newest page again after the app was in the background (realtime may
  /// have been disconnected): add what we missed, refresh receipts.
  Future<void> _catchUp() async {
    try {
      final ms = await _hydrate(await app.fetchPage(chat.id));
      for (final m in ms) {
        final have = _byId[m.id];
        if (have == null) {
          _byId[m.id] = m;
          msgs.add(m);
        } else {
          have.row = {...have.row, ...m.row};
          have.receipts.addAll(m.receipts);
          if (m.payload != null) have.payload = m.payload;
          have.deleted = m.deleted;
        }
      }
      msgs.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      changed();
    } catch (_) {}
  }

  Future<void> loadOlder() async {
    if (loadingOlder || !hasMore || msgs.isEmpty) return;
    loadingOlder = true;
    try {
      final rows = await app.fetchPage(chat.id, before: msgs.first.row['created_at'] as String?);
      hasMore = rows.length >= VayroConfig.pageSize;
      final ms = (await _hydrate(rows)).where((m) => !_byId.containsKey(m.id)).toList();
      for (final m in ms) {
        _byId[m.id] = m;
      }
      msgs.insertAll(0, ms);
    } catch (_) {
    } finally {
      loadingOlder = false;
      changed();
    }
  }

  // ------------------------------------------------------------ realtime
  void _onEvent(MsgEvent e) async {
    switch (e) {
      case MsgInserted(:final row, :final dec):
        if (row['chat_id'] != chat.id) return;
        final have = _byId[row['id']];
        if (have != null) {
          have.row = {...have.row, ...row};
          have.pending = false;
        } else {
          final m = ChatMessage(row, payload: dec.payload, err: dec.err, deleted: dec.deleted);
          _byId[m.id] = m;
          msgs.add(m);
          if (row['sender_id'] != app.uid) {
            _typing.remove(row['sender_id'])?.cancel();
            unawaited(app.markRead(chat.id));
          }
        }
        changed();
      case MsgUpdated(:final row):
        final m = _byId[row['id']];
        if (m == null) return;
        final merged = {...m.row, ...row};
        final d = await app.crypto!.decrypt(merged);
        m.row = merged;
        m.payload = d.payload ?? m.payload;
        m.err = d.payload != null ? null : d.err;
        m.deleted = d.deleted;
        changed();
      case Resync():
        await _catchUp();
      case ReceiptChanged(:final receipt):
        final m = _byId[receipt['message_id']];
        if (m == null || m.senderId != app.uid) return;
        m.receipts[receipt['user_id'] as String] = receipt;
        changed();
    }
  }

  void _joinRealtime() {
    // Typing indicator: same broadcast as the website ("chat:<id>", event "typing").
    _chatCh = app.sb.channel('chat:${chat.id}', opts: const RealtimeChannelConfig(private: VayroConfig.privateChannels))
      ..onBroadcast(event: 'typing', callback: (msg) {
        final p = (msg['payload'] as Map?) ?? msg;
        _onTyping(p['uid'] as String?);
      })
      ..onBroadcast(event: 'draft', callback: (msg) {
        final p = (msg['payload'] as Map?) ?? msg;
        if (p['clear'] != true) _onTyping(p['uid'] as String?);
      })
      ..subscribe();
    if (!chat.isGroup && chat.peerId != null) {
      _presCh = app.watchPresence(chat.peerId!, (online) {
        if (peerOnline && !online) lastSeen = DateTime.now();
        peerOnline = online;
        changed();
      });
    }
  }

  void _onTyping(String? uid) {
    if (uid == null || uid == app.uid) return;
    _typing.remove(uid)?.cancel();
    _typing[uid] = Timer(const Duration(seconds: 4), () {
      _typing.remove(uid);
      changed();
    });
    changed();
  }

  /// Throttled "typing…" signal (every 2.5 s at most, like the web).
  void userTyped() {
    final now = DateTime.now();
    if (now.difference(_lastTypingSent).inMilliseconds < 2500) return;
    _lastTypingSent = now;
    // supabase_flutter sends the map as the broadcast body, so nest it under
    // "payload" to match what realtime-js sends ({type, event, payload}).
    _chatCh?.sendBroadcastMessage(event: 'typing', payload: {
      'payload': {'uid': app.uid},
    }).then((_) {}, onError: (_) {});
  }

  String statusLine() {
    final typers = typingUsers;
    if (typers.isNotEmpty) {
      return chat.isGroup ? '${typers.map((u) => app.nameOf(u).split(' ').first).join(', ')} typing…' : 'typing…';
    }
    if (chat.isGroup) return '${chat.memberCount} members';
    if (peerOnline) return 'online';
    return fmtLastSeen(lastSeen);
  }

  // ------------------------------------------------------------ sending
  Map<String, dynamic>? _quote() {
    final r = replyTo;
    if (r == null) return null;
    return {'s': r.senderId == app.uid ? 'You' : app.nameOf(r.senderId), 't': app.snippet(r)};
  }

  Future<void> sendText(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final rq = _quote();
    final payload = <String, dynamic>{'t': t, 'rq': ?rq};
    final m = app.newLocalMessage(chat.id, 'text', payload, replyTo: replyTo?.id);
    replyTo = null;
    _addLocal(m);
    await app.send(chat.id, m, changed: changed);
  }

  /// Photos, videos, audio and documents up to 50 MB (encrypted upload).
  Future<void> sendFile({required String name, required Uint8List bytes, String? mime, String caption = ''}) async {
    var type = mime ?? mimeOf(name, bytes.length > 32 ? bytes.sublist(0, 32) : bytes);
    final kind = kindOfMime(type);
    var data = bytes;
    final meta = <String, dynamic>{'name': name, 'mime': type};
    if (kind == 'image') {
      final p = await prepareImage(bytes, type);
      data = p.bytes;
      type = p.mime;
      meta.addAll({'mime': type, if (p.w > 0) 'w': p.w, if (p.h > 0) 'h': p.h, if (p.th != null) 'th': p.th});
    }
    if (data.length > VayroConfig.maxUploadBytes) throw const FileTooBig();
    final m = app.newLocalMessage(chat.id, kind, {'t': caption, 'm': meta}, size: data.length);
    m.progress = 0;
    _addLocal(m);
    await app.send(chat.id, m, blob: data, changed: changed);
  }

  void _addLocal(ChatMessage m) {
    _byId[m.id] = m;
    msgs.add(m);
    changed();
  }

  Future<void> retry(ChatMessage m) async => m.retry?.call();
}

class FileTooBig implements Exception {
  const FileTooBig();
  @override
  String toString() => 'Files over ${VayroConfig.maxUploadMb} MB can’t be sent from the app yet. Use the Vayro website for big files.';
}
