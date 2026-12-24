// Profile page (port of openProfile / loadSharedMedia in js/app.js) and
// group info (members).
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';

import '../calls/call_screen.dart';
import '../crypto/e2e.dart' as e2e;
import '../data/group_rules.dart';
import '../data/models.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import '../util/format.dart';
import 'chat_actions.dart';
import 'hidden_chats.dart';
import 'requests_screen.dart';
import 'theme.dart';
import 'widgets/common.dart';

Future<void> openProfile(BuildContext context, ChatSummary c, {bool fromChat = false}) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => c.isGroup ? GroupInfoScreen(chat: c) : ProfileScreen(uid: c.peerId!, chat: c, fromChat: fromChat),
    ));

Future<void> openUserProfile(BuildContext context, String uid) {
  final app = context.read<VayroApp>();
  final chat = app.chats.values.where((c) => !c.isGroup && c.peerId == uid).firstOrNull;
  return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProfileScreen(uid: uid, chat: chat)));
}

/// The safety number with a contact (website showEncryption): compare it on
/// both phones to be sure nobody is in the middle.
Future<void> showSafetyNumber(BuildContext context, String peerId) async {
  final app = context.read<VayroApp>();
  Profile? p;
  try {
    p = await app.refreshProfile(peerId);
  } catch (_) {
    p = app.profiles[peerId];
  }
  final kid = p?.currentKeyId;
  if (kid != null) {
    try {
      await app.crypto!.prefetchKeys([kid]);
    } catch (_) {}
  }
  if (!context.mounted) return;
  final jwk = kid == null ? null : app.crypto!.pubs[kid]?.jwk;
  if (jwk == null) {
    toast(context, t('{name} has not set up encryption yet.', {'name': app.nameOf(peerId)}));
    return;
  }
  final groups = e2e.safetyNumber(app.uid, app.crypto!.keyPair.publicJwk, peerId, jwk);
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: Text(t('Encryption & safety number')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(t('Messages and calls are end-to-end encrypted. Tap the name for the safety number.')),
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 6, children: [for (final g in groups) Text(g, style: const TextStyle(fontFamily: 'monospace', fontSize: 16))]),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(t('OK')))],
    ),
  );
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.uid, this.chat, this.fromChat = false});
  final String uid;
  final ChatSummary? chat;

  /// Opened from the chat itself: "Message" just goes back.
  final bool fromChat;
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  List<ChatMessage>? _media;

  @override
  void initState() {
    super.initState();
    final app = context.read<VayroApp>();
    app.refreshProfile(widget.uid).then((_) {}, onError: (Object e) => app.noteError(e));
    final c = widget.chat;
    if (c != null) {
      app.sharedMedia(c.id).then((m) {
        if (mounted) setState(() => _media = m);
      }, onError: (_) {
        if (mounted) setState(() => _media = []);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    final p = app.profiles[widget.uid];
    final name = app.nameOf(widget.uid);
    final blocked = app.isBlocked(widget.uid);
    final c = widget.chat;
    final url = app.avatarUrl(p);
    return Scaffold(
      appBar: AppBar(),
      body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        Center(
          child: GestureDetector(
            onTap: url == null ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _NetPhoto(url: url, title: name))),
            child: Hero(tag: 'av-${widget.uid}', child: Avatar(name: name, url: url, id: widget.uid, size: 112)),
          ),
        ),
        const SizedBox(height: 12),
        Text(name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
        if (p?.username != null) Text('@${p!.username}', textAlign: TextAlign.center, style: TextStyle(color: vc.muted)),
        if (p?.lastSeen != null) Text(fmtLastSeen(p!.lastSeen), textAlign: TextAlign.center, style: TextStyle(color: vc.muted, fontSize: 12)),
        const SizedBox(height: 16),
        if (c != null)
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _Act(
              icon: Icons.chat_bubble_outline_rounded,
              label: t('Message'),
              onTap: () => widget.fromChat ? Navigator.of(context).pop() : openChat(context, c, replace: true),
            ),
            if (!blocked) _Act(icon: Icons.call_outlined, label: t('Voice'), onTap: () => startCall(context, widget.uid, video: false)),
            if (!blocked) _Act(icon: Icons.videocam_outlined, label: t('Video'), onTap: () => startCall(context, widget.uid, video: true)),
          ]),
        if (c == null && widget.uid != app.uid && !blocked)
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            app.requestSentTo(widget.uid)
                ? _Act(icon: Icons.schedule_rounded, label: t('Request sent'), onTap: () {})
                : _Act(icon: Icons.chat_bubble_outline_rounded, label: t('Message'), onTap: () => messageOrRequest(context, widget.uid)),
          ]),
        app.detailsHidden(p)
            ? _Card(title: t('About'), child: Row(children: [Icon(Icons.lock_outline_rounded, size: 16, color: vc.muted), const SizedBox(width: 6), Expanded(child: Text(t('This account is private'), style: TextStyle(color: vc.muted)))]))
            : _Card(title: t('About'), child: Text((p?.about ?? '').isEmpty ? '—' : p!.about!)),
        if (c != null) _Card(title: t('Media, links and docs'), child: _mediaGrid(context)),
        if (c != null && app.crypto != null && p?.currentKeyId != null) _safety(context, app, p),
        if (c != null)
          ListTile(
            leading: Icon(app.prefOf(c.id).muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
            title: Text(app.prefOf(c.id).muted ? t('Unmute') : t('Mute')),
            onTap: () => muteFlow(context, c.id),
          ),
        if (c != null)
          ListTile(
            leading: Icon(Icons.cleaning_services_outlined, color: vc.danger),
            title: Text(t('Clear chat'), style: TextStyle(color: vc.danger)),
            onTap: () => clearFlow(context, c.id),
          ),
        ListTile(
          leading: Icon(Icons.block_rounded, color: vc.danger),
          title: Text(blocked ? t('Unblock {name}', {'name': name}) : t('Block {name}', {'name': name}), style: TextStyle(color: vc.danger)),
          onTap: () => blockFlow(context, widget.uid),
        ),
        ListTile(
          leading: Icon(Icons.flag_outlined, color: vc.danger),
          title: Text(t('Report {name}', {'name': name}), style: TextStyle(color: vc.danger)),
          onTap: () => reportFlow(context, widget.uid, c?.id),
        ),
      ]),
    );
  }

  Widget _safety(BuildContext context, VayroApp app, Profile? p) => ListTile(
        leading: const Icon(Icons.shield_outlined),
        title: Text(t('Encryption & safety number')),
        onTap: () => showSafetyNumber(context, widget.uid),
      );

  Widget _mediaGrid(BuildContext context) {
    final vc = context.vc;
    final media = _media;
    if (media == null) return Text(t('Loading…'), style: TextStyle(color: vc.muted, fontSize: 13));
    if (media.isEmpty) return Text(t('No media yet'), style: TextStyle(color: vc.muted, fontSize: 13));
    return GridView.count(
      crossAxisCount: 4,
      shrinkWrap: true,
      mainAxisSpacing: 4,
      crossAxisSpacing: 4,
      physics: const NeverScrollableScrollPhysics(),
      children: [for (final m in media) _MediaTile(m: m)],
    );
  }
}

