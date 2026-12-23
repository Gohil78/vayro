// Messages written while the phone has no network (WhatsApp clock icon).
// They wait here, survive an app restart (saved in the offline cache), and
// are sent oldest first as soon as the network is back. A real failure (the
// server refused it) is not queued: it becomes "failed" with Resend.
import 'models.dart';

class OutboxEntry {
  OutboxEntry(this.chatId, this.m, {this.file});

  final String chatId;
  final ChatMessage m;

  /// Decrypted file on this phone for photo / video / audio / document / voice.
  String? file;

  String get id => m.id;
  String get at => (m.row['created_at'] as String?) ?? '';

  Map<String, dynamic> toJson() => {
        'chat': chatId,
        'r': {for (final e in m.row.entries) if (!e.key.startsWith('_')) e.key: e.value},
        if (m.payload != null) 'p': m.payload,
        'f': ?file,
      };

  static OutboxEntry? fromJson(Object? j) {
    if (j is! Map || j['chat'] is! String || j['r'] is! Map) return null;
    final row = (j['r'] as Map).cast<String, dynamic>();
    if (row['id'] is! String) return null;
    final m = ChatMessage(row, payload: (j['p'] as Map?)?.cast<String, dynamic>(), pending: true);
    if (j['f'] is String) m.localPath = j['f'] as String;
    return OutboxEntry(j['chat'] as String, m, file: j['f'] as String?);
  }
}

class Outbox {
  final List<OutboxEntry> _items = [];

  List<OutboxEntry> get items => List.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;
  int get length => _items.length;

  bool has(String id) => _items.any((e) => e.id == id);
  OutboxEntry? byId(String id) => _items.where((e) => e.id == id).firstOrNull;

  /// Queue (or re-queue) a message; keeps time order, one entry per id.
  void add(OutboxEntry e) {
    _items.removeWhere((x) => x.id == e.id);
    _items.add(e);
    _items.sort((a, b) => a.at.compareTo(b.at));
  }

  OutboxEntry? remove(String id) {
    final i = _items.indexWhere((e) => e.id == id);
    return i < 0 ? null : _items.removeAt(i);
  }

  List<OutboxEntry> forChat(String chatId) => _items.where((e) => e.chatId == chatId).toList();

  void clear() => _items.clear();

  List<Map<String, dynamic>> toJson() => [for (final e in _items) e.toJson()];

  void load(Object? json) {
    _items.clear();
    if (json is! List) return;
    for (final j in json) {
      final e = OutboxEntry.fromJson(j);
      if (e != null) add(e);
    }
  }
}
