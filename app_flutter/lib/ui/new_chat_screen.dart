import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/models.dart';
import '../data/privacy.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import 'hidden_chats.dart';
import 'pick_chats_screen.dart';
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

  Future<void> _start(Map<String, dynamic> u, {bool force = false}) async {
    if (_busy && !force) return;
    setState(() => _busy = true);
    final app = context.read<VayroApp>();
    try {
      app.profiles[u['id'] as String] = app.profiles[u['id']]?.merge(u) ?? Profile(u);
      // Private accounts: ask first ("Request sent"); public ones open at once.
      final reach = await app.requestContact(u['id'] as String);
      if (reach != ReachResult.accepted) {
        if (mounted) toast(context, reach == ReachResult.blocked ? t('You can’t message this person') : t('Request sent'));
        if (mounted) setState(() {});
        return;
      }
      final cid = await app.startDirectChat(u['id'] as String);
      final chat = cid == null ? null : app.chats[cid];
      if (!mounted) return;
      if (chat == null) {
        toast(context, t('Could not open the chat'));
        return;
      }
      await openChat(context, chat, replace: true);
    } catch (e) {
      if (mounted) toast(context, e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Send request" on a private account (1.0.19); the row then says
  /// "Requested" until they answer.
  Future<void> _request(Map<String, dynamic> u) async {
    if (_busy) return;
    setState(() => _busy = true);
    final app = context.read<VayroApp>();
    try {
      app.profiles[u['id'] as String] = app.profiles[u['id']]?.merge(u) ?? Profile(u);
      final reach = await app.requestContact(u['id'] as String);
      if (!mounted) return;
      if (reach == ReachResult.accepted) {
        await _start(u, force: true);
        return;
      }
      toast(context, reach == ReachResult.blocked ? t('You can’t message this person') : t('Request sent'));
    } catch (e) {
      if (mounted) toast(context, Privacy.friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    return Scaffold(
      appBar: AppBar(title: Text(t('New chat'))),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            autofocus: true,
            autocorrect: false,
            onChanged: _changed,
            decoration: InputDecoration(hintText: t('Username or exact email'), prefixIcon: const Icon(Icons.search_rounded)),
          ),
        ),
        ListTile(
          leading: const CircleAvatar(radius: 21, child: Icon(Icons.group_add_outlined)),
          title: Text(t('New group'), style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(t('With people you already chat with')),
          onTap: () => Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const NewGroupScreen())),
        ),
        if (_busy) const LinearProgressIndicator(),
        Expanded(
          child: _q.length < 3
              ? Padding(padding: const EdgeInsets.all(24), child: Text(t('Type at least 3 letters of a username, or a full email address.'), style: TextStyle(color: vc.muted)))
              : _error != null
                  ? Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: TextStyle(color: vc.danger)))
                  : _results.isEmpty
                      ? Padding(padding: const EdgeInsets.all(24), child: Text(t('Nobody found. Ask them to join and set a username.'), style: TextStyle(color: vc.muted)))
                      : ListView.builder(
                          itemCount: _results.length,
                          itemBuilder: (_, i) {
                            final u = _results[i];
                            final p = app.profiles[u['id']]?.merge(u) ?? Profile(u);
                            final hidden = app.detailsHidden(p);
                            final action = app.me == null
                                ? SearchAction.chat
                                : Privacy.searchAction(me: app.uid, p: p, supported: app.privacyReady, directChat: app.hasDirectChatWith(p.id), requests: app.contactRequests);
                            return ListTile(
                              leading: Avatar(name: p.name, url: app.avatarUrl(p), id: p.id, size: 42),
                              title: Text(p.name),
                              subtitle: Text('@${p.username ?? ''}${(p.about ?? '').isNotEmpty && !hidden ? ' · ${p.about}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                              trailing: switch (action) {
                                SearchAction.request => FilledButton(style: compactFilledStyle(), onPressed: _busy ? null : () => _request(u), child: Text(t('Send request'))),
                                SearchAction.requested => FilledButton(style: compactFilledStyle(), onPressed: null, child: Text(t('Requested'))),
                                SearchAction.chat => IconButton(tooltip: t('Message'), icon: Icon(Icons.chat_bubble_outline_rounded, color: vc.accent), onPressed: () => _start(u)),
                              },
                              onTap: () {
                                switch (action) {
                                  case SearchAction.request:
                                    _request(u);
                                  case SearchAction.requested:
                                    toast(context, t('Request sent'));
                                  case SearchAction.chat:
                                    _start(u);
                                }
                              },
                            );
                          },
                        ),
        ),
      ]),
    );
  }
}
