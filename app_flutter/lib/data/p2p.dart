// Big files (over 50 MB) phone-to-phone over a WebRTC DataChannel: a port of
// the website's js/p2p.js, same signalling and same DataChannel messages (see
// p2p_protocol.dart), so app ⇄ website and app ⇄ app transfers both work.
//
// Nothing is uploaded: the encrypted chat message carries the file name, size
// and a transfer id + secret; the bytes go directly between the two devices
// (DTLS encrypted). The receiver writes the chunks straight to a file and
// acks every 4 MB; after a drop it resumes from the bytes already on disk.
// The sender keeps the file path, so a transfer resumes after an app restart
// as long as the file is still there.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart' show ChangeNotifier, debugPrint;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../config.dart';
import 'p2p_protocol.dart';
import 'vayro_app.dart';

/// A picked file as a real path on this phone: its own path when the picker
/// gives one, else a copy streamed into the app's folder (never all in memory).
Future<String> localFileOf(String? path, String name, Stream<Uint8List> Function() read) async {
  if (path != null && File(path).existsSync()) return path;
  final dir = Directory('${(await getApplicationSupportDirectory()).path}/p2p-out');
  await dir.create(recursive: true);
  final out = File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}-${name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')}');
  final sink = out.openWrite();
  await sink.addStream(read());
  await sink.close();
  return out.path;
}

class _Session {
  _Session(this.rec, this.role, this.pc);
  final P2pRecord rec;
  final String role;
  final RTCPeerConnection pc;
  RTCDataChannel? dc;
  bool dead = false;
  bool answered = false;
  bool endSent = false;
  bool pumping = false;
  int sent = 0;
  int acked = 0;
  int written = 0;
  int lastAck = 0;
  RandomAccessFile? file;
  Future<void> chain = Future.value();
  Timer? connectTimer, dcTimer;
  Completer<void>? ackWait;
  double speed = 0;
  int lastB = 0;
  DateTime lastT = DateTime.now();
}

class P2pManager extends ChangeNotifier {
  P2pManager(this.app);
  final VayroApp app;

  final Map<String, P2pRecord> recs = {};
  final Map<String, _Session> _sess = {};
  Timer? _timer;
  bool _loaded = false;
  Timer? _saveTimer;
  DateTime _notified = DateTime(2000);

  // ------------------------------------------------ lifecycle
  Future<File> _store() async => File('${(await getApplicationSupportDirectory()).path}/p2p-${app.uid}.json');