class _MediaTile extends StatefulWidget {
  const _MediaTile({required this.m});
  final ChatMessage m;
  @override
  State<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<_MediaTile> {
  bool _busy = false;

  Future<void> _open() async {
    if (_busy) return;
    if (widget.m.isP2p) {
      toast(context, t('Open the chat to see this transfer'));
      return;
    }
    setState(() => _busy = true);
    try {
      final path = await context.read<VayroApp>().fetchMedia(widget.m, (_) {});
      await OpenFilex.open(path);
    } catch (_) {
      if (mounted) toast(context, t('This media is no longer available'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m;
    final meta = m.media!;
    final th = _thumb(meta['th']);
    final fg = Theme.of(context).colorScheme.onSurface;
    return InkWell(
      onTap: _open,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(fit: StackFit.expand, children: [
          if (th != null) Image.memory(th, fit: BoxFit.cover, gaplessPlayback: true) else Container(color: fg.withValues(alpha: .08)),
          if (th == null)
            Padding(
              padding: const EdgeInsets.all(4),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(m.kind == 'audio' ? Icons.music_note_outlined : m.kind == 'video' ? Icons.movie_outlined : Icons.insert_drive_file_outlined, size: 22),
                Text('${meta['name'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 10)),
              ]),
            ),
          if (m.kind == 'video' && th != null) const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 28)),
          if (_busy) const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
        ]),
      ),
    );
  }

  static Uint8List? _thumb(Object? th) {
    if (th is! String || !th.startsWith('data:')) return null;
    final i = th.indexOf(',');
    try {
      return i < 0 ? null : base64.decode(th.substring(i + 1));
    } catch (_) {
      return null;
    }
  }
}

