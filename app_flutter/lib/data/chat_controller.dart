import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import '../crypto/e2e.dart' as e2e;
import '../i18n/i18n.dart';
import '../util/format.dart';
import 'media_prep.dart';
import 'secure_store.dart';
import 'models.dart';
import 'offline_cache.dart';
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

  /// Safety net for missed realtime inserts: every 3 s while realtime is
  /// down, every 15 s otherwise.
  Timer? _poll;
  int _pollTick = 0;
  bool _polling = false;

  /// Message being edited (own text, within 2 minutes).
  ChatMessage? editing;

  /// Live typing preview from the other person (1:1 only), decrypted.
  String? draft;
  Timer? _draftTimer;
  Timer? _draftSend;
  String _lastDraft = '';
  String? _draftPeerKid;

  static const editWindow = Duration(minutes: 2);

  /// Messages to show (without those deleted for me on this phone).
  List<ChatMessage> get visible => msgs.where((m) => !(app.flags?.hiddenForMe(m.id) ?? false)).toList();

  bool get peerBlocked => !chat.isGroup && app.isBlocked(chat.peerId);
  String get title => app.chatName(chat);

  Future<void> open() async {
    app.openChatId = chat.id;
    _sub = app.events.listen(_onEvent);
    app.addListener(_appChanged);
    _netLine = app.netLine;
    _joinRealtime();
    await _loadCached();
    await _loadInitial();
    unawaited(_checkKeyChange());
    if (!_alive) return; // closed while loading: start no timer that outlives the screen
    unawaited(app.markRead(chat.id));
    _poll = Timer.periodic(const Duration(seconds: 3), (_) {
      _pollTick++;
      if (!app.realtimeOk || _pollTick % 5 == 0) unawaited(_pollNew());
    });
  }

  /// Fetch rows newer than the newest one we have from the server.
  Future<void> _pollNew() async {
    if (_polling || !_alive || app.crypto == null) return;
    _polling = true;
    try {
      String? since;
      for (final m in msgs.reversed) {
        if (m.pending || m.failed) continue;
        since = m.row['created_at'] as String?;
        if (since != null) break;
      }
      // Empty chat: everything since a minute before we opened it.
      since ??= DateTime.now().toUtc().subtract(const Duration(minutes: 1)).toIso8601String();
      final rows = await app.fetchNewer(chat.id, since);
      for (final r in rows) {
        if (!_alive) return;
        if (_byId[r['id']]?.pending == false) continue;
        await app.injectInsert(r);
      }
    } catch (_) {
    } finally {
      _polling = false;
    }
  }

  String? _netLine;

  /// Network state changed ("Waiting for network…" in the header).
  void _appChanged() {
    final n = app.netLine;
    if (n != _netLine) {
      _netLine = n;
      changed();
    }
  }

  Timer? _saveTimer;

  /// Keep the newest messages of this chat on the phone (offline reading).
  void _saveSoon() {
    if (_saveTimer != null || app.offline == null) return;
    _saveTimer = Timer(const Duration(milliseconds: 1500), _saveNow);
  }

  void _saveNow() {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!loading) unawaited(app.offline?.saveMessages(chat.id, msgs));
  }

  /// Messages saved last time, shown at once (and when there is no network).
  Future<void> _loadCached() async {
    try {
      final cached = await app.offline?.loadMessages(chat.id) ?? const <ChatMessage>[];
      final cleared = app.prefOf(chat.id).clearedAt;
      for (final m in cached) {
        if (cleared != null && !m.createdAt.isAfter(cleared)) continue;
        if (_byId.containsKey(m.id)) continue;
        _byId[m.id] = m;
        msgs.add(m);
      }
      _addQueued();
      if (msgs.isNotEmpty) {
        msgs.sort((a, b) => a.createdAt.compareTo(b.createdAt));
        loading = false;
        if (_alive) notifyListeners();
      }
    } catch (_) {}
  }

  /// Messages written offline that wait for the network (clock icon).
  void _addQueued() {
    for (final m in app.queuedFor(chat.id)) {
      final have = _byId[m.id];
      if (have != null && have != m) msgs.remove(have);
      if (have == m) continue;
      _byId[m.id] = m;
      msgs.add(m);
    }
  }

  @override
  void dispose() {
    _alive = false;
    app.removeListener(_appChanged);
    if (_saveTimer != null) _saveNow();
    _poll?.cancel();
    if (app.openChatId == chat.id) app.openChatId = null;
    _sub?.cancel();
    for (final tm in _typing.values) {
      tm.cancel();
    }
    _draftTimer?.cancel();
    _draftSend?.cancel();
    final pk = _draftPeerKid;
    if (_lastDraft.isNotEmpty && pk != null) {
      // Leaving the chat: remove my draft bubble on the other side now.
      _chatCh?.sendBroadcastMessage(event: 'draft', payload: {
        'payload': {'uid': app.uid, 'kid': app.kid, 'to': pk, 'clear': true},
      }).then((_) {}, onError: (_) {});
    }
    if (_chatCh != null) app.sb.removeChannel(_chatCh!);
    if (_presCh != null) app.sb.removeChannel(_presCh!);
    super.dispose();
  }

  void changed() {
    if (_alive) {
      notifyListeners();
      _saveSoon();
    }
  }

  ChatMessage? byId(String id) => _byId[id];

  /// Shield notice under the header (website checkKeyChange): the contact has
  /// no key yet, or their security code changed since this phone last saw it.
  String? notice;

  void dismissNotice() {
    notice = null;
    changed();
  }

  Future<void> _checkKeyChange() async {
    if (chat.isGroup || chat.peerId == null) return;
    final peer = chat.peerId!;
    final p = app.profiles[peer];
    final name = app.nameOf(peer);
    final kid = p?.currentKeyId;
    if (kid == null) {
      notice = t('{name} hasn’t set up encryption on any device yet. Messages can be sent once they open {app}.', {'name': name, 'app': VayroConfig.appName});
      changed();
      return;
    }
    final k = 'vayro.kid.$peer';
    final prev = await SecureStore.read(k);
    if (prev != null && prev != kid) {
      notice = t('{name}’s security code changed — they probably reinstalled or logged in on a new device. Check the safety number.', {'name': name});
      changed();
    }
    if (prev != kid) await SecureStore.write(k, kid);
  }

  List<Map<String, dynamic>>? _searchRows;
  DateTime _searchAt = DateTime(2000);

  /// Search this chat (messages are end-to-end encrypted, so it runs on the
  /// phone over the newest ~1500 messages, like the website).
  Future<List<(Map<String, dynamic>, String)>> searchMessages(String query) async {
    final q = query.trim().toLowerCase();
    if (q.length < 2) return const [];
    if (_searchRows == null || DateTime.now().difference(_searchAt).inMinutes >= 2) {
      final rows = <Map<String, dynamic>>[];
      final cleared = app.prefOf(chat.id).clearedAt;
      for (var i = 0; i < 3; i++) {
        var qq = app.sb.from('messages').select().eq('chat_id', chat.id).isFilter('deleted_at', null);
        if (cleared != null) qq = qq.gt('created_at', cleared.toUtc().toIso8601String());
        final data = await qq.order('created_at', ascending: false).range(i * 500, i * 500 + 499);
        rows.addAll(data);
        if (data.length < 500) break;
      }
      await app.crypto!.prefetchKeys(rows.map((r) => r['sender_kid'] as String?));
      _searchRows = rows;
      _searchAt = DateTime.now();
    }
    final out = <(Map<String, dynamic>, String)>[];
    for (final row in _searchRows!) {
      if (app.flags?.hiddenForMe(row['id'] as String) ?? false) continue;
      final d = await app.crypto!.decrypt(row);
      final m = d.payload?['m'];
      final text = [d.payload?['t'], if (m is Map) m['name']].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
      if (text.toLowerCase().contains(q)) out.add((row, text));
      if (out.length >= 60) break;
    }
    return out;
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
    try {
      for (final r in await app.reactionsFor(byId.keys.toList())) {
        byId[r['message_id']]?.reactions[r['user_id'] as String] = r['emoji'] as String;
      }
    } catch (_) {}
    return out;
  }

  Future<void> _loadInitial() async {
    if (!chat.isGroup && chat.peerId != null) {
      lastSeen = app.profiles[chat.peerId]?.lastSeen;
      try {
        final p = await app.refreshProfile(chat.peerId!);
        lastSeen = p?.lastSeen;
      } catch (e) {
        app.noteError(e);
      }
    }
    try {
      if (!app.online) throw const SocketException('offline');
      final rows = await app.fetchPage(chat.id);
      hasMore = rows.length >= VayroConfig.pageSize;
      final ms = await _hydrate(rows);
      _merge(ms);
      loadError = null;
      app.noteOk();
    } catch (e) {
      app.noteError(e);
      // Offline (or the server hiccupped) with messages on the phone: show
      // those, quietly. Only an empty chat with no network says anything.
      loadError = msgs.isEmpty && !isNetworkError(e) ? 'Could not load messages.' : null;
    } finally {
      _addQueued();
      msgs.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      loading = false;
      changed();
    }
  }

  /// Add new rows, refresh the ones we already show (receipts, edits...).
  void _merge(List<ChatMessage> ms) {
    // A full page that shares nothing with what we show: there may be a gap
    // between the saved messages and this page, so start again from the page
    // (older ones load on scroll as usual).
    if (ms.length >= VayroConfig.pageSize && !ms.any((m) => _byId.containsKey(m.id))) {
      msgs.removeWhere((m) => !app.isQueued(m.id) && !m.pending && !m.failed);
      _byId.removeWhere((id, m) => !msgs.contains(m));
    }
    for (final m in ms) {
      final have = _byId[m.id];
      if (have == null) {
        _byId[m.id] = m;
        msgs.add(m);
      } else if (!app.isQueued(have.id)) {
        have.row = {...have.row, ...m.row};
        have.receipts.addAll(m.receipts);
        have.reactions
          ..clear()
          ..addAll(m.reactions);
        if (m.payload != null) have.payload = m.payload;
        have.err = m.payload != null ? null : m.err;
        have.deleted = m.deleted;
        have.pending = false;
      }
    }
  }

  /// Newest page again after the app was in the background (realtime may
  /// have been disconnected): add what we missed, refresh receipts.
  Future<void> _catchUp() async {
    try {
      final rows = await app.fetchPage(chat.id);
      if (!hasMore) hasMore = rows.length >= VayroConfig.pageSize;
      _merge(await _hydrate(rows));
      msgs.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      loadError = null;
      changed();
    } catch (e) {
      app.noteError(e);
    }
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
            _hideDraft();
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
        if (m.deleted) m.reactions.clear();
        changed();
      case ReactionChanged(:final rec, :final deleted):
        final m = _byId[rec['message_id']];
        if (m == null || rec['user_id'] == null) return;
        if (deleted) {
          m.reactions.remove(rec['user_id']);
        } else {
          m.reactions[rec['user_id'] as String] = rec['emoji'] as String;
        }
        changed();
      case Resync():
        await _catchUp();
      case LocalChanged(:final id):
        final m = app.outbox.byId(id)?.m;
        if (m != null && !_byId.containsKey(id) && m.row['chat_id'] == chat.id) {
          _byId[id] = m;
          msgs.add(m);
          msgs.sort((a, b) => a.createdAt.compareTo(b.createdAt));
        }
        if (_byId.containsKey(id)) changed();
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
        _onDraft(p).catchError((_) {});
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

  // ------------------------------------------------------------ live typing preview (port of pushDraft / onDraft)
  Future<void> _onDraft(Map p) async {
    final from = p['uid'] as String?;
    if (from == null || from == app.uid || chat.isGroup || from != chat.peerId || peerBlocked) return;
    if (p['to'] != null && p['to'] != app.kid) return; // encrypted for another device of mine
    if (p['clear'] == true) {
      _hideDraft();
      return;
    }
    final kid = p['kid'] as String?;
    if (kid == null) return;
    final c = app.crypto!;
    await c.prefetchKeys([kid]);
    final pub = c.pubs[kid]?.pub;
    if (pub == null) return;
    final key = e2e.draftKey(c.keyPair.privateKey, pub, chat.id, '${c.kid}|$kid|${chat.id}');
    final text = await e2e.openText(key, p['iv'] as String, p['c'] as String);
    _onTyping(from);
    draft = text;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(seconds: 6), _hideDraft);
    changed();
  }

  void _hideDraft() {
    _draftTimer?.cancel();
    if (draft == null) return;
    draft = null;
    changed();
  }

  /// Called on every change of the message box: sends the encrypted draft
  /// 150 ms after the last change (1:1 chats only, like the website).
  void draftChanged(String text) {
    if (chat.isGroup || peerBlocked) return;
    _draftSend?.cancel();
    _draftSend = Timer(const Duration(milliseconds: 150), () => _sendDraftNow(editing != null ? '' : text));
  }

  Future<void> _sendDraftNow(String text) async {
    final v = text.length > 2000 ? text.substring(0, 2000) : text;
    if (v == _lastDraft) return;
    _lastDraft = v;
    try {
      final ms = await app.members(chat.id);
      final peer = ms.where((m) => m.uid != app.uid).firstOrNull;
      final key = peer?.key;
      if (key == null) return;
      _draftPeerKid = key.kid;
      final c = app.crypto!;
      final base = {'uid': app.uid, 'kid': c.kid, 'to': key.kid};
      final Map<String, dynamic> payload;
      if (v.trim().isEmpty) {
        payload = {...base, 'clear': true};
      } else {
        final dk = e2e.draftKey(c.keyPair.privateKey, key.pub, chat.id, '${c.kid}|${key.kid}|${chat.id}');
        payload = {...base, ...await e2e.sealText(dk, v)};
      }
      await _chatCh?.sendBroadcastMessage(event: 'draft', payload: {'payload': payload});
    } catch (_) {}
  }

  /// Message sent or box left: remove my draft bubble on the other side.
  void clearMyDraft() {
    _draftSend?.cancel();
    if (_lastDraft.isNotEmpty) _sendDraftNow('');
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
      return chat.isGroup ? '${typers.map((u) => app.nameOf(u).split(' ').first).join(', ')} ${t('typing…')}' : t('typing…');
    }
    final net = app.netLine;
    if (net != null) return net;
    if (chat.isGroup) return t('{n} members', {'n': chat.memberCount});
    if (peerOnline) return t('online');
    return fmtLastSeen(lastSeen);
  }

  // ------------------------------------------------------------ sending
  Map<String, dynamic>? _quote() {
    final r = replyTo;
    if (r == null) return null;
    return {'s': r.senderId == app.uid ? 'You' : app.nameOf(r.senderId), 't': app.snippet(r)};
  }

  // ------------------------------------------------------------ message actions
  bool canEdit(ChatMessage m) =>
      m.senderId == app.uid && !m.deleted && m.err == null && m.kind == 'text' && !m.pending && !m.failed && DateTime.now().difference(m.createdAt) < editWindow;

  void startEdit(ChatMessage m) {
    replyTo = null;
    editing = m;
    clearMyDraft();
    changed();
  }

  void cancelEdit() {
    editing = null;
    changed();
  }

  /// Saves the edit; returns an error text for the user, or null.
  Future<String?> submitEdit(String text) async {
    final m = editing;
    if (m == null) return null;
    final v = text.trim();
    if (v.isEmpty) return t('Message cannot be empty');
    editing = null;
    changed();
    if (DateTime.now().difference(m.createdAt) >= editWindow) return t('The 2-minute edit window has passed');
    if (v == m.payload?['t']) return null;
    try {
      final row = await app.editMessage(chat.id, m, v);
      m.row = {...m.row, ...row};
      m.payload = {...?m.payload, 't': v};
      changed();
      return null;
    } catch (e) {
      final s = e.toString();
      return s.contains('2 minutes') || s.contains('window') || s.contains('edit window') ? t('The 2-minute edit window has passed') : t('Edit failed');
    }
  }

  Future<String?> unsend(ChatMessage m) async {
    try {
      await app.unsend(m);
      m.row = {...m.row, 'deleted_at': DateTime.now().toUtc().toIso8601String(), 'ciphertext': ''};
      m.deleted = true;
      m.reactions.clear();
      changed();
      return null;
    } catch (e) {
      return t('Could not delete: {e}', {'e': e is PostgrestException ? e.message : e.toString()});
    }
  }

  Future<void> deleteForMe(ChatMessage m) async {
    if (m.failed) {
      msgs.remove(m);
      _byId.remove(m.id);
    } else {
      await app.flags?.set(m.id, chat.id, hidden: true, at: m.row['created_at'] as String?);
    }
    changed();
  }

  bool starred(ChatMessage m) => app.flags?.starred(m.id) ?? false;

  Future<bool> toggleStar(ChatMessage m) async {
    final on = !starred(m);
    await app.flags?.set(m.id, chat.id, star: on, snippet: app.snippet(m), at: m.row['created_at'] as String?, sender: m.senderId);
    changed();
    return on;
  }

  /// Tap the same emoji again to remove it (like the website).
  Future<String?> react(ChatMessage m, String emoji) async {
    final me = app.uid;
    final same = m.reactions[me] == emoji;
    final before = m.reactions[me];
    if (same) {
      m.reactions.remove(me);
    } else {
      m.reactions[me] = emoji;
    }
    changed();
    try {
      await app.react(chat.id, m.id, same ? null : emoji);
      return null;
    } catch (_) {
      if (before == null) {
        m.reactions.remove(me);
      } else {
        m.reactions[me] = before;
      }
      changed();
      return t('Could not save reaction');
    }
  }

  /// Voice note recorded on this phone (AAC in .m4a, plays on the website too).
  Future<void> sendVoice({required Uint8List bytes, required double dur, required List<int> wave, String mime = 'audio/mp4'}) async {
    if (bytes.length > VayroConfig.maxUploadBytes) throw const FileTooBig();
    final m = app.newLocalMessage(chat.id, 'voice', {
      't': '',
      'm': {'name': 'voice-note', 'mime': mime, 'dur': dur, 'wave': wave},
    }, size: bytes.length);
    m.progress = 0;
    _addLocal(m);
    await app.send(chat.id, m, blob: bytes, changed: changed);
  }

  Future<void> sendText(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final rq = _quote();
    final payload = <String, dynamic>{'t': t, 'rq': ?rq};
    final m = app.newLocalMessage(chat.id, 'text', payload, replyTo: replyTo?.id);
    replyTo = null;
    clearMyDraft();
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

  /// A file over 50 MB: goes phone-to-phone (1:1 chats), like the website.
  Future<void> sendBig({required String name, required String path, required int size, String caption = ''}) async {
    final peer = chat.peerId;
    if (chat.isGroup || peer == null) throw const FileTooBig();
    await app.p2p.send(
      chatId: chat.id,
      peerId: peer,
      path: path,
      name: name,
      size: size,
      mime: mimeOf(name),
      caption: caption,
      sendMessage: (payload) async {
        final m = app.newLocalMessage(chat.id, 'doc', payload);
        _addLocal(m);
        await app.send(chat.id, m, changed: changed);
        return m.id;
      },
    );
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
  String toString() => t('Files over {n} MB can’t be sent from the app yet. Use the Vayro website for big files.', {'n': VayroConfig.maxUploadMb});
}
