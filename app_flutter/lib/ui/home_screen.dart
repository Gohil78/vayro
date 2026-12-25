import 'dart:async';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/status_store.dart';
import 'status_screens.dart';

import '../calls/call_manager.dart';
import '../calls/call_screen.dart';
import '../data/models.dart';
import '../push/notifier.dart';
import '../data/update_checker.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import '../util/format.dart';
import 'chat_actions.dart';
import 'hidden_chats.dart';
import 'new_chat_screen.dart';
import 'pick_chats_screen.dart';
import 'settings_screen.dart' show StarredScreen;
import 'requests_screen.dart';
import 'theme.dart';
import 'whats_new_sheet.dart';
import 'widgets/common.dart';
import 'widgets/glass_nav.dart';
import 'widgets/soft.dart';
import 'you_tab.dart';

/// Main screen: Updates, Calls, Chats, You with the floating glass tab bar
/// (the website's mobile tab bar).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 2; // Chats
  late final VayroApp _app;
  final _chatsKey = GlobalKey<_ChatsTabState>();
  Timer? _whatsNewTimer;

  @override
  void initState() {
    super.initState();
    _app = context.read<VayroApp>();
    _app.pendingOpen.addListener(_openPending);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openPending();
      // After an update: the new version's "What's new", once.
      if (!mounted) return;
      _whatsNewTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted) unawaited(maybeShowWhatsNew(context));
      });
    });
  }

  @override
  void dispose() {
    _whatsNewTimer?.cancel();
    _app.pendingOpen.removeListener(_openPending);
    super.dispose();
  }

  /// A notification was tapped: open that chat (once the list knows it).
  Future<void> _openPending() async {
    final id = _app.pendingOpen.value;
    if (id == null || !mounted) return;
    if (id == Notifier.requestsPayload) {
      _app.pendingOpen.value = null;
      Navigator.of(context).popUntil((r) => r.isFirst);
      unawaited(_app.loadContactRequests());
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RequestsScreen()));
      return;
    }
    var chatId = id.startsWith('call:') ? id.substring(5) : id;
    if (!_app.chats.containsKey(chatId)) await _app.loadChats();
    if (!mounted) return;
    _app.pendingOpen.value = null;
    final c = _app.chats[chatId];
    if (c == null) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    setState(() => _tab = 2);
    await openChat(context, c);
  }

  /// Tab bar order of the soft design: Chats, Updates, Calls, You. The tab
  /// ids stay 0 Updates, 1 Calls, 2 Chats, 3 You.
  static const _order = [2, 0, 1, 3];

  void _select(int i) {
    if (i == _tab && i == 2) _chatsKey.currentState?.scrollTop();
    setState(() => _tab = i);
    if (i == 0) {
      _app.markAnnouncementsRead();
      _app.status.load();
    }
    if (i == 1) _app.calls.markSeen();
    if (i == 3) UpdateChecker.instance.check();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final missedCalls = context.watch<CallManager>().missedUnseen;
    final update = context.watch<UpdateChecker>().hasUpdate;
    final unreadChats = app.visibleChats().where((c) => !app.prefOf(c.id).muted && (c.unread > 0 || app.prefOf(c.id).markedUnread)).length;
    return PopScope(
      canPop: _tab == 2,
      onPopInvokedWithResult: (did, _) {
        if (!did && _tab != 2) setState(() => _tab = 2);
      },
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(index: _tab, children: [
          const _UpdatesTab(),
          const _CallsTab(),
          _ChatsTab(key: _chatsKey),
          YouTab(bottomPadding: _navSpace(context)),
        ]),
        bottomNavigationBar: GlassNavBar(index: _order.indexOf(_tab), onTap: (i) => _select(_order[i]), tabs: [
          GlassTab(icon: Icons.chat_bubble_rounded, activeIcon: Icons.chat_bubble_rounded, label: t('Chats'), badge: unreadChats),
          GlassTab(icon: Icons.radio_button_unchecked_rounded, activeIcon: Icons.radio_button_unchecked_rounded, label: t('Updates'), badge: app.announcementsUnread + (_tab == 0 ? 0 : context.watch<StatusStore>().unseenPeople)),
          GlassTab(icon: Icons.call_rounded, activeIcon: Icons.call_rounded, label: t('Calls'), badge: _tab == 1 ? 0 : missedCalls),
          GlassTab(icon: Icons.person_rounded, activeIcon: Icons.person_rounded, label: t('You'), badge: update ? 1 : 0),
        ]),
      ),
    );
  }
}

