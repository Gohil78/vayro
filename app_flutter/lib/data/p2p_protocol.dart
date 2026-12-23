// Big files phone-to-phone: the wire format shared with the website (js/p2p.js).
// Pure Dart (no Flutter), so it is unit-tested against the website's format.
//
// Signalling (Realtime broadcast to "inbox:<uid>", event 'ft', `from` added by the sender):
//   receiver → sender  {t:'req', id, sec}           "send me this file"
//   sender   → receiver {t:'offer', id, sdp:{type,sdp}}   (full SDP, no trickle)
//   receiver → sender  {t:'answer', id, sdp}
//   sender   → receiver {t:'ready', id, chat, msg}   "I'm online with the file" (every 15 s)
//   either   → {t:'pause'|'resume'|'cancel'|'nofile'|'alreadydone', id}
// DataChannel "ft" (ordered):
//   receiver → sender  {"t":"start","offset":n}  {"t":"ack","n":bytes}  {"t":"done"}
//   sender   → receiver binary chunks …, then {"t":"end","size":n}
// The chat message is an encrypted 'doc' message whose payload is
//   {t: caption, m: {name, mime, size, p2p: {id, sec}}}
import 'dart:convert';
import 'dart:math';

class P2pProto {
  /// Files bigger than this go phone-to-phone (website: CONFIG.MAX_UPLOAD_MB).
  static const minBytes = 50 * 1024 * 1024;

  /// DataChannel message size this phone sends. 64 KB is the default
  /// max-message-size every browser accepts.
  static const chunk = 64 * 1024;

  /// Keep at most this much queued in the channel (libwebrtc closes the
  /// channel above 16 MB).
  static const high = 8 * 1024 * 1024;

  /// bufferedAmountLowThreshold: wake the sender below this.
  static const low = 4 * 1024 * 1024;

  /// Max bytes sent but not yet on the receiver's disk.
  static const window = 64 * 1024 * 1024;

  /// The receiver acks every 4 MB written.
  static const ackEvery = 4 * 1024 * 1024;

  static const signalEvent = 'ft';
  static const channelLabel = 'ft';

  static const signalTypes = {'req', 'offer', 'answer', 'ready', 'pause', 'resume', 'cancel', 'nofile', 'alreadydone'};

  // ------------------------------------------------ signalling messages
  static Map<String, dynamic> req(String id, String sec) => {'t': 'req', 'id': id, 'sec': sec};
  static Map<String, dynamic> offer(String id, Map<String, dynamic> sdp) => {'t': 'offer', 'id': id, 'sdp': sdp};
  static Map<String, dynamic> answer(String id, Map<String, dynamic> sdp) => {'t': 'answer', 'id': id, 'sdp': sdp};
  static Map<String, dynamic> ready(String id, String chat, String msg) => {'t': 'ready', 'id': id, 'chat': chat, 'msg': msg};
  static Map<String, dynamic> simple(String t, String id) => {'t': t, 'id': id};

  /// A signal from the inbox, or null when it isn't a valid 'ft' message.
  static Map<String, dynamic>? parseSignal(Object? raw) {
    if (raw is! Map) return null;
    final m = raw.cast<String, dynamic>();
    final t = m['t'], id = m['id'], from = m['from'];
    if (t is! String || id is! String || id.isEmpty || from is! String || from.isEmpty) return null;
    if (!signalTypes.contains(t)) return null;
    if ((t == 'offer' || t == 'answer') && m['sdp'] is! Map) return null;
    return m;
  }

  // ------------------------------------------------ DataChannel control messages
  static String start(int offset) => jsonEncode({'t': 'start', 'offset': offset});
  static String ack(int n) => jsonEncode({'t': 'ack', 'n': n});
  static String done() => jsonEncode({'t': 'done'});
  static String end(int size) => jsonEncode({'t': 'end', 'size': size});

  /// A text message on the DataChannel, or null.
  static Map<String, dynamic>? parseControl(String text) {
    try {
      final v = jsonDecode(text);
      if (v is Map && v['t'] is String) return v.cast<String, dynamic>();
    } catch (_) {}
    return null;
  }

  /// Offset the sender starts from: what the receiver already has, never past the end.
  static int clampOffset(Object? offset, int size) {
    final n = offset is num ? offset.toInt() : 0;
    return n < 0 ? 0 : (n > size ? size : n);
  }

