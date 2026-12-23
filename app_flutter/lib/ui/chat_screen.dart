import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../calls/call_screen.dart';
import '../config.dart';
import '../data/chat_controller.dart';
import '../data/group_rules.dart';
import '../data/models.dart';
import '../data/p2p.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import '../util/format.dart';
import 'chat_actions.dart';
import 'chat_search.dart';
import 'pick_chats_screen.dart';
import 'profile_screen.dart';
import 'settings_screen.dart';
import 'status_screens.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/emoji_data.dart';
import 'widgets/message_bubble.dart';
import 'widgets/swipe_reply.dart';
import 'widgets/voice.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.chat, this.sendOnOpen});
  final ChatSummary chat;

  /// A photo taken with the Chats camera button: sent once the chat is open.
  final (String, Uint8List)? sendOnOpen;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

enum _M { reply, copy, edit, forward, star, info, delMe, delAll, retry }

class _ChatScreenState extends State<ChatScreen> {
  late final ChatController _c;
  late final VayroApp _app;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  bool _recording = false;
  bool _closing = false;
  bool _showJump = false;

  /// Height of the floating composer (the message list keeps room for it).
  double _composerH = 64;

  /// Message briefly highlighted after a jump (search, quoted reply).
  String? _flash;
  final Map<String, GlobalKey> _keys = {};
  GlobalKey _keyFor(String id) => _keys.putIfAbsent(id, () => GlobalKey());

