import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../config.dart';
import '../data/models.dart';
import '../data/vayro_app.dart';
import '../util/format.dart';
import 'chat_screen.dart';
import 'new_chat_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'widgets/common.dart';

enum _Filter { all, unread, groups }

/// WhatsApp-style chat list.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  _Filter _filter = _Filter.all;
  bool _archived = false;
  String _q = '';
  late final VayroApp _app;

  @override
  void initState() {
    super.initState();
    _app = context.read<VayroApp>();
    _app.pendingOpen.addListener(_openPending);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openPending());
  }

  @override
  void dispose() {
    _app.pendingOpen.removeListener(_openPending);
    super.dispose();
  }

  /// A notification was tapped: open that chat (once the list knows it).
  Future<void> _openPending() async {
    final id = _app.pendingOpen.value;
    if (id == null || !mounted) return;
    var chatId = id.startsWith('call:') ? id.substring(5) : id;
    if (!_app.chats.containsKey(chatId)) await _app.loadChats();
    if (!mounted) return;
    _app.pendingOpen.value = null;
    final c = _app.chats[chatId];
    if (c == null) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    _open(c);
  }

  void _open(ChatSummary c) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(chat: c)));

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    var list = app.visibleChats(archived: _archived);
    if (_q.isNotEmpty) {
      final q = _q.toLowerCase();
      list = list
          .where((c) =>
              app.chatName(c).toLowerCase().contains(q) ||
              (app.profiles[c.peerId]?.username ?? '').contains(q) ||
              ((c.lastPayload?['t'] as String?) ?? '').toLowerCase().contains(q))
          .toList();
    }
    if (_filter == _Filter.unread) list = list.where((c) => c.unread > 0 || app.prefOf(c.id).markedUnread).toList();
    if (_filter == _Filter.groups) list = list.where((c) => c.isGroup).toList();

    return Scaffold(
      appBar: AppBar(
        leading: _archived ? BackButton(onPressed: () => setState(() => _archived = false)) : null,
        title: Text(_archived ? 'Archived' : VayroConfig.appName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 28)),
        actions: [
          IconButton(tooltip: 'New chat', icon: const Icon(Icons.add_comment_outlined), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewChatScreen()))),
          IconButton(tooltip: 'Settings', icon: const Icon(Icons.more_vert_rounded), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()))),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'New chat',
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewChatScreen())),
        child: const Icon(Icons.add_rounded),
      ),
      body: RefreshIndicator(
        onRefresh: app.loadChats,
        child: CustomScrollView(slivers: [
          if (app.activeElsewhere) SliverToBoxAdapter(child: _activeElsewhere(context, app)),
          if (app.newDeviceNotice) SliverToBoxAdapter(child: _newDevice(context, app)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                onChanged: (v) => setState(() => _q = v.trim()),
                decoration: const InputDecoration(hintText: 'Search', prefixIcon: Icon(Icons.search_rounded), isDense: true),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 44,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
                for (final f in _Filter.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(switch (f) { _Filter.all => 'All', _Filter.unread => 'Unread', _Filter.groups => 'Groups' }),
                      selected: _filter == f,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  ),
              ]),
            ),
          ),
          if (!_archived && _q.isEmpty && _filter == _Filter.all && app.archivedCount > 0)
            SliverToBoxAdapter(
              child: ListTile(
                leading: const SizedBox(width: 48, child: Icon(Icons.archive_outlined)),
                title: const Text('Archived'),
                trailing: Text('${app.archivedCount}', style: TextStyle(color: vc.muted)),
                onTap: () => setState(() => _archived = true),
              ),
            ),
          if (!app.chatsLoaded)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
          else if (list.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.forum_outlined, size: 48, color: vc.muted),
                  const SizedBox(height: 8),
                  Text(_q.isNotEmpty || _filter != _Filter.all || _archived ? 'No chats match.' : 'No chats yet', style: TextStyle(color: vc.muted)),
                ]),
              ),
            )
          else
            SliverList.builder(itemCount: list.length, itemBuilder: (_, i) => _ChatTile(chat: list[i], onTap: () => _open(list[i]))),
          const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ]),
      ),
    );
  }

  Widget _activeElsewhere(BuildContext context, VayroApp app) => _Banner(
        icon: Icons.devices_other_rounded,
        title: 'Your account is active on another device',
        text: 'Vayro works on one device at a time. New messages are being encrypted for your other device, so this one can’t read them.',
        action: TextButton(onPressed: app.useThisDevice, child: const Text('Use this device')),
      );

  Widget _newDevice(BuildContext context, VayroApp app) => _Banner(
        icon: Icons.lock_reset_rounded,
        title: 'New device, new keys',
        text: 'Messages sent before now were locked to your old device (or the old app), so they can’t be read here. New messages work normally.',
        action: TextButton(onPressed: app.dismissNewDeviceNotice, child: const Text('Got it')),
      );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.title, required this.text, required this.action});
  final IconData icon;
  final String title;
  final String text;
  final Widget action;
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(icon, size: 20), const SizedBox(width: 8), Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)))]),
            const SizedBox(height: 6),
            Text(text, style: TextStyle(color: context.vc.muted)),
            Align(alignment: Alignment.centerRight, child: action),
          ]),
        ),
      );
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({required this.chat, required this.onTap});
  final ChatSummary chat;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final app = context.read<VayroApp>();
    final vc = context.vc;
    final pref = app.prefOf(chat.id);
    final name = app.chatName(chat);
    final unread = chat.unread > 0 || pref.markedUnread;
    final tick = app.tickOfLast(chat);
    final peer = chat.isGroup ? null : app.profiles[chat.peerId];
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: Avatar(name: name, url: app.avatarUrl(peer), id: chat.isGroup ? chat.id : chat.peerId, group: chat.isGroup),
      title: Row(children: [
        Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
        Text(fmtListTime(chat.lastMessageAt), style: TextStyle(fontSize: 12, color: unread ? Theme.of(context).colorScheme.onSurface : vc.muted, fontWeight: unread ? FontWeight.w600 : null)),
      ]),
      subtitle: Row(children: [
        if (tick != Tick.none) Padding(padding: const EdgeInsets.only(right: 3), child: Ticks(tick)),
        Expanded(child: Text(app.lastPreview(chat), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: vc.muted))),
        if (pref.muted) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.volume_off_rounded, size: 16, color: vc.muted)),
        if (pref.pinnedAt != null) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.push_pin_rounded, size: 16, color: vc.muted)),
        if (unread)
          Container(
            margin: const EdgeInsets.only(left: 6),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            constraints: const BoxConstraints(minWidth: 20),
            decoration: BoxDecoration(color: pref.muted ? vc.muted : vc.badge, borderRadius: BorderRadius.circular(12)),
            child: Text(chat.unread > 0 ? '${chat.unread}' : '', textAlign: TextAlign.center, style: TextStyle(color: vc.badgeInk, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
      ]),
    );
  }
}
