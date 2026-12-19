import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/models.dart';
import '../data/vayro_app.dart';
import 'chat_screen.dart';
import 'theme.dart';
import 'widgets/common.dart';

/// Find people by username or exact email (find_users) and start a 1:1 chat.
class NewChatScreen extends StatefulWidget {
  const NewChatScreen({super.key});
  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends State<NewChatScreen> {
  Timer? _debounce;
  List<Map<String, dynamic>> _results = [];
  String _q = '';
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _changed(String v) {
    _q = v.trim();
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _run);
    setState(() {});
  }

  Future<void> _run() async {
    if (_q.length < 3) {
      setState(() => _results = []);
      return;
    }
    try {
      final r = await context.read<VayroApp>().findUsers(_q);
      if (mounted) {
        setState(() {
          _results = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  Future<void> _start(Map<String, dynamic> u) async {
    if (_busy) return;
    setState(() => _busy = true);
    final app = context.read<VayroApp>();
    try {
      app.profiles[u['id'] as String] = app.profiles[u['id']]?.merge(u) ?? Profile(u);
      final cid = await app.startDirectChat(u['id'] as String);
      final chat = cid == null ? null : app.chats[cid];
      if (!mounted) return;
      if (chat == null) {
        toast(context, 'Could not open the chat');
        return;
      }
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(chat: chat)));
    } catch (e) {
      if (mounted) toast(context, e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<VayroApp>();
    final vc = context.vc;
    return Scaffold(
      appBar: AppBar(title: const Text('New chat')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            autofocus: true,
            autocorrect: false,
            onChanged: _changed,
            decoration: const InputDecoration(hintText: 'Username or exact email', prefixIcon: Icon(Icons.search_rounded)),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        Expanded(
          child: _q.length < 3
              ? Padding(padding: const EdgeInsets.all(24), child: Text('Type at least 3 letters of a username, or a full email address.', style: TextStyle(color: vc.muted)))
              : _error != null
                  ? Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: TextStyle(color: vc.danger)))
                  : _results.isEmpty
                      ? Padding(padding: const EdgeInsets.all(24), child: Text('Nobody found. Ask them to join and set a username.', style: TextStyle(color: vc.muted)))
                      : ListView.builder(
                          itemCount: _results.length,
                          itemBuilder: (_, i) {
                            final u = _results[i];
                            final p = Profile(u);
                            return ListTile(
                              leading: Avatar(name: p.name, url: app.avatarUrl(p), id: p.id, size: 42),
                              title: Text(p.name),
                              subtitle: Text('@${p.username ?? ''}${(p.about ?? '').isNotEmpty ? ' · ${p.about}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                              onTap: () => _start(u),
                            );
                          },
                        ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text('New groups can be made on the website for now; they show up here.', style: TextStyle(color: vc.muted, fontSize: 12)),
        ),
      ]),
    );
  }
}