  @override
  void initState() {
    super.initState();
    _app = context.read<VayroApp>();
    _c = ChatController(_app, widget.chat)..open();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _c.loadOlder();
      final jump = _scroll.position.pixels > 600;
      if (jump != _showJump) setState(() => _showJump = jump);
    });
    _input.addListener(() => setState(() {}));
    _focus.addListener(() {
      if (!_focus.hasFocus) _c.clearMyDraft();
    });
    _app.addListener(_appChanged);
    final f = widget.sendOnOpen;
    if (f != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await _c.sendFile(name: f.$1, bytes: f.$2);
        } catch (_) {
          if (mounted) toast(context, t('Could not send {name}', {'name': f.$1}));
        }
      });
    }
  }

  /// A hidden chat closes when hidden chats lock again (app went to background).
  void _appChanged() {
    if (_closing || !mounted) return;
    if (_app.needsUnlock(widget.chat.id)) {
      _closing = true;
      Navigator.of(context).maybePop();
    } else {
      setState(() {}); // blocked state, names
    }
  }

  @override
  void dispose() {
    _app.removeListener(_appChanged);
    _c.dispose();
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final tx = _input.text;
    if (_c.editing != null) {
      _input.clear();
      final err = await _c.submitEdit(tx);
      if (err != null && mounted) toast(context, err);
      return;
    }
    if (tx.trim().isEmpty) return;
    _input.clear();
    HapticFeedback.lightImpact();
    _c.sendText(tx);
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  Future<void> _attach([String? preset]) async {
    final choice = preset ?? await actionSheet<String>(context, [
      SheetAction('photos', Icons.photo_library_outlined, t('Photos')),
      SheetAction('camera', Icons.photo_camera_outlined, t('Camera')),
      SheetAction('video', Icons.videocam_outlined, t('Video')),
      SheetAction('doc', Icons.insert_drive_file_outlined, t('Document')),
    ]);
    if (choice == null || !mounted) return;
    final caption = _input.text.trim();
    // (name, size, bytes, a real file path for phone-to-phone sending)
    final files = <(String, Future<int?> Function(), Future<Uint8List> Function(), Future<String> Function())>[];
    final picker = ImagePicker();
    try {
      switch (choice) {
        case 'photos':
          for (final x in await picker.pickMultiImage(maxWidth: 1600, maxHeight: 1600, imageQuality: 82)) {
            files.add((x.name, () async => x.length(), x.readAsBytes, () async => x.path));
          }
        case 'camera':
          final x = await picker.pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 82);
          if (x != null) files.add((x.name, () async => x.length(), x.readAsBytes, () async => x.path));
        case 'video':
        case 'doc':
          // No copy into the cache: a big video / file is read straight from
          // where it is (content://), in blocks, when it is sent.
          for (final f in await pickFilesNoCopy(type: choice == 'video' ? FileType.video : FileType.any)) {
            files.add((f.name, () async => f.size, f.readAll, () async => f.source));
          }
      }
    } catch (e) {
      if (mounted) toast(context, '${t('Could not open the file')}: $e');
      return;
    }
    if (files.isEmpty) return;
    final big = <String>[];
    var first = true;
    for (final (name, length, read, path) in files) {
      final size = await length();
      if (size != null && size > VayroConfig.maxUploadBytes) {
        if (widget.chat.isGroup || widget.chat.peerId == null) {
          big.add('$name (${fmtSize(size)})');
          continue;
        }
        try {
          if (first && caption.isNotEmpty) _input.clear();
          await _c.sendBig(name: name, path: await path(), size: size, caption: first ? caption : '');
          first = false;
          if (mounted) toast(context, t('Big file: it goes directly phone-to-phone while both of you are online.'));
        } catch (e) {
          if (mounted) toast(context, t('Could not send {name}', {'name': name}));
        }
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
        if (mounted) toast(context, t('Could not send {name}', {'name': name}));
      }
    }
    if (big.isNotEmpty && mounted) {
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(t('File too big')),
          content: Text('${big.join(', ')}\n\n${t('Files over {n} MB go directly phone-to-phone, in one-to-one chats only.', {'n': VayroConfig.maxUploadMb})}'),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(t('OK')))],
        ),
      );
    }
  }

  /// Scroll to a message (loads older pages until it is there), then flash it.
  Future<void> _jumpTo(String? id) async {
    if (id == null) return;
    for (var i = 0; i < 80 && _c.byId(id) == null && _c.hasMore && mounted; i++) {
      if (_c.loadingOlder) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        continue;
      }
      await _c.loadOlder();
    }
    if (!mounted) return;
    if (_c.byId(id) == null) {
      toast(context, t('No messages found'));
      return;
    }
    setState(() => _flash = id);
    for (var i = 0; i < 80 && mounted; i++) {
      await WidgetsBinding.instance.endOfFrame;
      final ctx = _keys[id]?.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(ctx, alignment: .5, duration: const Duration(milliseconds: 250));
        break;
      }
      if (!_scroll.hasClients) break;
      final pos = _scroll.position;
      _scroll.jumpTo(math.min(pos.pixels + 500, pos.maxScrollExtent));
    }
    Timer(const Duration(milliseconds: 1600), () {
      if (mounted && _flash == id) setState(() => _flash = null);
    });
  }

  Future<void> _search() async {
    final id = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => ChatSearchScreen(controller: _c)));
    if (id != null && mounted) await _jumpTo(id);
  }

  Future<void> _emoji() async {
    final e = await _pickEmoji();
    if (e == null || !mounted) return;
    final v = _input.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final text = v.text.replaceRange(sel.start, sel.end, e);
    _input.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: sel.start + e.length));
    _c.draftChanged(text);
    HapticFeedback.selectionClick();
  }

  /// Reply to [m] (menu "Reply" or a swipe right on the bubble).
  void _startReply(ChatMessage m) {
    _c.replyTo = m;
    _c.editing = null;
    setState(() {});
    _focus.requestFocus();
  }

  static bool _canReply(ChatMessage m) => !(m.deleted || m.row['deleted_at'] != null || m.err != null || m.pending || m.failed);

  // ------------------------------------------------------------ message menu
  Future<void> _menu(ChatMessage m) async {
    HapticFeedback.mediumImpact();
    final mine = m.senderId == _app.uid;
    final dead = m.deleted || m.row['deleted_at'] != null || m.err != null;
    final hasText = ((m.payload?['t'] as String?) ?? '').isNotEmpty;
    final star = _c.starred(m);
    final items = m.failed
        ? [SheetAction(_M.retry, Icons.refresh_rounded, t('Resend')), SheetAction(_M.delMe, Icons.delete_outline_rounded, t('Delete'), danger: true)]
        : [
            if (!dead && !m.pending) SheetAction(_M.reply, Icons.reply_rounded, t('Reply')),
            if (!dead && hasText) SheetAction(_M.copy, Icons.copy_rounded, t('Copy')),
            if (_c.canEdit(m)) SheetAction(_M.edit, Icons.edit_outlined, t('Edit')),
            if (!dead && !m.pending) SheetAction(_M.forward, Icons.shortcut_rounded, t('Forward')),
            if (!dead) SheetAction(_M.star, star ? Icons.star_rounded : Icons.star_border_rounded, star ? t('Unstar') : t('Star')),
            if (mine && !m.pending) SheetAction(_M.info, Icons.info_outline_rounded, t('Info')),
            SheetAction(_M.delMe, Icons.delete_outline_rounded, t('Delete for me')),
            if (mine && m.row['deleted_at'] == null && !m.pending) SheetAction(_M.delAll, Icons.delete_forever_outlined, t('Delete for everyone'), danger: true),
          ];
    String? reaction;
    final reactBar = !dead && !m.pending && !m.failed
        ? Builder(
            builder: (sheetCtx) => Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                for (final e in quickReactions)
                  InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: () {
                      reaction = e;
                      Navigator.pop(sheetCtx);
                    },
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: m.reactions[_app.uid] == e ? Theme.of(sheetCtx).colorScheme.surfaceContainerHighest : null,
                        shape: BoxShape.circle,
                      ),
                      child: Text(e, style: const TextStyle(fontSize: 26)),
                    ),
                  ),
                IconButton(
                  tooltip: t('More reactions'),
                  icon: const Icon(Icons.add_reaction_outlined),
                  onPressed: () {
                    reaction = '+';
                    Navigator.pop(sheetCtx);
                  },
                ),
              ]),
            ),
          )
        : null;
    final act = await actionSheet<_M>(context, items, top: reactBar);
    if (!mounted) return;
    if (reaction != null) {
      var e = reaction!;
      if (e == '+') {
        final picked = await _pickEmoji();
        if (picked == null || !mounted) return;
        e = picked;
      }
      HapticFeedback.selectionClick();
      final err = await _c.react(m, e);
      if (err != null && mounted) toast(context, err);
      return;
    }
    switch (act) {
      case null:
        return;
      case _M.reply:
        _startReply(m);
      case _M.copy:
        await Clipboard.setData(ClipboardData(text: m.payload?['t'] as String? ?? ''));
        if (mounted) toast(context, t('Copied'));
      case _M.edit:
        _c.startEdit(m);
        _input.text = (m.payload?['t'] as String?) ?? '';
        _input.selection = TextSelection.collapsed(offset: _input.text.length);
        _focus.requestFocus();
      case _M.forward:
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ForwardScreen(m: m)));
      case _M.star:
        final on = await _c.toggleStar(m);
        if (mounted) toast(context, on ? t('Starred') : t('Unstarred'));
      case _M.info:
        _info(m);
      case _M.delMe:
        await _c.deleteForMe(m);
        if (mounted && !m.failed) toast(context, t('Deleted for you'));
      case _M.delAll:
        final ok = await confirm(context, title: t('Delete for everyone?'), text: t('Everyone in this chat will see “This message was deleted”.'), ok: t('Delete'), danger: true);
        if (!ok) return;
        final err = await _c.unsend(m);
        if (err != null && mounted) toast(context, err);
        HapticFeedback.mediumImpact();
      case _M.retry:
        await _c.retry(m);
    }
  }

  Future<String?> _pickEmoji() => showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (c) => DefaultTabController(
          length: emojiSets.length,
          child: SizedBox(
            height: MediaQuery.sizeOf(c).height * .5,
            child: Column(children: [
              TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [for (final k in emojiSets.keys) Tab(text: t(k))]),
              Expanded(
                child: TabBarView(children: [
                  for (final set in emojiSets.values)
                    GridView.count(
                      crossAxisCount: 8,
                      padding: const EdgeInsets.all(8),
                      children: [
                        for (final e in set)
                          InkWell(onTap: () => Navigator.pop(c, e), child: Center(child: Text(e, style: const TextStyle(fontSize: 26)))),
                      ],
                    ),
                ]),
              ),
            ]),
          ),
        ),
      );

  void _reactionInfo(ChatMessage m) {
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(t('Reactions'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          for (final e in m.reactions.entries)
            ListTile(
              leading: Avatar(name: _app.nameOf(e.key), url: _app.avatarUrl(_app.profiles[e.key]), id: e.key, size: 36),
              title: Text(e.key == _app.uid ? t('You') : _app.nameOf(e.key)),
              subtitle: e.key == _app.uid ? Text(t('Tap to remove')) : null,
              trailing: Text(e.value, style: const TextStyle(fontSize: 24)),
              onTap: e.key == _app.uid
                  ? () {
                      Navigator.pop(c);
                      _c.react(m, e.value);
                    }
                  : null,
            ),
        ]),
      ),
    );
  }

  void _info(ChatMessage m) {
    String full(Object? v) {
      final d = parseTs(v);
      return d == null ? '—' : '${fmtDay(d)}, ${fmtTime(d)}';
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(t('Message info'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
            const SizedBox(height: 8),
            Text(_app.snippet(m), maxLines: 3, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 8),
            Text('${t('Sent')}: ${full(m.row['created_at'])}'),
            if (m.row['edited_at'] != null) Text('${t('Edited')}: ${full(m.row['edited_at'])}'),
            const Divider(height: 24),
            if (m.receipts.isEmpty) Text(t('Not delivered yet.'), style: TextStyle(color: context.vc.muted)),
            for (final r in m.receipts.values) ...[
              Text(_app.nameOf(r['user_id'] as String?), style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('✓✓ ${t('Delivered')}: ${full(r['delivered_at'])}', style: TextStyle(color: context.vc.muted)),
              Text('✓✓ ${t('Read')}: ${full(r['read_at'])}', style: TextStyle(color: context.vc.read)),
              const SizedBox(height: 8),
            ],
          ]),
        ),
      ),
    );
  }

  Future<void> _sendVoice(VoiceNote v) async {
    setState(() => _recording = false);
    try {
      await _c.sendVoice(bytes: v.bytes, dur: v.dur, wave: v.wave);
    } catch (e) {
      if (mounted) toast(context, e.toString());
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
        final items = _buildItems(c.visible);
        final hasDraft = c.draft != null && c.draft!.trim().isNotEmpty;
        final extra = (hasDraft ? 1 : 0);
        return Scaffold(
          backgroundColor: context.vc.chatBg,
          appBar: AppBar(
            backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1F2C34) : Colors.white,
            titleSpacing: 0,
            title: InkWell(
              onTap: () => openProfile(context, c.chat, fromChat: true),
              child: Row(children: [
                if (c.chat.isGroup)
                  Avatar(name: c.title, url: null, id: c.chat.id, size: 38, group: true)
                else
                  // Tap the photo: their status when they have one, else the profile.
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => tapAvatar(context, c.chat.peerId, () => openProfile(context, c.chat, fromChat: true)),
                    child: RingAvatar(userId: c.chat.peerId, name: c.title, url: app.avatarUrl(peer), size: 38),
                  ),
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
            actions: [
              if (!c.chat.isGroup && c.chat.peerId != null && !c.peerBlocked) ...[
                IconButton(tooltip: t('Video call'), icon: const Icon(Icons.videocam_outlined), onPressed: () => startCall(context, c.chat.peerId!, video: true)),
                IconButton(tooltip: t('Voice call'), icon: const Icon(Icons.call_outlined), onPressed: () => startCall(context, c.chat.peerId!, video: false)),
              ],
              PopupMenuButton<String>(
                onSelected: (v) async {
                  switch (v) {
                    case 'info':
                      await openProfile(context, c.chat, fromChat: true);
                    case 'search':
                      await _search();
                    case 'starred':
                      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StarredScreen(chatId: c.chat.id)));
                    case 'safety':
                      await showSafetyNumber(context, c.chat.peerId!);
                    case 'hide':
                      if (app.prefOf(c.chat.id).hidden) {
                        await app.hideChat(c.chat.id, false);
                        if (context.mounted) toast(context, t('Chat is visible again'));
                      } else if (await hideFlow(context, c.chat.id) && context.mounted) {
                        Navigator.of(context).maybePop();
                      }
                    case 'mute':
                      await muteFlow(context, c.chat.id);
                    case 'clear':
                      if (await clearFlow(context, c.chat.id)) {
                        c.msgs.clear();
                        c.changed();
                      }
                    case 'block':
                      await blockFlow(context, c.chat.peerId!);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'info', child: Text(c.chat.isGroup ? t('Group info') : t('View contact'))),
                  PopupMenuItem(value: 'search', child: Text(t('Search'))),
                  PopupMenuItem(value: 'mute', child: Text(app.prefOf(c.chat.id).muted ? t('Unmute') : t('Mute'))),
                  PopupMenuItem(value: 'starred', child: Text(t('Starred messages'))),
                  if (!c.chat.isGroup) PopupMenuItem(value: 'safety', child: Text(t('Encryption & safety number'))),
                  PopupMenuItem(value: 'hide', child: Text(app.prefOf(c.chat.id).hidden ? t('Unhide chat') : t('Hide chat'))),
                  PopupMenuItem(value: 'clear', child: Text(t('Clear chat'))),
                  if (!c.chat.isGroup) PopupMenuItem(value: 'block', child: Text(c.peerBlocked ? t('Unblock') : t('Block'))),
                ],
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Column(children: [
              if (c.notice != null) _noticeBar(c),
              Expanded(
                child: Stack(children: [
                  Positioned.fill(
                    child: c.loading
                        ? const Center(child: CircularProgressIndicator())
                        : c.loadError != null && c.msgs.isEmpty
                            ? Center(child: Text(t('Could not load messages.'), style: TextStyle(color: vc.muted)))
                            : ListView.builder(
                                controller: _scroll,
                                reverse: true,
                                padding: EdgeInsets.fromLTRB(8, 8, 8, 8 + _composerH),
                                itemCount: items.length + extra + (c.loadingOlder ? 1 : 0) + (c.hasMore ? 0 : 1),
                                itemBuilder: (_, i) {
                                  if (hasDraft && i == 0) return _DraftBubble(text: c.draft!);
                                  final j = i - extra;
                                  if (j >= items.length) {
                                    if (c.loadingOlder) return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
                                    return const _E2ePill();
                                  }
                                  final it = items[items.length - 1 - j];
                                  if (it is DateTime) return _DaySep(day: it);
                                  final (m, start) = it as (ChatMessage, bool);
                                  final sys = m.deleted || m.row['deleted_at'] != null ? null : GroupSys.of(m.payload);
                                  if (sys != null) {
                                    final line = GroupSys.line(sys, m.senderId, (id) => id == app.uid ? t('You') : app.nameOf(id), t);
                                    if (line.isNotEmpty) return _SysLine(key: _keyFor(m.id), text: line);
                                  }
                                  final flash = _flash == m.id;
                                  return AnimatedContainer(
                                    key: _keyFor(m.id),
                                    duration: const Duration(milliseconds: 300),
                                    decoration: BoxDecoration(color: flash ? vc.read.withValues(alpha: .18) : Colors.transparent, borderRadius: BorderRadius.circular(12)),
                                    child: SwipeToReply(
                                     enabled: _canReply(m),
                                     onReply: () => _startReply(m),
                                     child: MessageBubble(
                                      m: m,
                                      mine: m.senderId == app.uid,
                                      groupStart: start,
                                      showSender: c.chat.isGroup && m.senderId != app.uid && start,
                                      memberCount: c.chat.memberCount,
                                      starred: c.starred(m),
                                      onLongPress: () => _menu(m),
                                      onReactions: () => _reactionInfo(m),
                                      onQuoteTap: m.row['reply_to'] == null ? null : () => _jumpTo(m.row['reply_to'] as String?),
                                      onFailedTap: () => _menu(m),
                                    ),
                                    ),
                                  );
                                },
                              ),
                  ),
                  if (_showJump)
                    Positioned(
                      right: 12,
                      bottom: 12 + _composerH,
                      child: Material(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                        shape: const CircleBorder(),
                        elevation: 3,
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => _scroll.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut),
                          child: const Padding(padding: EdgeInsets.all(10), child: Icon(Icons.keyboard_double_arrow_down_rounded)),
                        ),
                      ),
                    ),
                  // Floating composer: the chat shows through it (light glass blur).
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: _Measure(
                      onSize: (sz) {
                        if (mounted && (sz.height - _composerH).abs() > .5) setState(() => _composerH = sz.height);
                      },
                      child: ClipRect(
                        child: BackdropFilter(
                          filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                          child: Container(
                            color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: .18),
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              if (c.peerBlocked)
                                _blockedBar(c)
                              else ...[
                                if (c.editing != null) _editBar(c) else if (c.replyTo != null) _replyBar(c),
                                if (_recording)
                                  VoiceRecorderBar(onDone: _sendVoice, onCancel: () => setState(() => _recording = false))
                                else
                                  _composer(c),
                              ],
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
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

  Widget _noticeBar(ChatController c) => Container(
        margin: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          const Icon(Icons.shield_outlined, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: c.chat.isGroup || c.chat.peerId == null ? null : () => showSafetyNumber(context, c.chat.peerId!),
              child: Text(c.notice!, style: const TextStyle(fontSize: 13)),
            ),
          ),
          IconButton(tooltip: t('Dismiss'), icon: const Icon(Icons.close_rounded, size: 20), onPressed: c.dismissNotice),
        ]),
      );

  Widget _blockedBar(ChatController c) => InkWell(
        onTap: () => blockFlow(context, c.chat.peerId!),
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
          child: Text(t('You blocked this contact. Tap to unblock.'), textAlign: TextAlign.center, style: TextStyle(color: context.vc.muted)),
        ),
      );

  Widget _bar({required IconData icon, required String title, required String text, required VoidCallback onClose}) => Container(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.vc.muted, fontSize: 13)),
            ]),
          ),
          IconButton(icon: const Icon(Icons.close_rounded), onPressed: onClose),
        ]),
      );

  Widget _replyBar(ChatController c) {
    final r = c.replyTo!;
    return _bar(
      icon: Icons.reply_rounded,
      title: r.senderId == c.app.uid ? t('You') : c.app.nameOf(r.senderId),
      text: c.app.snippet(r),
      onClose: () => setState(() => c.replyTo = null),
    );
  }

  Widget _editBar(ChatController c) => _bar(
        icon: Icons.edit_outlined,
        title: t('Edit message'),
        text: t('You can edit for 2 minutes after sending'),
        onClose: () {
          c.cancelEdit();
          _input.clear();
        },
      );

  /// WhatsApp (iOS) composer: round "+" button, a pill text field with the
  /// sticker / emoji button inside, a camera button, and a round green mic /
  /// send button. No solid bar behind it: the chat shows through a light blur.
  Widget _composer(ChatController c) {
    final has = _input.text.trim().isNotEmpty;
    final editing = c.editing != null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // WhatsApp composer colours (1.0.12): grey-blue field in dark, white in light.
    final fieldBg = dark ? context.vc.field : Colors.white;
    final iconC = context.vc.muted;
    Widget round(IconData ic, String tip, VoidCallback onTap, {Color? bg, Color? fg, double size = 40}) => Semantics(
          button: true,
          label: tip,
          child: Material(
            color: bg ?? fieldBg,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(width: size, height: size, child: Icon(ic, color: fg ?? iconC, size: size * .55)),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (!editing) ...[
          round(Icons.add_rounded, t('Attach'), _attach),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            decoration: BoxDecoration(
              color: fieldBg,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: context.vc.stroke),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 6,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (v) {
                    c.userTyped();
                    c.draftChanged(v);
                  },
                  style: const TextStyle(fontSize: 16),
                  decoration: InputDecoration(
                    hintText: t('Message'),
                    isDense: true,
                    filled: false,
                    contentPadding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                ),
              ),
              IconButton(
                tooltip: t('Emoji'),
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.emoji_emotions_outlined, color: context.vc.muted),
                onPressed: _emoji,
              ),
            ]),
          ),
        ),
        const SizedBox(width: 6),
        if (!has && !editing) ...[
          round(Icons.photo_camera_outlined, t('Camera'), () => _attach('camera'), bg: Colors.transparent),
          const SizedBox(width: 2),
        ],
        if (has || editing)
          round(editing ? Icons.check_rounded : Icons.send_rounded, t('Send'), _send, bg: context.vc.accent, fg: context.vc.accentInk, size: 44)
        else
          round(Icons.mic_none_rounded, t('Record voice note'), () {
            _focus.unfocus();
            setState(() => _recording = true);
          }, bg: context.vc.accent, fg: context.vc.accentInk, size: 44),
      ]),
    );
  }
}

