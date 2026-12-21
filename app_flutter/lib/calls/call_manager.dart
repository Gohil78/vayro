// Voice & video calls: a port of js/calls.js so the app and the website can
// call each other.
//
// WebRTC peer-to-peer (flutter_webrtc). Signalling goes over Supabase Realtime
// broadcast: every user listens on their private topic "inbox:<uid>", event
// "call", and offers / answers / ICE candidates are sent to the other person's
// inbox with exactly the same message shapes as the website:
//   {t:'offer', callId, sdp:{type,sdp}, video, name, re?, from}
//   {t:'answer', callId, sdp, from}   {t:'ice', callId, c:{candidate,sdpMid,sdpMLineIndex}, from}
//   {t:'cancel'|'busy'|'decline'|'end', callId, from}
// Media is DTLS-SRTP encrypted end to end between the two phones/browsers.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart' show ChangeNotifier, debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../config.dart';
import '../data/models.dart';
import '../data/secure_store.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import '../push/notifier.dart';

enum CallPhase { calling, ringing, connecting, connected }

/// One call (incoming or outgoing).
class ActiveCall {
  ActiveCall({required this.id, required this.peerId, required this.peer, required this.video, required this.outgoing, required this.phase, this.offer});
  final String id;
  final String peerId;
  final Profile? peer;
  final bool video;
  final bool outgoing;
  CallPhase phase;
  Map<String, dynamic>? offer;
  String status = '';
  RTCPeerConnection? pc;
  MediaStream? local;
  MediaStream? remote;
  DateTime? t0;
  bool declined = false;
  bool muted = false;
  bool cameraOff = false;
  bool speaker = false;
  bool frontCamera = true;
  Timer? timeout, reoffer, dc, tick;
}

/// What the call screen shows for a moment after a call ends.
class EndedCall {
  const EndedCall(this.name, this.peer, this.video, this.message);
  final String name;
  final Profile? peer;
  final bool video;
  final String message;
}

/// One row of the call log. Same shape as the website's localStorage list
/// (`hush.calls.<uid>`): {id, peer, video, out, result, at, dur}.
class CallLogEntry {
  CallLogEntry(this.raw);
  final Map<String, dynamic> raw;
  String get peer => raw['peer'] as String;
  bool get video => raw['video'] == true;
  bool get out => raw['out'] == true;
  String get result => (raw['result'] as String?) ?? 'missed';
  DateTime get at => DateTime.fromMillisecondsSinceEpoch((raw['at'] as num?)?.toInt() ?? 0);
  int get dur => (raw['dur'] as num?)?.toInt() ?? 0;
  bool get missed => result == 'missed' || result == 'declined-in';
}

const _uuid = Uuid();

class CallManager extends ChangeNotifier {
  CallManager(this.app);
  final VayroApp app;

  ActiveCall? call;
  EndedCall? ended;
  final Map<String, List<Map<String, dynamic>>> _pendingIce = {};
  final LinkedHashSet<String> _finished = LinkedHashSet();
  RealtimeChannel? _inbox;
  final localRenderer = RTCVideoRenderer();
  final remoteRenderer = RTCVideoRenderer();
  bool _renderersReady = false;
  AudioPlayer? _tone;
  Timer? _buzz;
  Timer? _endedTimer;

  List<CallLogEntry> log = [];
  DateTime _seen = DateTime(2000);

  String get _logKey => 'vayro.calls.${app.uid}';
  static const _seenKey = 'vayro.callsSeen';

  /// Missed calls since the Calls tab was last opened (tab badge).
  int get missedUnseen => log.where((e) => e.result == 'missed' && e.at.isAfter(_seen)).length;