  Future<void> init() async {
    try {
      final f = await _store();
      if (await f.exists()) {
        final list = jsonDecode(await f.readAsString()) as List;
        for (final j in list) {
          final r = P2pRecord.fromJson((j as Map).cast<String, dynamic>());
          if (r.sending && !r.finished && (r.path == null || !File(r.path!).existsSync())) r.status = 'needfile';
          recs[r.id] = r;
        }
      }
    } catch (e) {
      debugPrint('p2p load: $e');
    }
    _loaded = true;
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _tick());
    Timer(const Duration(milliseconds: 2500), _tick);
    notifyListeners();
  }

  void destroy() {
    _timer?.cancel();
    for (final s in _sess.values.toList()) {
      _drop(s, 'bye', quiet: true);
    }
    recs.clear();
    _loaded = false;
  }

  void _save() {
    if (!_loaded) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () async {
      final cut = DateTime.now().subtract(const Duration(days: 30));
      final keep = recs.values.where((r) => !(r.status == 'done' && r.at.isBefore(cut))).toList();
      final list = keep.length > 300 ? keep.sublist(keep.length - 300) : keep;
      try {
        await (await _store()).writeAsString(jsonEncode([for (final r in list) r.toJson()]));
      } catch (e) {
        debugPrint('p2p save: $e');
      }
    });
  }

  /// Redraw bubbles (throttled while bytes are flowing).
  void _update({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_notified).inMilliseconds < 250) return;
    _notified = now;
    notifyListeners();
  }

  Future<void> _signal(String? to, Map<String, dynamic> msg) async {
    if (to == null) return;
    try {
      await app.calls.signal(to, P2pProto.signalEvent, msg);
    } catch (e) {
      debugPrint('ft send: $e');
    }
  }

  double speedOf(String id) => _sess[id]?.speed ?? 0;

  // ------------------------------------------------ sender: start
  /// Announces a big file in a 1:1 chat. [sendMessage] posts the encrypted
  /// chat message (with the payload) and returns its id.
  Future<void> send({required String chatId, required String peerId, required String path, required String name, required int size, required String mime, required Future<String?> Function(Map<String, dynamic> payload) sendMessage, String caption = ''}) async {
    final id = const Uuid().v4();
    final sec = P2pProto.newSecret();
    final rec = P2pRecord(id: id, role: 'send', chatId: chatId, peer: peerId, name: name, size: size, mime: mime, sec: sec, path: path);
    recs[id] = rec;
    _save();
    rec.msgId = await sendMessage(P2pProto.payload(caption: caption, name: name, mime: mime, size: size, id: id, sec: sec));
    _save();
    _update(force: true);
    _ready(rec);
  }

  void _ready(P2pRecord rec) {
    final msg = rec.msgId;
    if (msg != null) _signal(rec.peer, P2pProto.ready(rec.id, rec.chatId, msg));
  }

  /// Every rendered / received message that carries a phone-to-phone file.
  P2pRecord? note(Map<String, dynamic> row, Map? payload) {
    final p = P2pProto.fromPayload(payload);
    if (p == null || row['deleted_at'] != null || !_loaded) return recs[p?.id];
    var rec = recs[p.id];
    final mine = row['sender_id'] == app.uid;
    if (rec == null) {
      final m = (payload!['m'] as Map);
      final chatId = row['chat_id'] as String;
      rec = P2pRecord(
        id: p.id,
        role: mine ? 'send' : 'recv',
        chatId: chatId,
        msgId: row['id'] as String?,
        peer: mine ? app.chats[chatId]?.peerId : row['sender_id'] as String?,
        name: (m['name'] as String?) ?? 'file',
        size: (m['size'] as num?)?.toInt() ?? 0,
        mime: (m['mime'] as String?) ?? 'application/octet-stream',
        sec: p.sec,
        status: mine ? 'needfile' : 'waiting',
      );
      recs[rec.id] = rec;
      _save();
    }
    if (!rec.sending && !_sess.containsKey(rec.id) && rec.status == 'waiting' && !rec.paused) _request(rec);
    return rec;
  }

  Future<P2pRecord?> _fetchIncoming(String msgId) async {
    final row = await app.sb.from('messages').select().eq('id', msgId).maybeSingle();
    if (row == null) return null;
    final d = await app.crypto!.decrypt(row);
    return d.payload == null ? null : note(row, d.payload);
  }

  void _tick() {
    for (final r in recs.values.toList()) {
      if (_sess.containsKey(r.id) || r.paused || r.finished || r.status == 'needfile') continue;
      if (app.isBlocked(r.peer)) continue;
      if (r.sending) {
        if (r.path != null) _ready(r);
      } else {
        _request(r);
      }
    }
  }

  void _request(P2pRecord rec) {
    if (_sess.containsKey(rec.id) || rec.paused || app.isBlocked(rec.peer)) return;
    final at = rec.reqAt;
    if (at != null && DateTime.now().difference(at).inSeconds < 5) return;
    rec.reqAt = DateTime.now();
    _signal(rec.peer, P2pProto.req(rec.id, rec.sec));
  }

  // ------------------------------------------------ signalling
  Future<void> onSignal(Map<String, dynamic> raw) async {
    final m = P2pProto.parseSignal(raw);
    if (m == null || !_loaded) return;
    final from = m['from'] as String;
    if (app.isBlocked(from)) return;
    var rec = recs[m['id']];
    if (rec == null && m['t'] == 'ready' && m['msg'] is String) {
      rec = await _fetchIncoming(m['msg'] as String).catchError((Object _) => null);
    }
    if (rec == null || rec.peer != from) return;
    switch (m['t']) {
      case 'ready':
        if (!rec.sending && !rec.finished && !rec.paused) {
          rec.reqAt = null;
          rec.status = 'waiting';
          _request(rec);
        }
      case 'req':
        if (!rec.sending || m['sec'] != rec.sec) return;
        if (rec.status == 'done' || rec.status == 'canceled') {
          return _signal(rec.peer, P2pProto.simple(rec.status == 'done' ? 'alreadydone' : 'cancel', rec.id));
        }
        if (rec.paused) return _signal(rec.peer, P2pProto.simple('pause', rec.id));
        if (rec.path == null || !File(rec.path!).existsSync()) {
          rec.status = 'needfile';
          _update(force: true);
          _save();
          return _signal(rec.peer, P2pProto.simple('nofile', rec.id));
        }
        await _offer(rec);
      case 'offer':
        if (!rec.sending) await _answer(rec, (m['sdp'] as Map).cast<String, dynamic>());
      case 'answer':
        final s = _sess[rec.id];
        if (s != null && s.role == 'send' && !s.answered) {
          s.answered = true;
          final sdp = (m['sdp'] as Map);
          try {
            await s.pc.setRemoteDescription(RTCSessionDescription(sdp['sdp'] as String?, sdp['type'] as String?));
          } catch (e) {
            _drop(s, 'sdp');
          }
        }
      case 'nofile':
        if (!rec.sending) {
          rec.status = 'waiting';
          rec.note = 'nofile';
          _update(force: true);
        }
      case 'pause':
        rec.paused = true;
        rec.pausedBy = 'peer';
        _dropId(rec.id);
        _update(force: true);
        _save();
      case 'resume':
        rec.paused = false;
        rec.pausedBy = null;
        rec.reqAt = null;
        _update(force: true);
        _save();
        rec.sending ? _ready(rec) : _request(rec);
      case 'cancel':
        _dropId(rec.id);
        rec.status = 'canceled';
        _update(force: true);
        _save();
        if (!rec.sending) _discardPartial(rec);
    }
  }

  Future<_Session> _newSession(P2pRecord rec, String role) async {
    _dropId(rec.id);
    final pc = await createPeerConnection({'iceServers': VayroConfig.iceServers, 'sdpSemantics': 'unified-plan'});
    final s = _Session(rec, role, pc)
      ..sent = rec.done
      ..acked = rec.done;
    _sess[rec.id] = s;
    rec.status = 'connecting';
    rec.note = null;
    _update(force: true);
    pc.onConnectionState = (st) {
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed || st == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        _drop(s, st.name);
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        s.dcTimer?.cancel();
        s.dcTimer = Timer(const Duration(seconds: 8), () async {
          final now = await pc.getConnectionState();
          if (now != RTCPeerConnectionState.RTCPeerConnectionStateConnected) _drop(s, 'disconnected');
        });
      }
    };
    s.connectTimer = Timer(const Duration(seconds: 30), () {
      if (rec.status == 'connecting') _drop(s, 'timeout');
    });
    return s;
  }

  /// Full SDP after ICE gathering (no trickle), like the website (max 3.5 s).
  Future<Map<String, dynamic>?> _localSdp(RTCPeerConnection pc) async {
    for (var i = 0; i < 35 && pc.iceGatheringState != RTCIceGatheringState.RTCIceGatheringStateComplete; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final d = await pc.getLocalDescription();
    return d == null ? null : {'type': d.type, 'sdp': d.sdp};
  }

  Future<void> _offer(P2pRecord rec) async {
    final s = await _newSession(rec, 'send');
    try {
      final init = RTCDataChannelInit()..ordered = true;
      s.dc = await s.pc.createDataChannel(P2pProto.channelLabel, init);
      _wireSender(s);
      await s.pc.setLocalDescription(await s.pc.createOffer({}));
      final sdp = await _localSdp(s.pc);
      if (_sess[rec.id] != s || sdp == null) return;
      await _signal(rec.peer, P2pProto.offer(rec.id, sdp));
    } catch (e) {
      debugPrint('p2p offer: $e');
      _drop(s, 'offer');
    }
  }

  Future<void> _answer(P2pRecord rec, Map<String, dynamic> sdp) async {
    if (rec.paused || rec.status == 'done' || rec.status == 'canceled') return;
    final s = await _newSession(rec, 'recv');
    s.pc.onDataChannel = (dc) {
      s.dc = dc;
      _wireReceiver(s);
    };
    try {
      await s.pc.setRemoteDescription(RTCSessionDescription(sdp['sdp'] as String?, sdp['type'] as String?));
      await s.pc.setLocalDescription(await s.pc.createAnswer({}));
      final local = await _localSdp(s.pc);
      if (_sess[rec.id] != s || local == null) return;
      await _signal(rec.peer, P2pProto.answer(rec.id, local));
    } catch (e) {
      debugPrint('p2p answer: $e');
      _drop(s, 'answer');
    }
  }

  // ------------------------------------------------ sender data path
  void _wireSender(_Session s) {
    final dc = s.dc!, rec = s.rec;
    dc.onDataChannelState = (st) {
      if (st == RTCDataChannelState.RTCDataChannelClosed) _drop(s, 'closed');
    };
    dc.onMessage = (msg) {
      if (msg.isBinary) return;
      final m = P2pProto.parseControl(msg.text);
      if (m == null) return;
      switch (m['t']) {
        case 'start':
          s.connectTimer?.cancel();
          s.sent = s.acked = P2pProto.clampOffset(m['offset'], rec.size);
          rec.done = s.acked;
          rec.status = 'active';
          s.lastB = s.acked;
          s.lastT = DateTime.now();
          _update(force: true);
          _pump(s);
        case 'ack':
          s.acked = P2pProto.clampOffset(m['n'], rec.size);
          rec.done = s.acked;
          _speed(s);
          _update();
          final w = s.ackWait;
          s.ackWait = null;
          if (w != null && !w.isCompleted) w.complete();
        case 'done':
          rec.done = rec.size;
          rec.status = 'done';
          rec.at = DateTime.now();
          _save();
          _update(force: true);
          _drop(s, 'done', quiet: true);
      }
    };
  }

  Future<void> _pump(_Session s) async {
    if (s.pumping) return;
    final rec = s.rec;
    final path = rec.path;
    if (path == null) return _drop(s, 'nofile');
    s.pumping = true;
    RandomAccessFile? f;
    try {
      f = await File(path).open();
      final size = rec.size;
      var buffered = 0;
      var n = 0;
      while (!s.dead && !rec.paused && s.dc?.state == RTCDataChannelState.RTCDataChannelOpen && s.sent < size) {
        if (n++ % 16 == 0) buffered = await s.dc!.getBufferedAmount();
        if (!P2pProto.canSend(sent: s.sent, acked: s.acked, size: size, buffered: buffered)) {
          if (s.sent - s.acked >= P2pProto.window) {
            final w = s.ackWait = Completer<void>();
            await w.future.timeout(const Duration(seconds: 20), onTimeout: () {});
          } else {
            await Future<void>.delayed(const Duration(milliseconds: 40));
            buffered = await s.dc!.getBufferedAmount();
          }
          continue;
        }
        final len = (size - s.sent) < P2pProto.chunk ? size - s.sent : P2pProto.chunk;
        await f.setPosition(s.sent);
        final buf = await f.read(len);
        if (buf.isEmpty) throw const FileSystemException('file is shorter than expected');
        if (s.dead || s.dc?.state != RTCDataChannelState.RTCDataChannelOpen) break;
        await s.dc!.send(RTCDataChannelMessage.fromBinary(buf));
        s.sent += buf.length;
        buffered += buf.length;
      }
      if (!s.dead && s.sent >= size && !s.endSent && s.dc?.state == RTCDataChannelState.RTCDataChannelOpen) {
        s.endSent = true;
        await s.dc!.send(RTCDataChannelMessage(P2pProto.end(size)));
      }
    } on FileSystemException catch (e) {
      debugPrint('p2p read: $e');
      rec.status = 'needfile';
      _drop(s, 'read');
    } catch (e) {
      debugPrint('p2p pump: $e');
      _drop(s, 'pump');
    } finally {
      s.pumping = false;
      await f?.close();
    }
  }

  // ------------------------------------------------ receiver data path
  /// Where received files go: the app's own folder on the phone's storage
  /// (Android/data/com.gohil78.vayro/files/Vayro), else app documents.
  Future<String> _targetPath(P2pRecord rec) async {
    if (rec.path != null) return rec.path!;
    Directory? base;
    try {
      if (Platform.isAndroid) base = await getExternalStorageDirectory();
    } catch (_) {}
    base ??= await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/Vayro/${rec.id.substring(0, 8)}');
    await dir.create(recursive: true);
    final safe = rec.name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');
    return '${dir.path}/${safe.isEmpty ? 'file' : safe}';
  }

  void _wireReceiver(_Session s) {
    final dc = s.dc!, rec = s.rec;
    var opened = false;
    Future<void> onOpen() async {
      if (opened) return;
      opened = true;
      try {
        final path = rec.path = await _targetPath(rec);
        final file = File(path);
        final have = await file.exists() ? await file.length() : 0;
        if (have > rec.size) throw const FileSystemException('local file is larger than expected');
        s.file = await file.open(mode: FileMode.append);
        s.written = s.lastAck = have;
        rec.done = have;
        s.lastB = have;
        s.lastT = DateTime.now();
        s.connectTimer?.cancel();
        rec.status = 'active';
        _update(force: true);
        _save();
        await dc.send(RTCDataChannelMessage(P2pProto.start(have)));
      } catch (e) {
        debugPrint('p2p open file: $e');
        rec.status = 'error';
        rec.note = '$e';
        _update(force: true);
        _drop(s, 'file', quiet: true);
      }
    }

    dc.onDataChannelState = (st) {
      if (st == RTCDataChannelState.RTCDataChannelOpen) onOpen();
      if (st == RTCDataChannelState.RTCDataChannelClosed) _drop(s, 'closed');
    };
    if (dc.state == RTCDataChannelState.RTCDataChannelOpen) onOpen();
    dc.onMessage = (msg) {
      if (!msg.isBinary) {
        final m = P2pProto.parseControl(msg.text);
        if (m?['t'] == 'end') s.chain = s.chain.then((_) => _finishRecv(s));
        return;
      }
      final Uint8List data = msg.binary;
      s.chain = s.chain.then((_) async {
        if (s.dead) return;
        final f = s.file;
        if (f == null) return;
        await f.writeFrom(data);
        s.written += data.length;
        rec.done = s.written;
        if (s.written - s.lastAck >= P2pProto.ackEvery) {
          s.lastAck = s.written;
          if (dc.state == RTCDataChannelState.RTCDataChannelOpen) await dc.send(RTCDataChannelMessage(P2pProto.ack(s.written)));
          _speed(s);
          _save();
        }
        _update();
      }).catchError((Object e) {
        debugPrint('p2p write: $e');
        rec.note = '$e';
        _drop(s, 'write');
      });
    };
  }

  Future<void> _finishRecv(_Session s) async {
    final rec = s.rec;
    if (s.written < rec.size) return _drop(s, 'short');
    try {
      await s.file?.flush();
      await s.file?.close();
    } catch (_) {}
    s.file = null;
    rec.status = 'done';
    rec.done = rec.size;
    rec.at = DateTime.now();
    _save();
    _update(force: true);
    try {
      await s.dc?.send(RTCDataChannelMessage(P2pProto.done()));
    } catch (_) {}
    Timer(const Duration(milliseconds: 1500), () => _drop(s, 'done', quiet: true));
  }

  // ------------------------------------------------ teardown / retry
  void _dropId(String id) {
    final s = _sess[id];
    if (s != null) _drop(s, 'replaced', quiet: true);
  }

  void _drop(_Session s, String why, {bool quiet = false}) {
    if (s.dead) return;
    s.dead = true;
    if (why != 'done' && why != 'replaced' && why != 'bye') debugPrint('p2p drop ${s.role} $why');
    s.connectTimer?.cancel();
    s.dcTimer?.cancel();
    final w = s.ackWait;
    if (w != null && !w.isCompleted) w.complete();
    if (_sess[s.rec.id] == s) _sess.remove(s.rec.id);
    final dc = s.dc;
    if (dc != null) {
      dc.onMessage = null;
      dc.onDataChannelState = null;
      dc.close().catchError((Object _) {});
    }
    s.pc.onConnectionState = null;
    s.pc.close().catchError((Object _) {});
    final f = s.file;
    if (f != null) {
      s.chain.whenComplete(() => f.close().catchError((Object _) => f));
      s.file = null;
    }
    final rec = s.rec;
    if (!rec.finished && rec.status != 'needfile') {
      rec.status = 'waiting';
      if (!quiet && !rec.paused) {
        Timer(const Duration(seconds: 4), () {
          rec.reqAt = null;
          if (!rec.sending) {
            _request(rec);
          } else if (rec.path != null) {
            _ready(rec);
          }
        });
      }
    }
    _save();
    _update(force: true);
  }

  Future<void> _discardPartial(P2pRecord rec) async {
    final p = rec.path;
    if (p == null || rec.sending) return;
    try {
      await File(p).delete();
    } catch (_) {}
  }

  void _speed(_Session s) {
    final now = DateTime.now();
    final b = s.role == 'send' ? s.acked : s.written;
    final ms = now.difference(s.lastT).inMilliseconds;
    if (ms >= 1000) {
      final v = (b - s.lastB) / (ms / 1000);
      s.speed = s.speed > 0 ? s.speed * .6 + v * .4 : v;
      s.lastB = b;
      s.lastT = now;
    }
  }

  // ------------------------------------------------ user actions
  void pause(P2pRecord rec) {
    rec.paused = true;
    rec.pausedBy = 'me';
    _dropId(rec.id);
    _signal(rec.peer, P2pProto.simple('pause', rec.id));
    _save();
    _update(force: true);
  }

  void resume(P2pRecord rec) {
    rec.paused = false;
    rec.pausedBy = null;
    rec.reqAt = null;
    if (rec.status != 'needfile') rec.status = 'waiting';
    _signal(rec.peer, P2pProto.simple('resume', rec.id));
    _save();
    _update(force: true);
    rec.sending ? _ready(rec) : _request(rec);
  }

  void cancel(P2pRecord rec) {
    _dropId(rec.id);
    rec.status = 'canceled';
    _signal(rec.peer, P2pProto.simple('cancel', rec.id));
    _save();
    _update(force: true);
    if (!rec.sending) _discardPartial(rec);
  }

  /// The sender picked the file again (after the app lost it). Returns false
  /// when it isn't the same file (name and size must match).
  bool fileAgain(P2pRecord rec, String path, String name, int size) {
    if (size != rec.size || name != rec.name) return false;
    rec.path = path;
    rec.status = 'waiting';
    _save();
    _update(force: true);
    _ready(rec);
    return true;
  }
}