/// Camera button (website camera pill): take a photo, pick the chat, send it.
Future<void> cameraShot(BuildContext context) async {
  final app = context.read<VayroApp>();
  XFile? x;
  try {
    x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 82);
  } catch (e) {
    if (context.mounted) toast(context, '${t('Could not open the file')}: $e');
    return;
  }
  if (x == null || !context.mounted) return;
  final bytes = await x.readAsBytes();
  if (!context.mounted) return;
  final chats = app.visibleChats();
  final c = await showModalBottomSheet<ChatSummary>(
    context: context,
    isScrollControlled: true,
    builder: (sc) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sc).height * .7),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(t('Send to…'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16))),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final ch in chats)
                ListTile(
                  leading: Avatar(name: app.chatName(ch), url: ch.isGroup ? null : app.avatarUrl(app.profiles[ch.peerId]), id: ch.isGroup ? ch.id : ch.peerId, group: ch.isGroup, size: 40),
                  title: Text(app.chatName(ch), maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.pop(sc, ch),
                ),
            ]),
          ),
        ]),
      ),
    ),
  );
  if (c == null || !context.mounted) return;
  await openChat(context, c, sendOnOpen: (x.name, bytes));
}

/// Space so the last row is not under the floating tab bar.
double _navSpace(BuildContext context) => GlassNavBar.height + 24 + MediaQuery.paddingOf(context).bottom;

// ---------------------------------------------------------------- Chats
enum _Filter { all, unread, favourites, groups }

