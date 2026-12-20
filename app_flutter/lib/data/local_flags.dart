// Per-message flags kept only on this phone, like the website's IndexedDB
// "flags" store: starred messages and messages deleted for me.
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class MsgFlag {
  MsgFlag(this.id, this.chatId, {this.star = false, this.hidden = false, this.snippet, this.at, this.sender});
  final String id;
  final String chatId;
  bool star;
  bool hidden;
  String? snippet;
  String? at;
  String? sender;

  Map<String, dynamic> toJson() => {
        'id': id,
        'chat': chatId,
        if (star) 'star': true,
        if (hidden) 'hidden': true,
        'snippet': ?snippet,
        'at': ?at,
        'sender': ?sender,
      };

  static MsgFlag fromJson(Map j) => MsgFlag(j['id'] as String, j['chat'] as String,
      star: j['star'] == true, hidden: j['hidden'] == true, snippet: j['snippet'] as String?, at: j['at'] as String?, sender: j['sender'] as String?);
}

class LocalFlags {
  LocalFlags(this.uid);
  final String uid;
  final Map<String, MsgFlag> _m = {};
  bool _loaded = false;

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/flags-$uid.json');
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (await f.exists()) {
        for (final j in (jsonDecode(await f.readAsString()) as List)) {
          final fl = MsgFlag.fromJson(j as Map);
          _m[fl.id] = fl;
        }
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode([for (final v in _m.values) v.toJson()]));
    } catch (_) {}
  }

  MsgFlag? get(String id) => _m[id];
  bool starred(String id) => _m[id]?.star == true;
  bool hiddenForMe(String id) => _m[id]?.hidden == true;

  List<MsgFlag> get starredAll => _m.values.where((f) => f.star).toList()..sort((a, b) => (b.at ?? '').compareTo(a.at ?? ''));

  Future<MsgFlag> set(String id, String chatId, {bool? star, bool? hidden, String? snippet, String? at, String? sender}) async {
    final f = _m[id] ?? MsgFlag(id, chatId);
    if (star != null) f.star = star;
    if (hidden != null) f.hidden = hidden;
    f.snippet = snippet ?? f.snippet;
    f.at = at ?? f.at;
    f.sender = sender ?? f.sender;
    if (!f.star && !f.hidden) {
      _m.remove(id);
    } else {
      _m[id] = f;
    }
    await _save();
    return f;
  }
}