class _Act extends StatelessWidget {
  const _Act({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            width: 96,
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(border: Border.all(color: context.vc.stroke), borderRadius: BorderRadius.circular(16)),
            child: Column(children: [Icon(icon), const SizedBox(height: 4), Text(label, style: const TextStyle(fontSize: 12))]),
          ),
        ),
      );
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16), border: Border.all(color: context.vc.stroke)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(color: context.vc.muted, fontSize: 12)),
          const SizedBox(height: 6),
          child,
        ]),
      );
}

class _NetPhoto extends StatelessWidget {
  const _NetPhoto({required this.url, required this.title});
  final String url;
  final String title;
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text(title)),
        body: Center(child: InteractiveViewer(maxScale: 5, child: Image.network(url))),
      );
}

/// "Add members" bottom sheet: a header with the title (one line, never
/// squeezed) and the Add button with the count, then the people to pick.
/// Pops with the picked ids.
class AddMembersSheet extends StatefulWidget {
  const AddMembersSheet({super.key, required this.options});
  final List<String> options;
  @override
  State<AddMembersSheet> createState() => _AddMembersSheetState();
}

class _AddMembersSheetState extends State<AddMembersSheet> {
  final Set<String> _picked = {};

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .7,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 16, 8),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(t('Add members'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  if (_picked.isNotEmpty) Text(t('{n} selected', {'n': _picked.length}), style: TextStyle(color: vc.muted, fontSize: 13)),
                ]),
              ),
              const SizedBox(width: 12),
              FilledButton(
                key: const ValueKey('add-members-ok'),
                style: compactFilledStyle(),
                onPressed: _picked.isEmpty ? null : () => Navigator.pop(context, _picked),
                child: Text(t('Add')),
              ),
            ]),
          ),
          Expanded(
            child: ListView(children: [
              for (final id in widget.options)
                CheckboxListTile(
                  value: _picked.contains(id),
                  onChanged: (v) => setState(() => v == true ? _picked.add(id) : _picked.remove(id)),
                  secondary: Avatar(name: app.nameOf(id), url: app.avatarUrl(app.profiles[id]), id: id, size: 40),
                  title: Text(app.nameOf(id), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Group info like WhatsApp: members with Admin badges, and (when the
/// server has the 2026-12-22 SQL) Add members for admins, tap a member for
/// Message / View / Make group admin / Dismiss as admin / Remove, and Exit group.
class GroupInfoScreen extends StatefulWidget {
  const GroupInfoScreen({super.key, required this.chat});
  final ChatSummary chat;
  @override
  State<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends State<GroupInfoScreen> {
  List<Member>? _members;
  GroupMeta? _meta;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<VayroApp>();
    try {
      final m = await app.members(widget.chat.id, fresh: true);
      final meta = await app.groupMeta(widget.chat.id);
      if (!mounted) return;
      setState(() {
        _meta = meta;
        _members = meta == null ? m : _sorted(m, meta, app.uid);
      });
    } catch (e) {
      app.noteError(e);
      final saved = await app.membersOffline(widget.chat.id);
      if (mounted) setState(() => _members ??= saved);
    }
  }

  /// Me first, then admins, then everyone else by name (WhatsApp order).
  List<Member> _sorted(List<Member> ms, GroupMeta meta, String me) {
    final app = context.read<VayroApp>();
    int rank(Member m) => m.uid == me ? 0 : (meta.adminOf(m.uid) ? 1 : 2);
    return [...ms]..sort((a, b) {
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : app.nameOf(a.uid).toLowerCase().compareTo(app.nameOf(b.uid).toLowerCase());
      });
  }

  bool _isAdmin(Member m) => _meta?.adminOf(m.uid) ?? m.role == 'admin';

  Future<void> _run(Future<String?> Function() job, {String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final err = await job();
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      toast(context, err);
    } else if (done != null) {
      toast(context, done);
    }
    await _load();
  }

  Future<void> _add() async {
    final app = context.read<VayroApp>();
    final have = {for (final m in _members ?? const <Member>[]) m.uid};
    final options = app.contacts().where((id) => !have.contains(id) && !app.isBlocked(id)).toList();
    await app.ensureProfiles(options);
    if (!mounted) return;
    if (options.isEmpty) {
      toast(context, t('Everyone you chat with is already in this group'));
      return;
    }
    final picked = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => AddMembersSheet(options: options),
    );
    if (picked != null && picked.isNotEmpty) await _run(() => app.groupAdd(widget.chat.id, picked.toList()), done: t('Added'));
  }

  Future<void> _memberMenu(Member m) async {
    final app = context.read<VayroApp>();
    final meta = _meta;
    final rules = meta == null ? null : GroupRules(meta, app.uid);
    final name = app.nameOf(m.uid);
    final choice = await actionSheet<String>(context, [
      SheetAction('msg', Icons.chat_bubble_outline_rounded, t('Message {name}', {'name': name})),
      SheetAction('view', Icons.person_outline_rounded, t('View {name}', {'name': name})),
      if (rules?.canMakeAdmin(m.uid) == true) SheetAction('admin', Icons.admin_panel_settings_outlined, t('Make group admin')),
      if (rules?.canDismiss(m.uid) == true) SheetAction('unadmin', Icons.remove_moderator_outlined, t('Dismiss as admin')),
      if (rules?.canRemove(m.uid) == true) SheetAction('remove', Icons.person_remove_outlined, t('Remove {name}', {'name': name}), danger: true),
    ]);
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'msg':
        try {
          final cid = await app.startDirectChat(m.uid);
          if (!mounted) return;
          Navigator.of(context).popUntil((r) => r.isFirst);
          app.pendingOpen.value = cid;
        } catch (e) {
          if (mounted) toast(context, '$e');
        }
      case 'view':
        await openUserProfile(context, m.uid);
      case 'admin':
        await _run(() => app.groupSetAdmin(widget.chat.id, m.uid, true));
      case 'unadmin':
        await _run(() => app.groupSetAdmin(widget.chat.id, m.uid, false));
      case 'remove':
        final ok = await confirm(context, title: t('Remove {name} from the group?', {'name': name}), text: '', ok: t('Remove'), danger: true);
        if (ok) await _run(() => app.groupRemove(widget.chat.id, m.uid));
    }
  }

  Future<void> _leave() async {
    final app = context.read<VayroApp>();
    final ok = await confirm(context, title: t('Exit group?'), text: t('Everyone in the group will see that you left.'), ok: t('Exit'), danger: true);
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final err = await app.groupLeave(widget.chat.id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      toast(context, err);
      return;
    }
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    final c = widget.chat;
    final ms = _members;
    final meta = _meta;
    return Scaffold(
      appBar: AppBar(bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null),
      body: ListView(children: [
        Center(child: Avatar(name: app.chatName(c), id: c.id, group: true, size: 104)),
        const SizedBox(height: 12),
        Text(app.chatName(c), textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
        Text('${t('Group')} · ${t('{n} members', {'n': ms?.length ?? c.memberCount})}', textAlign: TextAlign.center, style: TextStyle(color: vc.muted)),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(t('{n} members', {'n': ms?.length ?? c.memberCount}), style: TextStyle(color: vc.muted, fontWeight: FontWeight.w600)),
        ),
        if (meta?.isAdmin == true)
          ListTile(
            leading: CircleAvatar(backgroundColor: const Color(0xFF25D366), child: const Icon(Icons.person_add_alt_1_rounded, color: Colors.white)),
            title: Text(t('Add members')),
            onTap: _busy ? null : _add,
          ),
        if (ms == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
        for (final m in ms ?? const <Member>[])
          ListTile(
            leading: Avatar(name: app.nameOf(m.uid), url: app.avatarUrl(m.profile), id: m.uid, size: 40),
            title: Text(m.uid == app.uid ? t('You') : app.nameOf(m.uid)),
            subtitle: m.profile?.about?.isNotEmpty == true && !app.detailsHidden(m.profile) ? Text(m.profile!.about!, maxLines: 1, overflow: TextOverflow.ellipsis) : null,
            trailing: _isAdmin(m)
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: const Color(0x2625D366), borderRadius: BorderRadius.circular(6)),
                    child: Text(t('Group admin'), style: const TextStyle(color: Color(0xFF1FAF55), fontSize: 11.5, fontWeight: FontWeight.w600)),
                  )
                : null,
            onTap: m.uid == app.uid || _busy ? null : () => _memberMenu(m),
          ),
        const Divider(),
        ListTile(
          leading: Icon(app.prefOf(c.id).muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
          title: Text(app.prefOf(c.id).muted ? t('Unmute') : t('Mute')),
          onTap: () => muteFlow(context, c.id),
        ),
        ListTile(
          leading: Icon(Icons.cleaning_services_outlined, color: vc.danger),
          title: Text(t('Clear chat'), style: TextStyle(color: vc.danger)),
          onTap: () => clearFlow(context, c.id),
        ),
        if (meta != null)
          ListTile(
            leading: Icon(Icons.logout_rounded, color: vc.danger),
            title: Text(t('Exit group'), style: TextStyle(color: vc.danger)),
            onTap: _busy ? null : _leave,
          ),
        const SizedBox(height: 24),
      ]),
    );
  }
}
