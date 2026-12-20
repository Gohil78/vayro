// Forward to… (pick chats) and New group (pick people), ports of
// App.forward() and App.newGroup() on the website.
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/models.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import 'hidden_chats.dart';
import 'theme.dart';
import 'widgets/common.dart';

/// Forward one message to one or more chats.
class ForwardScreen extends StatefulWidget {
  const ForwardScreen({super.key, required this.m});
  final ChatMessage m;
  @override
  State<ForwardScreen> createState() => _ForwardScreenState();
}

class _ForwardScreenState extends State<ForwardScreen> {
  final Set<String> _picked = {};
  bool _busy = false;

  Future<void> _go() async {
    if (_picked.isEmpty || _busy) return;
    setState(() => _busy = true);
    final app = context.read<VayroApp>();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final n = await app.forward(widget.m, _picked.toList());
      messenger.showSnackBar(SnackBar(content: Text(t('Forwarded to {n} chat(s)', {'n': n}))));
      nav.pop();
    } catch (e) {
      if (mounted) {
        toast(context, e.toString().replaceFirst('Exception: ', ''));
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final list = app.visibleChats();
    return Scaffold(
      appBar: AppBar(title: Text(t('Forward to…'))),
      floatingActionButton: _picked.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _busy ? null : _go,
              icon: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded),
              label: Text('${t('Forward')} (${_picked.length})'),
            ),
      body: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
        for (final c in list)
          CheckboxListTile(
            value: _picked.contains(c.id),
            onChanged: (v) => setState(() => v == true ? _picked.add(c.id) : _picked.remove(c.id)),
            secondary: Avatar(name: app.chatName(c), url: c.isGroup ? null : app.avatarUrl(app.profiles[c.peerId]), id: c.isGroup ? c.id : c.peerId, group: c.isGroup, size: 40),
            title: Text(app.chatName(c), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ]),
    );
  }
}

/// New group with people you already chat with (create_group RPC).
class NewGroupScreen extends StatefulWidget {
  const NewGroupScreen({super.key});
  @override
  State<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends State<NewGroupScreen> {
  final _title = TextEditingController();
  final Set<String> _picked = {};
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final title = _title.text.trim();
    if (title.isEmpty) return toast(context, t('Give the group a name'));
    if (_picked.isEmpty) return toast(context, t('Pick at least one person'));
    setState(() => _busy = true);
    final app = context.read<VayroApp>();
    try {
      final cid = await app.createGroup(title, _picked.toList());
      final c = app.chats[cid];
      if (!mounted) return;
      if (c == null) {
        Navigator.of(context).pop();
        return;
      }
      await openChat(context, c, replace: true);
    } catch (e) {
      if (mounted) {
        toast(context, e is Exception ? e.toString().replaceFirst('Exception: ', '') : '$e');
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final contacts = app.contacts().toSet().toList()..sort((a, b) => app.nameOf(a).toLowerCase().compareTo(app.nameOf(b).toLowerCase()));
    return Scaffold(
      appBar: AppBar(title: Text(t('New group'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _create,
        icon: _busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_rounded),
        label: Text(t('Create group')),
      ),
      body: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(controller: _title, maxLength: 60, textCapitalization: TextCapitalization.sentences, decoration: InputDecoration(hintText: t('Group name'))),
        ),
        if (contacts.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(t('Start a 1:1 chat first — groups can include people you already chat with.'), style: TextStyle(color: context.vc.muted)),
          ),
        for (final uid in contacts)
          CheckboxListTile(
            value: _picked.contains(uid),
            onChanged: (v) => setState(() => v == true ? _picked.add(uid) : _picked.remove(uid)),
            secondary: Avatar(name: app.nameOf(uid), url: app.avatarUrl(app.profiles[uid]), id: uid, size: 40),
            title: Text(app.nameOf(uid)),
            subtitle: app.profiles[uid]?.username == null ? null : Text('@${app.profiles[uid]!.username}'),
          ),
      ]),
    );
  }
}
