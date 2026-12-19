import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../data/chat_controller.dart';
import '../data/models.dart';
import '../data/vayro_app.dart';
import '../util/format.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/message_bubble.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.chat});
  final ChatSummary chat;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final ChatController _c;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _c = ChatController(context.read<VayroApp>(), widget.chat)..open();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _c.loadOlder();
    });
    _input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _c.dispose();
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send() {
    final t = _input.text;
    if (t.trim().isEmpty) return;
    _input.clear();
    HapticFeedback.lightImpact();
    _c.sendText(t);
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  Future<void> _attach() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Photos'), onTap: () => Navigator.pop(c, 'photos')),
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Camera'), onTap: () => Navigator.pop(c, 'camera')),
          ListTile(leading: const Icon(Icons.videocam_outlined), title: const Text('Video'), onTap: () => Navigator.pop(c, 'video')),
          ListTile(leading: const Icon(Icons.insert_drive_file_outlined), title: const Text('Document'), onTap: () => Navigator.pop(c, 'doc')),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    final caption = _input.text.trim();
    final files = <(String, Future<int?> Function(), Future<Uint8List> Function())>[];
    final picker = ImagePicker();
    try {
      switch (choice) {
        case 'photos':
          for (final x in await picker.pickMultiImage(maxWidth: 1600, maxHeight: 1600, imageQuality: 82)) {
            files.add((x.name, () async => x.length(), x.readAsBytes));
          }
        case 'camera':
          final x = await picker.pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 82);
          if (x != null) files.add((x.name, () async => x.length(), x.readAsBytes));
        case 'video':
          final x = await picker.pickVideo(source: ImageSource.gallery);
          if (x != null) files.add((x.name, () async => x.length(), x.readAsBytes));
        case 'doc':
          for (final f in await FilePicker.pickFiles()) {
            files.add((f.name, f.length, f.readAsBytes));
          }
      }
    } catch (e) {
      if (mounted) toast(context, 'Could not open the file: $e');
      return;
    }
    if (files.isEmpty) return;
    final big = <String>[];
    var first = true;
    for (final (name, length, read) in files) {
      final size = await length();
      if (size != null && size > VayroConfig.maxUploadBytes) {
        big.add('$name (${fmtSize(size)})');
        continue;
      }
      try {
        final bytes = await read();
        if (first && caption.isNotEmpty) _input.clear();
        await _c.sendFile(name: name, bytes: bytes, caption: first ? caption : '');
        first = false;
      } on FileTooBig {
        big.add(name);
      } catch (e) {
        if (mounted) toast(context, 'Could not send $name');
      }
    }
    if (big.isNotEmpty && mounted) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('File too big for the app'),
          content: Text('${big.join(', ')}\n\nFiles over ${VayroConfig.maxUploadMb} MB go directly phone-to-phone. That isn’t in the app yet — send big files from the Vayro website for now.'),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );
    }
  }

  Future<void> _menu(ChatMessage m) async {
    final hasText = ((m.payload?['t'] as String?) ?? '').isNotEmpty;
    final act = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (!m.deleted && m.err == null && !m.pending)
            ListTile(leading: const Icon(Icons.reply_rounded), title: const Text('Reply'), onTap: () => Navigator.pop(c, 'reply')),
          if (hasText) ListTile(leading: const Icon(Icons.copy_rounded), title: const Text('Copy'), onTap: () => Navigator.pop(c, 'copy')),
          if (m.failed) ListTile(leading: const Icon(Icons.refresh_rounded), title: const Text('Retry'), onTap: () => Navigator.pop(c, 'retry')),
        ]),
      ),
    );
    if (!mounted) return;
    switch (act) {
      case 'reply':
        setState(() => _c.replyTo = m);
        _focus.requestFocus();
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.payload?['t'] as String? ?? ''));
        if (mounted) toast(context, 'Copied');
      case 'retry':
        await _c.retry(m);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    return ChangeNotifierProvider.value(
      value: _c,
      child: Consumer<ChatController>(builder: (context, c, _) {
        final app = c.app;
        final peer = c.chat.isGroup ? null : app.profiles[c.chat.peerId];
        final items = _buildItems(c.msgs);
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 0,
            title: Row(children: [
              Avatar(name: c.title, url: app.avatarUrl(peer), id: c.chat.isGroup ? c.chat.id : c.chat.peerId, size: 38, group: c.chat.isGroup),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  if (c.statusLine().isNotEmpty)
                    Text(c.statusLine(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.peerOnline || c.typingUsers.isNotEmpty ? null : vc.muted)),
                ]),
              ),
            ]),
          ),
          body: SafeArea(
            top: false,
            child: Column(children: [
              Expanded(
                child: c.loading
                    ? const Center(child: CircularProgressIndicator())
                    : c.loadError != null && c.msgs.isEmpty
                        ? Center(child: Text(c.loadError!, style: TextStyle(color: vc.muted)))
                        : ListView.builder(
                            controller: _scroll,
                            reverse: true,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            itemCount: items.length + (c.loadingOlder ? 1 : 0),
                            itemBuilder: (_, i) {
                              if (i >= items.length) return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
                              final it = items[items.length - 1 - i];
                              if (it is DateTime) return _DaySep(day: it);
                              final (m, start) = it as (ChatMessage, bool);
                              return MessageBubble(
                                key: ValueKey(m.id),
                                m: m,
                                mine: m.senderId == app.uid,
                                groupStart: start,
                                showSender: c.chat.isGroup && m.senderId != app.uid && start,
                                memberCount: c.chat.memberCount,
                                onLongPress: () => _menu(m),
                              );
                            },
                          ),
              ),
              if (c.replyTo != null) _replyBar(c),
              _composer(c),
            ]),
          ),
        );
      }),
    );
  }

  /// Messages with day separators; a "group start" begins a new sender run.
  List<Object> _buildItems(List<ChatMessage> msgs) {
    final out = <Object>[];
    ChatMessage? prev;
    for (final m in msgs) {
      final d = m.createdAt;
      if (prev == null || prev.createdAt.day != d.day || prev.createdAt.month != d.month || prev.createdAt.year != d.year) {
        out.add(DateTime(d.year, d.month, d.day));
        prev = null;
      }
      final start = prev == null || prev.senderId != m.senderId || d.difference(prev.createdAt).inMinutes > 5;
      out.add((m, start));
      prev = m;
    }
    return out;
  }

  Widget _replyBar(ChatController c) {
    final r = c.replyTo!;
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        const Icon(Icons.reply_rounded, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.senderId == c.app.uid ? 'You' : c.app.nameOf(r.senderId), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            Text(c.app.snippet(r), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.vc.muted, fontSize: 13)),
          ]),
        ),
        IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => c.replyTo = null)),
      ]),
    );
  }

  Widget _composer(ChatController c) {
    final has = _input.text.trim().isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        IconButton(tooltip: 'Attach', icon: const Icon(Icons.add_rounded), onPressed: _attach),
        Expanded(
          child: TextField(
            controller: _input,
            focusNode: _focus,
            minLines: 1,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => c.userTyped(),
            decoration: InputDecoration(
              hintText: 'Message',
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
            ),
          ),
        ),
        const SizedBox(width: 6),
        IconButton.filled(
          tooltip: 'Send',
          onPressed: has ? _send : null,
          icon: const Icon(Icons.send_rounded),
        ),
      ]),
    );
  }
}

class _DaySep extends StatelessWidget {
  const _DaySep({required this.day});
  final DateTime day;
  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
          child: Text(fmtDay(day), style: TextStyle(fontSize: 12, color: context.vc.muted)),
        ),
      );
}