class _ChatsTab extends StatefulWidget {
  const _ChatsTab({super.key});
  @override
  State<_ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<_ChatsTab> {
  _Filter _filter = _Filter.all;
  bool archived = false;
  String _q = '';
  final _scroll = ScrollController();

  /// Pulled down at the top: long-press on the title opens hidden chats for 8 s.
  DateTime _hiddenArmed = DateTime(2000);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void scrollTop() {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  void leaveArchive() => setState(() => archived = false);

  Future<void> _refresh(VayroApp app) async {
    _hiddenArmed = DateTime.now().add(const Duration(seconds: 8));
    await app.loadChats();
  }

  void _titleLongPress() {
    if (DateTime.now().isBefore(_hiddenArmed)) {
      _hiddenArmed = DateTime(2000);
      HapticFeedback.heavyImpact();
      showHiddenChats(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    var list = app.visibleChats(archived: archived);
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
    if (_filter == _Filter.favourites) list = list.where((c) => app.isFavourite(c.id)).toList();

    return PopScope(
      canPop: !archived,
      onPopInvokedWithResult: (did, _) {
        if (!did && archived) leaveArchive();
      },
      child: Scaffold(
      appBar: SoftHeader(
        title: archived ? t('Archived') : t('Chats'),
        titleSize: archived ? 20 : 27,
        leading: archived ? SoftBackButton(onTap: leaveArchive) : null,
        onTitleLongPress: archived ? null : _titleLongPress,
        // No error screens offline: a quiet line under the title.
        subtitle: app.netLine == null
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.6, color: vc.muted)),
                const SizedBox(width: 6),
                Flexible(child: Text(app.netLine!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w400, color: vc.muted))),
              ]),
        actions: [
          if (!archived) SoftIconButton(tooltip: t('Camera'), icon: Icons.photo_camera_rounded, onTap: () => cameraShot(context)),
          SoftIconButton(
            tooltip: t('More'),
            icon: Icons.more_vert_rounded,
            onTap: () async {
              final nav = Navigator.of(context);
              final v = await actionSheet<String>(context, [
                SheetAction('group', Icons.group_add_rounded, t('New group')),
                SheetAction('starred', Icons.star_rounded, t('Starred messages')),
                if (app.privacyReady) SheetAction('requests', Icons.person_add_alt_1_rounded, t('Requests')),
                SheetAction('read', Icons.done_all_rounded, t('Read all')),
              ]);
              switch (v) {
                case 'group':
                  nav.push(MaterialPageRoute<void>(builder: (_) => const NewGroupScreen()));
                case 'starred':
                  nav.push(MaterialPageRoute<void>(builder: (_) => const StarredScreen()));
                case 'requests':
                  nav.push(MaterialPageRoute<void>(builder: (_) => const RequestsScreen()));
                case 'read':
                  for (final c in app.visibleChats()) {
                    if (c.unread > 0 || app.prefOf(c.id).markedUnread) app.toggleUnread(c.id);
                  }
              }
            },
          ),
          // ✏️ New chat (the reference puts it in the header, no floating button).
          if (!archived) SoftIconButton(tooltip: t('New chat'), icon: Icons.edit_rounded, onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NewChatScreen()))),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _refresh(app),
        child: CustomScrollView(controller: _scroll, physics: const AlwaysScrollableScrollPhysics(), slivers: [
          if (app.activeElsewhere) SliverToBoxAdapter(child: _activeElsewhere(context, app)),
          if (app.newDeviceNotice) SliverToBoxAdapter(child: _newDevice(context, app)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
              child: TextField(
                onChanged: (v) => setState(() => _q = v.trim()),
                decoration: InputDecoration(hintText: t('Search'), prefixIcon: const Icon(Icons.search_rounded)),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 14),
              child: Row(children: [
                for (final f in _Filter.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: SoftChip(
                      label: switch (f) { _Filter.all => t('All'), _Filter.unread => t('Unread'), _Filter.favourites => t('Favourites'), _Filter.groups => t('Groups') },
                      selected: _filter == f,
                      onTap: () => setState(() => _filter = f),
                    ),
                  ),
              ]),
            ),
          ),
          if (!archived && _q.isEmpty && app.incomingRequests.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: SoftRow(
                  key: const ValueKey('requests-row'),
                  leading: const SoftIconWell(icon: Icons.person_add_alt_1_rounded),
                  title: Text(t('Requests')),
                  subtitle: Text(t('Wants to message you')),
                  trailing: SoftBadge(app.incomingRequests.length),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RequestsScreen())),
                ),
              ),
            ),
          if (!archived && _q.isEmpty && _filter == _Filter.all && app.archivedCount > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: SoftRow(
                  leading: const SoftIconWell(icon: Icons.archive_rounded),
                  title: Text(t('Archived')),
                  trailing: Text('${app.archivedCount}', style: TextStyle(color: vc.muted, fontSize: 12)),
                  onTap: () => setState(() => archived = true),
                ),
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
                  Text(_q.isNotEmpty || _filter != _Filter.all || archived ? t('No chats match.') : t('No chats yet'), style: TextStyle(color: vc.muted)),
                ]),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              sliver: SliverList.builder(
              itemCount: list.length,
              itemBuilder: (_, i) => ChatTile(chat: list[i], onTap: () => openChat(context, list[i]), onLongPress: () => showChatActions(context, list[i])),
            )),
          SliverToBoxAdapter(child: SizedBox(height: _navSpace(context))),
        ]),
      ),
    ),
    );
  }

  Widget _activeElsewhere(BuildContext context, VayroApp app) => _Banner(
        icon: Icons.devices_other_rounded,
        title: t('Your account is active on another device'),
        text: t('{app} works on one device at a time. New messages are being encrypted for your other device, so this one can’t read them.', {'app': 'Vayro'}),
        action: TextButton(onPressed: app.useThisDevice, child: Text(t('Use this device'))),
      );

  Widget _newDevice(BuildContext context, VayroApp app) => _Banner(
        icon: Icons.lock_reset_rounded,
        title: t('New device, new keys'),
        text: t('Messages sent before now were locked to your old device (or the old app), so they can’t be read here. New messages work normally.'),
        action: TextButton(onPressed: app.dismissNewDeviceNotice, child: Text(t('Got it'))),
      );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.title, required this.text, required this.action});
  final IconData icon;
  final String title;
  final String text;
  final Widget action;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
        child: SoftBox(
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

class ChatTile extends StatelessWidget {
  const ChatTile({super.key, required this.chat, required this.onTap, this.onLongPress, this.trailing});
  final ChatSummary chat;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final app = context.read<VayroApp>();
    final vc = context.vc;
    final pref = app.prefOf(chat.id);
    final name = app.chatName(chat);
    final unread = chat.unread > 0 || pref.markedUnread;
    final tick = app.tickOfLast(chat);
    final peer = chat.isGroup ? null : app.profiles[chat.peerId];
    return SoftRow(
      onTap: onTap,
      onLongPress: onLongPress,
      leading: chat.isGroup
          ? Avatar(name: name, url: null, id: chat.id, group: true, size: 46)
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => tapAvatar(context, chat.peerId, () async => onTap()),
              child: RingAvatar(userId: chat.peerId, name: name, url: app.avatarUrl(peer), size: 46),
            ),
      title: Row(children: [
        Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)),
        if (pref.pinnedAt != null) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.push_pin_rounded, size: 14, color: vc.muted)),
        if (pref.muted) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.notifications_off_rounded, size: 14, color: vc.muted)),
        if (!chat.isGroup && app.isBlocked(chat.peerId)) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.block_rounded, size: 14, color: vc.muted)),
      ]),
      subtitle: Row(children: [
        if (tick != Tick.none) Padding(padding: const EdgeInsets.only(right: 3), child: Ticks(tick, size: 15)),
        Expanded(child: Text(app.lastPreview(chat), maxLines: 1, overflow: TextOverflow.ellipsis)),
        ?trailing,
      ]),
      trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
        Text(fmtListTime(chat.lastMessageAt), style: TextStyle(fontSize: 11, color: unread && !pref.muted ? vc.accent : vc.muted, fontWeight: unread ? FontWeight.w600 : null)),
        if (unread) Padding(padding: const EdgeInsets.only(top: 4), child: SoftBadge(chat.unread, muted: pref.muted)),
      ]),
    );
  }
}