/// Reports its child's size after layout (the floating composer's height).
class _Measure extends SingleChildRenderObjectWidget {
  const _Measure({required this.onSize, super.child});
  final ValueChanged<Size> onSize;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasure(onSize);
  @override
  void updateRenderObject(BuildContext context, _RenderMeasure renderObject) => renderObject.onSize = onSize;
}

class _RenderMeasure extends RenderProxyBox {
  _RenderMeasure(this.onSize);
  ValueChanged<Size> onSize;
  Size? _last;
  @override
  void performLayout() {
    super.performLayout();
    if (size != _last) {
      _last = size;
      final s = size;
      WidgetsBinding.instance.addPostFrameCallback((_) => onSize(s));
    }
  }
}

/// A group notice ("Ravi added Mira", "Mira left"): a small centred line.
class _SysLine extends StatelessWidget {
  const _SysLine({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: .9), borderRadius: BorderRadius.circular(10)),
          child: Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: context.vc.muted)),
        ),
      );
}

/// The other person's live typing preview: a faded bubble (website: .draft-bubble).
class _DraftBubble extends StatelessWidget {
  const _DraftBubble({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    return Align(
      alignment: Alignment.centerLeft,
      child: Opacity(
        opacity: .6,
        child: Container(
          margin: const EdgeInsets.only(top: 6),
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .8),
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
          decoration: BoxDecoration(color: vc.them, borderRadius: BorderRadius.circular(18), border: Border.all(color: vc.stroke)),
          child: Text(text, style: TextStyle(color: vc.themText, fontSize: 16, fontStyle: FontStyle.italic, height: 1.3)),
        ),
      ),
    );
  }
}

/// "Messages and calls are end-to-end encrypted" at the top of the chat.
class _E2ePill extends StatelessWidget {
  const _E2ePill();
  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    return Center(
      child: Container(
        margin: const EdgeInsets.fromLTRB(24, 8, 24, 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.lock_rounded, size: 13, color: vc.muted),
          const SizedBox(width: 6),
          Flexible(child: Text(t('Messages and calls are end-to-end encrypted. Tap the name for the safety number.'), textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: vc.muted))),
        ]),
      ),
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