  // ------------------------------------------------ message payload
  /// Payload of the chat message that announces a phone-to-phone file
  /// (website: P2P.send → app.send(chatId, 'doc', …)).
  static Map<String, dynamic> payload({required String caption, required String name, required String mime, required int size, required String id, required String sec}) => {
        't': caption,
        'm': {
          'name': name,
          'mime': mime,
          'size': size,
          'p2p': {'id': id, 'sec': sec},
        },
      };

  /// {id, sec} from a message payload, or null.
  static ({String id, String sec})? fromPayload(Map? payload) {
    final p = (payload?['m'] as Map?)?['p2p'];
    if (p is! Map) return null;
    final id = p['id'], sec = p['sec'];
    if (id is! String || id.isEmpty) return null;
    return (id: id, sec: sec is String ? sec : '');
  }

  /// 16 random bytes, base64 (website: toB64(crypto.getRandomValues(new Uint8Array(16)))).
  static String newSecret([Random? rnd]) {
    final r = rnd ?? Random.secure();
    return base64.encode(List<int>.generate(16, (_) => r.nextInt(256)));
  }

  /// Byte ranges of the next [chunk]-sized pieces from [from] (exclusive [size]).
  static Iterable<(int, int)> pieces(int from, int size, {int chunk = P2pProto.chunk}) sync* {
    for (var o = from; o < size; o += chunk) {
      yield (o, min(size, o + chunk));
    }
  }

  /// May the sender put more bytes on the wire?
  static bool canSend({required int sent, required int acked, required int size, required int buffered}) =>
      sent < size && buffered < high && sent - acked < window;
}

/// One transfer, saved on the phone (same fields as the website's
/// localStorage `hush.p2p.<uid>` records, plus `path` for the file here).
class P2pRecord {
  P2pRecord({
    required this.id,
    required this.role,
    required this.chatId,
    required this.peer,
    required this.name,
    required this.size,
    required this.mime,
    required this.sec,
    this.msgId,
    this.status = 'waiting',
    this.done = 0,
    this.path,
    this.paused = false,
    this.pausedBy,
    this.note,
    DateTime? at,
  }) : at = at ?? DateTime.now();

  final String id;

  /// 'send' | 'recv'
  final String role;
  final String chatId;
  final String? peer;
  final String name;
  final int size;
  final String mime;
  final String sec;
  String? msgId;

  /// waiting | connecting | active | needfile | done | canceled | error
  String status;
  int done;

  /// Sender: the file being sent. Receiver: where it is written.
  String? path;
  bool paused;
  String? pausedBy;
  String? note;
  DateTime at;

  /// Not persisted: last time a 'req' went out.
  DateTime? reqAt;

  bool get sending => role == 'send';
  bool get finished => status == 'done' || status == 'canceled' || status == 'error';
  double get fraction => size <= 0 ? 0 : (done / size).clamp(0, 1).toDouble();

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role,
        'chatId': chatId,
        'peer': peer,
        'name': name,
        'size': size,
        'mime': mime,
        'sec': sec,
        'msgId': msgId,
        'status': status,
        'done': done,
        'path': path,
        'paused': paused,
        'pausedBy': pausedBy,
        'note': note,
        'at': at.millisecondsSinceEpoch,
      };

  /// After a restart a live transfer is waiting again.
  factory P2pRecord.fromJson(Map<String, dynamic> j) {
    final r = P2pRecord(
      id: j['id'] as String,
      role: j['role'] as String,
      chatId: j['chatId'] as String,
      peer: j['peer'] as String?,
      name: (j['name'] as String?) ?? 'file',
      size: (j['size'] as num?)?.toInt() ?? 0,
      mime: (j['mime'] as String?) ?? 'application/octet-stream',
      sec: (j['sec'] as String?) ?? '',
      msgId: j['msgId'] as String?,
      status: (j['status'] as String?) ?? 'waiting',
      done: (j['done'] as num?)?.toInt() ?? 0,
      path: j['path'] as String?,
      paused: j['paused'] == true,
      pausedBy: j['pausedBy'] as String?,
      note: j['note'] as String?,
      at: DateTime.fromMillisecondsSinceEpoch((j['at'] as num?)?.toInt() ?? 0),
    );
    if (r.status == 'connecting' || r.status == 'active') r.status = 'waiting';
    return r;
  }
}
