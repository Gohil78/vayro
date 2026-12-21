// Search messages in one chat (website ChatView.openSearch): runs on the
// phone over the decrypted newest ~1500 messages. Picking a result returns
// its message id so the chat can scroll to it.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/chat_controller.dart';
import '../i18n/i18n.dart';
import '../util/format.dart';
import 'theme.dart';

class ChatSearchScreen extends StatefulWidget {
  const ChatSearchScreen({super.key, required this.controller});
  final ChatController controller;
  @override
  State<ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends State<ChatSearchScreen> {
  final _q = TextEditingController();
  Timer? _debounce;
  bool _busy = false;
  List<(Map<String, dynamic>, String)> _found = const [];
  String _ran = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _changed(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _run(v));
  }

  Future<void> _run(String v) async {
    final q = v.trim();
    if (q.length < 2) {
      setState(() {
        _found = const [];
        _ran = '';
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await widget.controller.searchMessages(q);
      if (!mounted || _q.text.trim() != q) return;
      setState(() {
        _found = r;
        _ran = q;
      });
    } catch (_) {
      if (mounted) setState(() => _found = const []);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final app = widget.controller.app;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _q,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _changed,
          onSubmitted: _run,
          decoration: InputDecoration(hintText: t('Search messages'), isDense: true, prefixIcon: const Icon(Icons.search_rounded)),
        ),
        actions: const [SizedBox(width: 12)],
      ),
      body: _busy && _found.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : _found.isEmpty
              ? Center(child: Text(_ran.isEmpty ? '' : t('No messages found'), style: TextStyle(color: vc.muted)))
              : ListView.separated(
                  itemCount: _found.length,
                  separatorBuilder: (_, _) => const Divider(indent: 16),
                  itemBuilder: (_, i) {
                    final (row, text) = _found[i];
                    final sender = row['sender_id'] as String?;
                    final at = parseTs(row['created_at']);
                    return ListTile(
                      title: Text(sender == app.uid ? t('You') : app.nameOf(sender), style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: at == null ? null : Text(fmtDay(at), style: TextStyle(color: vc.muted, fontSize: 12)),
                      onTap: () => Navigator.of(context).pop(row['id'] as String),
                    );
                  },
                ),
    );
  }
}