  // ------------------------------------------------------------ lifecycle
  Future<void> init() async {
    final uid = app.uid;
    _inbox = app.sb
        .channel('inbox:$uid', opts: const RealtimeChannelConfig(private: VayroConfig.privateChannels))
        .onBroadcast(
            event: 'call',
            callback: (msg) {
              final p = msg['payload'];
              final m = p is Map ? p.cast<String, dynamic>() : msg;
              _onSignal(m).catchError((Object e) => debugPrint('call signal: $e'));
            })
        // Big files phone-to-phone use the same inbox (website: js/p2p.js, event 'ft').
        .onBroadcast(
            event: 'ft',
            callback: (msg) {
              final p = msg['payload'];
              final m = p is Map ? p.cast<String, dynamic>() : msg;
              app.p2p.onSignal(m).catchError((Object e) => debugPrint('ft signal: $e'));
            })
        .subscribe();
    await _loadLog();
  }

  /// Signed out: end any call and stop listening.
  void destroy() {
    end(message: null, notifyPeer: true);
    final ch = _inbox;
    if (ch != null) app.sb.removeChannel(ch);
    _inbox = null;
    log = [];
    notifyListeners();
  }

  Future<void> _ensureRenderers() async {
    if (_renderersReady) return;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    _renderersReady = true;
  }

  // ------------------------------------------------------------ signalling
  /// Broadcast to someone's inbox over Realtime's REST endpoint (like
  /// sendTo() on the website: no need to join their channel).
  /// Send any inbox event (used by the phone-to-phone file transfer, 'ft').
  Future<void> signal(String to, String event, Map<String, dynamic> msg) => _send(to, msg, event: event);

  Future<void> _send(String to, Map<String, dynamic> msg, {bool retried = false, String event = 'call'}) async {
    final token = app.sb.auth.currentSession?.accessToken;
    final res = await http
        .post(
          Uri.parse('${VayroConfig.supabaseUrl}/realtime/v1/api/broadcast'),
          headers: {
            'Content-Type': 'application/json',
            'apikey': VayroConfig.supabaseKey,
            'Authorization': 'Bearer ${token ?? VayroConfig.supabaseKey}',
          },
          body: jsonEncode({
            'messages': [
              {
                'topic': 'inbox:$to',
                'event': event,
                'payload': {...msg, 'from': app.uid},
                'private': VayroConfig.privateChannels,
              },
            ],
          }),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode == 401 && !retried) {
      try {
        await SessionSync.ensureFresh(app.sb.auth, margin: const Duration(hours: 2));
      } catch (_) {}
      return _send(to, msg, retried: true, event: event);
    }
    if (res.statusCode >= 300) debugPrint('call send ${res.statusCode}: ${res.body}');
  }

  void _sendQuiet(String to, Map<String, dynamic> msg) => _send(to, msg).catchError((Object e) => debugPrint('call send: $e'));

  // ------------------------------------------------------------ outgoing
  /// Returns a message to show when the call can't start, else null.
  Future<String?> start(String peerId, {required bool video}) async {
    if (call != null) return t('You are already in a call');
    if (app.isBlocked(peerId)) return t('Unblock this contact to call them');
    final peer = await app.profileOf(peerId);
    final c = call = ActiveCall(id: _uuid.v4(), peerId: peerId, peer: peer, video: video, outgoing: true, phase: CallPhase.calling);
    c.status = t('Calling…');
    _clearEnded();
    notifyListeners();
    try {
      await _setupPeer(c);
      final offer = await c.pc!.createOffer({});
      await c.pc!.setLocalDescription(offer);
      await _send(peerId, {'t': 'offer', 'callId': c.id, 'sdp': offer.toMap(), 'video': video, 'name': app.profile?.name ?? t('Someone')});
      if (call != c) return null;
      _startTone('ringback');
      // Ring the other phone through push even if Vayro is closed there.
      unawaited(app.sb.from('call_pings').insert({'callee': peerId, 'video': video}).then((_) {}, onError: (Object e) => debugPrint('call ping: $e')));
      // Re-offer every 4 s while ringing: someone who opens Vayro from the push
      // joins late and missed the first offer. The latest local description
      // already contains the gathered ICE candidates.
      c.reoffer = Timer.periodic(const Duration(seconds: 4), (tm) async {
        if (call != c || c.phase != CallPhase.calling || c.pc == null) {
          tm.cancel();
          return;
        }
        final d = await c.pc!.getLocalDescription();
        if (d != null && call == c) _sendQuiet(peerId, {'t': 'offer', 'callId': c.id, 'sdp': d.toMap(), 'video': video, 'name': app.profile?.name ?? t('Someone'), 're': true});
      });
      c.timeout = Timer(const Duration(seconds: 45), () {
        if (call == c && c.phase == CallPhase.calling) {
          _sendQuiet(peerId, {'t': 'cancel', 'callId': c.id});
          end(message: t('No answer'));
        }
      });
    } catch (e) {
      debugPrint('call start: $e');
      if (call == c) end(message: _permissionError(e) ? t('Microphone/camera permission denied') : t('Could not start the call'));
    }
    return null;
  }