// ---------------------------------------------------------------- Updates
class _UpdatesTab extends StatelessWidget {
  const _UpdatesTab();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    final list = app.announcements;
    return Scaffold(
      appBar: SoftHeader(title: t('Updates'), actions: [
        SoftIconButton(tooltip: t('Add status'), icon: Icons.photo_camera_rounded, onTap: () => addStatus(context)),
      ]),
      body: RefreshIndicator(
        onRefresh: () => Future.wait([app.loadAnnouncements(), app.status.load(force: true)]),
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: EdgeInsets.fromLTRB(18, 8, 18, _navSpace(context)), children: [
          const StatusSection(),
          SoftHeading(t('Announcements'), padding: const EdgeInsets.fromLTRB(4, 10, 4, 14)),
          if (list.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(t('No updates yet.'), style: TextStyle(color: vc.muted)))),
          for (final a in list)
            Padding(
              padding: const EdgeInsets.only(bottom: 13),
              child: SoftBox(
                padding: const EdgeInsets.all(12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Stack(clipBehavior: Clip.none, children: [
                    Container(
                      width: 46,
                      height: 46,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: vc.accent, shape: BoxShape.circle),
                      child: const Text('V', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 20)),
                    ),
                    if (a['is_read'] != true)
                      Positioned(right: -1, top: -1, child: Container(width: 12, height: 12, decoration: BoxDecoration(color: vc.accent, shape: BoxShape.circle, border: Border.all(color: vc.bg, width: 2)))),
                  ]),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(
                          child: Row(children: [
                            Flexible(child: Text(t('Vayro Official'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
                            const SizedBox(width: 4),
                            Icon(Icons.verified_rounded, size: 14, color: vc.accent),
                          ]),
                        ),
                        Text(fmtListTime(parseTs(a['created_at'])), style: TextStyle(color: vc.muted, fontSize: 11)),
                      ]),
                      const SizedBox(height: 4),
                      Text('${a['title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text('${a['body'] ?? ''}', style: TextStyle(color: vc.muted)),
                    ]),
                  ),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- Calls
/// Recent calls on this phone (the website keeps its own list per browser).
class _CallsTab extends StatefulWidget {
  const _CallsTab();
  @override
  State<_CallsTab> createState() => _CallsTabState();
}

class _CallsTabState extends State<_CallsTab> {
  int _filter = 0; // 0 All, 1 Missed

  /// ➕ New call: pick a contact from the one-to-one chats.
  Future<void> _newCall(VayroApp app) async {
    final people = [
      for (final c in app.visibleChats())
        if (!c.isGroup && c.peerId != null && !app.isBlocked(c.peerId)) c.peerId!,
    ];
    if (people.isEmpty) return toast(context, t('No calls yet. Start one from a chat.'));
    final uid = await actionSheet<String>(context, [for (final u in people) SheetAction(u, Icons.call_rounded, app.nameOf(u))], header: t('New call'));
    if (uid != null && mounted) await startCall(context, uid, video: false);
  }

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final app = context.watch<VayroApp>();
    final cm = context.watch<CallManager>();
    final log = _filter == 1 ? cm.log.where((e) => e.missed).toList() : cm.log;
    return Scaffold(
      appBar: SoftHeader(
        title: t('Calls'),
        actions: [
          if (cm.log.isNotEmpty)
            SoftIconButton(
              tooltip: t('Clear call log'),
              icon: Icons.delete_outline_rounded,
              onTap: () async {
                if (await confirm(context, title: t('Clear call log?'), ok: t('Clear'), danger: true)) await cm.clearLog();
              },
            ),
          SoftIconButton(tooltip: t('New call'), icon: Icons.add_rounded, onTap: () => _newCall(app)),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(18, 8, 18, _navSpace(context)),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: SoftSegment(labels: [t('All'), t('Missed')], index: _filter, onChanged: (i) => setState(() => _filter = i)),
          ),
          if (log.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 60, 14, 0),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                SoftIconWell(icon: Icons.call_rounded, size: 64, color: vc.muted),
                const SizedBox(height: 14),
                Text(t('No calls yet. Start one from a chat.'), textAlign: TextAlign.center, style: TextStyle(color: vc.muted)),
              ]),
            ),
          for (final e in log)
            Builder(builder: (context) {
              final p = app.profiles[e.peer];
              final name = app.nameOf(e.peer);
              final dir = e.out ? t('Outgoing') : e.missed ? t('Missed') : t('Incoming');
              return SoftRow(
                leading: Avatar(name: name, url: app.avatarUrl(p), id: e.peer, size: 46),
                title: Text(name),
                titleColor: e.missed ? vc.danger : null,
                subtitle: Row(children: [
                  Icon(e.out ? Icons.call_made_rounded : (e.missed ? Icons.call_missed_rounded : Icons.call_received_rounded), size: 15, color: e.missed ? vc.danger : vc.muted),
                  const SizedBox(width: 4),
                  Flexible(child: Text('$dir${e.dur > 0 ? ' · ${fmtDur(e.dur)}' : ''} · ${fmtListTime(e.at)}', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ]),
                trailing: SoftIconButton(
                  size: 38,
                  tooltip: t('Call'),
                  icon: e.video ? Icons.videocam_rounded : Icons.call_rounded,
                  color: vc.accent,
                  onTap: () => startCall(context, e.peer, video: e.video),
                ),
                onTap: () {
                  final c = app.chats.values.where((c) => !c.isGroup && c.peerId == e.peer).firstOrNull;
                  if (c != null) openChat(context, c);
                },
              );
            }),
        ],
      ),
    );
  }
}

// The You tab is in you_tab.dart.