  bool _permissionError(Object e) {
    final s = e.toString().toLowerCase();
    return s.contains('permission') || s.contains('notallowed') || s.contains('denied');
  }

  Future<void> _setupPeer(ActiveCall c) async {
    await _ensureRenderers();
    final local = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': c.video
          ? {
              'facingMode': 'user',
              'width': {'ideal': 1280},
              'height': {'ideal': 720},
            }
          : false,
    });
    if (call != c) {
      for (final tr in local.getTracks()) {
        await tr.stop();
      }
      await local.dispose();
      throw StateError('ended');
    }
    c.local = local;
    if (c.video) localRenderer.srcObject = local;
    c.speaker = c.video; // video: loudspeaker, voice: earpiece (like a phone call)
    unawaited(Helper.setSpeakerphoneOn(c.speaker).catchError((_) {}));
    final pc = c.pc = await createPeerConnection({
      'iceServers': VayroConfig.iceServers,
      'sdpSemantics': 'unified-plan',
    });
    for (final tr in local.getTracks()) {
      await pc.addTrack(tr, local);
    }
    pc.onTrack = (e) {
      if (call != c) return;
      if (e.streams.isNotEmpty) {
        c.remote = e.streams.first;
        remoteRenderer.srcObject = c.remote;
      }
      notifyListeners();
    };
    pc.onIceCandidate = (cand) {
      if (call != c || cand.candidate == null) return;
      _sendQuiet(c.peerId, {
        't': 'ice',
        'callId': c.id,
        'c': {'candidate': cand.candidate, 'sdpMid': cand.sdpMid, 'sdpMLineIndex': cand.sdpMLineIndex},
      });
    };
    void onState(bool connected, bool failed, bool disconnected) {
      if (call != c) return;
      if (connected) {
        _onConnected();
      } else if (failed) {
        end(message: t('Connection failed — this network may need a TURN server (see README)'), notifyPeer: true);
      } else if (disconnected) {
        c.status = t('Reconnecting…');
        notifyListeners();
        c.dc?.cancel();
        c.dc = Timer(const Duration(seconds: 12), () {
          if (call == c && c.phase != CallPhase.connected) end(message: t('Call dropped'), notifyPeer: true);
        });
      }
    }

    pc.onConnectionState = (s) => onState(
          s == RTCPeerConnectionState.RTCPeerConnectionStateConnected,
          s == RTCPeerConnectionState.RTCPeerConnectionStateFailed,
          s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected,
        );
    // Some Android builds report only ICE states: use them too.
    pc.onIceConnectionState = (s) {
      if (s == RTCIceConnectionState.RTCIceConnectionStateConnected || s == RTCIceConnectionState.RTCIceConnectionStateCompleted) onState(true, false, false);
    };
  }

  // ------------------------------------------------------------ incoming
  Future<void> _onSignal(Map<String, dynamic> m) async {
    final c = call;
    final type = m['t'] as String?;
    final callId = m['callId'] as String?;
    final from = m['from'] as String?;
    if (type == null || callId == null || from == null || from == app.me?.id) return;
    if (type == 'offer') {
      if (c != null && c.id == callId) return; // re-offer of the call we already show
      if (_finished.contains(callId)) return; // re-offer of a call we declined / missed
      if (app.isBlocked(from)) return; // blocked: never ring
      if (c != null) {
        _sendQuiet(from, {'t': 'busy', 'callId': callId});
        return;
      }
      final peer = await app.profileOf(from);
      if (peer == null || call != null) return; // not someone we share a chat with
      final video = m['video'] == true;
      final nc = call = ActiveCall(id: callId, peerId: from, peer: peer, video: video, outgoing: false, phase: CallPhase.ringing, offer: (m['sdp'] as Map?)?.cast<String, dynamic>());
      nc.status = video ? t('Incoming video call') : t('Incoming voice call');
      _clearEnded();
      notifyListeners();
      _startTone('ring');
      nc.timeout = Timer(const Duration(seconds: 45), () {
        if (call == nc && nc.phase == CallPhase.ringing) end(message: t('Missed call'));
      });
      if (!app.resumed) {
        // In the background: ring with a call notification that opens the app.
        unawaited(Notifier.showIncomingCall(chatId: _chatWith(from) ?? '', title: peer.name, body: nc.status));
      }
      return;
    }
    if (c == null || callId != c.id || from != c.peerId) {
      if (type == 'ice' && m['c'] is Map) {
        final l = _pendingIce.putIfAbsent(callId, () => []);
        l.add((m['c'] as Map).cast<String, dynamic>());
        if (l.length > 50) l.removeAt(0);
      }
      return;
    }
    switch (type) {
      case 'answer':
        if (c.phase != CallPhase.calling) break; // duplicate answer
        c.timeout?.cancel();
        c.reoffer?.cancel();
        _stopTone();
        final sdp = (m['sdp'] as Map).cast<String, dynamic>();
        await c.pc!.setRemoteDescription(RTCSessionDescription(sdp['sdp'] as String?, sdp['type'] as String?));
        if (c.phase == CallPhase.calling) c.phase = CallPhase.connecting;
        if (c.phase != CallPhase.connected) c.status = t('Connecting…');
        notifyListeners();
        await _flushIce(c);
      case 'ice':
        final cand = (m['c'] as Map?)?.cast<String, dynamic>();
        if (cand == null) break;
        if (c.pc != null && await c.pc!.getRemoteDescription() != null) {
          await _addIce(c, cand);
        } else {
          _pendingIce.putIfAbsent(c.id, () => []).add(cand);
        }
      case 'decline':
        end(message: t('Call declined'));
      case 'busy':
        end(message: t('Busy on another call'));
      case 'cancel':
        end(message: t('Missed call'));
      case 'end':
        end(message: t('Call ended'));
    }
  }

  Future<void> _addIce(ActiveCall c, Map<String, dynamic> cand) async {
    try {
      final idx = cand['sdpMLineIndex'];
      await c.pc?.addCandidate(RTCIceCandidate(cand['candidate'] as String?, cand['sdpMid'] as String?, idx is num ? idx.toInt() : int.tryParse('$idx')));
    } catch (_) {}
  }

  Future<void> _flushIce(ActiveCall c) async {
    final l = _pendingIce.remove(c.id) ?? const [];
    for (final cand in l) {
      await _addIce(c, cand);
    }
  }

  String? _chatWith(String peerId) {
    for (final ch in app.chats.values) {
      if (!ch.isGroup && ch.peerId == peerId) return ch.id;
    }
    return null;
  }

  Future<void> accept() async {
    final c = call;
    if (c == null || c.outgoing || c.phase != CallPhase.ringing) return;
    c.timeout?.cancel();
    _stopTone();
    unawaited(Notifier.cancelIncomingCall());
    c.phase = CallPhase.connecting;
    c.status = t('Connecting…');
    notifyListeners();
    try {
      await _setupPeer(c);
      final offer = c.offer!;
      await c.pc!.setRemoteDescription(RTCSessionDescription(offer['sdp'] as String?, offer['type'] as String?));
      await _flushIce(c);
      final ans = await c.pc!.createAnswer({});
      await c.pc!.setLocalDescription(ans);
      await _send(c.peerId, {'t': 'answer', 'callId': c.id, 'sdp': ans.toMap()});
    } catch (e) {
      debugPrint('call accept: $e');
      if (call == c) {
        _sendQuiet(c.peerId, {'t': 'end', 'callId': c.id});
        end(message: _permissionError(e) ? t('Microphone/camera permission denied') : t('Could not answer'));
      }
    }
  }

  void decline() {
    final c = call;
    if (c == null) return;
    c.declined = true;
    _sendQuiet(c.peerId, {'t': 'decline', 'callId': c.id});
    end(message: null);
  }

  void hangup() {
    final c = call;
    if (c == null) return;
    if (c.phase == CallPhase.ringing) return decline();
    _sendQuiet(c.peerId, {'t': c.phase == CallPhase.calling ? 'cancel' : 'end', 'callId': c.id});
    end(message: t('Call ended'));
  }

  void _onConnected() {
    final c = call;
    if (c == null || c.phase == CallPhase.connected) return;
    c.dc?.cancel();
    c.timeout?.cancel();
    c.reoffer?.cancel();
    _stopTone();
    c.phase = CallPhase.connected;
    c.t0 ??= DateTime.now();
    c.status = _fmt(Duration.zero);
    HapticFeedback.lightImpact();
    unawaited(Helper.setSpeakerphoneOn(c.speaker).catchError((_) {}));
    c.tick?.cancel();
    c.tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (call != c) return;
      c.status = _fmt(DateTime.now().difference(c.t0!));
      notifyListeners();
    });
    notifyListeners();
  }

  static String _fmt(Duration d) {
    final s = d.inSeconds;
    final h = s ~/ 3600;
    final mm = ((s % 3600) ~/ 60).toString().padLeft(h > 0 ? 2 : 1, '0');
    final ss = (s % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  /// Releases every resource: tracks, peer connection, timers, tones.
  /// `message` is shown on the call screen for a moment (null: close at once).
  void end({String? message, bool notifyPeer = false}) {
    final c = call;
    if (c == null) return;
    if (notifyPeer) _sendQuiet(c.peerId, {'t': c.phase == CallPhase.calling ? 'cancel' : 'end', 'callId': c.id});
    call = null;
    _addLog(c);
    _finished.add(c.id);
    while (_finished.length > 50) {
      _finished.remove(_finished.first);
    }
    for (final tm in [c.timeout, c.dc, c.tick, c.reoffer]) {
      tm?.cancel();
    }
    _stopTone();
    unawaited(Notifier.cancelIncomingCall());
    _pendingIce.remove(c.id);
    final pc = c.pc;
    final local = c.local;
    if (_renderersReady) {
      localRenderer.srcObject = null;
      remoteRenderer.srcObject = null;
    }
    () async {
      try {
        if (pc != null) {
          pc.onTrack = null;
          pc.onIceCandidate = null;
          pc.onConnectionState = null;
          pc.onIceConnectionState = null;
          await pc.close();
          await pc.dispose();
        }
      } catch (_) {}
      try {
        if (local != null) {
          for (final tr in local.getTracks()) {
            await tr.stop();
          }
          await local.dispose();
        }
      } catch (_) {}
      try {
        await Helper.setSpeakerphoneOn(false);
      } catch (_) {}
    }();
    if (message != null) {
      final name = c.peer?.name ?? app.nameOf(c.peerId);
      ended = EndedCall(name, c.peer, c.video, message);
      _endedTimer?.cancel();
      _endedTimer = Timer(const Duration(milliseconds: 1600), _clearEnded);
    }
    notifyListeners();
  }

  void _clearEnded() {
    _endedTimer?.cancel();
    if (ended == null) return;
    ended = null;
    notifyListeners();
  }

  /// Close the "Call ended" card now (tap).
  void dismissEnded() => _clearEnded();

  // ------------------------------------------------------------ in-call controls
  void toggleMute() {
    final c = call;
    final tracks = c?.local?.getAudioTracks() ?? const <MediaStreamTrack>[];
    if (c == null || tracks.isEmpty) return;
    c.muted = !c.muted;
    for (final tr in tracks) {
      tr.enabled = !c.muted;
    }
    HapticFeedback.selectionClick();
    notifyListeners();
  }

  void toggleCamera() {
    final c = call;
    final tracks = c?.local?.getVideoTracks() ?? const <MediaStreamTrack>[];
    if (c == null || tracks.isEmpty) return;
    c.cameraOff = !c.cameraOff;
    for (final tr in tracks) {
      tr.enabled = !c.cameraOff;
    }
    HapticFeedback.selectionClick();
    notifyListeners();
  }

  Future<void> switchCamera() async {
    final c = call;
    final tracks = c?.local?.getVideoTracks() ?? const <MediaStreamTrack>[];
    if (c == null || tracks.isEmpty) return;
    try {
      c.frontCamera = await Helper.switchCamera(tracks.first);
      HapticFeedback.selectionClick();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> toggleSpeaker() async {
    final c = call;
    if (c == null) return;
    c.speaker = !c.speaker;
    notifyListeners();
    try {
      await Helper.setSpeakerphoneOn(c.speaker);
    } catch (_) {}
    HapticFeedback.selectionClick();
  }

  // ------------------------------------------------------------ tones
  void _startTone(String kind) {
    _stopTone();
    final p = _tone = AudioPlayer();
    () async {
      try {
        await p.setAsset('assets/sounds/$kind.wav');
        await p.setLoopMode(LoopMode.one);
        if (_tone == p) await p.play();
      } catch (e) {
        debugPrint('tone: $e');
      }
    }();
    if (kind == 'ring') {
      HapticFeedback.vibrate();
      _buzz = Timer.periodic(const Duration(milliseconds: 1200), (_) => HapticFeedback.vibrate());
    }
  }

  void _stopTone() {
    _buzz?.cancel();
    _buzz = null;
    final p = _tone;
    _tone = null;
    if (p != null) {
      p.stop().then((_) => p.dispose(), onError: (_) => p.dispose());
    }
  }

  // ------------------------------------------------------------ call log (this phone only, like the website)
  Future<void> _loadLog() async {
    try {
      final raw = await SecureStore.read(_logKey);
      final list = raw == null ? const [] : jsonDecode(raw) as List;
      log = [for (final e in list) if (e is Map && e['peer'] is String) CallLogEntry(e.cast<String, dynamic>())];
      final seen = int.tryParse(await SecureStore.read(_seenKey) ?? '');
      if (seen != null) _seen = DateTime.fromMillisecondsSinceEpoch(seen);
      unawaited(app.ensureProfiles(log.map((e) => e.peer)));
    } catch (_) {
      log = [];
    }
    notifyListeners();
  }

  void _addLog(ActiveCall c) {
    final answered = c.t0 != null;
    final result = answered ? 'answered' : c.outgoing ? 'unanswered' : c.declined ? 'declined-in' : 'missed';
    log.insert(
        0,
        CallLogEntry({
          'id': c.id,
          'peer': c.peerId,
          'video': c.video,
          'out': c.outgoing,
          'result': result,
          'at': DateTime.now().millisecondsSinceEpoch,
          'dur': answered ? DateTime.now().difference(c.t0!).inSeconds : 0,
        }));
    if (log.length > 100) log = log.sublist(0, 100);
    unawaited(SecureStore.write(_logKey, jsonEncode([for (final e in log) e.raw])).catchError((_) {}));
  }

  /// The Calls tab was opened: clear the missed-call badge.
  void markSeen() {
    if (missedUnseen == 0) return;
    _seen = DateTime.now();
    unawaited(SecureStore.write(_seenKey, '${_seen.millisecondsSinceEpoch}').catchError((_) {}));
    notifyListeners();
  }

  Future<void> clearLog() async {
    log = [];
    notifyListeners();
    await SecureStore.delete(_logKey);
  }
}
