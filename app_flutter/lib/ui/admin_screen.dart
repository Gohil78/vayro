// Admin panel inside the app: shown in You only when this account is an
// admin (my_account_status.is_admin, same check as the website). Same
// features as admin.html: counts + 14-day activity, users (search, pages,
// select, block / unblock with reason, delete), announcements as Vayro
// Official (all or selected users) + recent ones, "Also from YG" app links,
// and the audit log. English only, like admin.html.
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, FunctionException;

import '../data/admin_api.dart';
import '../data/vayro_app.dart';
import '../util/format.dart';
import 'theme.dart';
import 'widgets/common.dart';

/// Space between fields, buttons and rows in the admin forms (no two
/// widgets may touch or sit on top of each other).
const _gap = SizedBox(height: 12);

const _noReadNote =
    'Admins can’t read anyone’s chats. Messages, photos, voice notes, files and calls are end-to-end encrypted on people’s phones — the server only stores locked (encrypted) data, so this panel shows accounts, counts and times, never content.';
const _noReadNoteGu = 'એડમિન કોઈના મેસેજ વાંચી શકતા નથી. બધું ફોનમાં જ એન્ક્રિપ્ટ થાય છે.';

/// IANA zone for admin_stats (Dart only knows the offset / abbreviation).
String adminTz(Duration offset) {
  if (offset == const Duration(hours: 5, minutes: 30)) return 'Asia/Kolkata';
  if (offset.inMinutes % 60 != 0) return 'UTC';
  final h = offset.inHours;
  if (h == 0) return 'UTC';
  return 'Etc/GMT${h > 0 ? '-' : '+'}${h.abs()}'; // Etc/ signs are reversed
}

class AdminScreen extends StatelessWidget {
  const AdminScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    if (!app.isAdmin) {
      return Scaffold(appBar: AppBar(title: const Text('Admin')), body: Center(child: Text('Admins only', style: TextStyle(color: context.vc.muted))));
    }
    return AdminPanel(api: AdminApi(app.sb), myId: app.me?.id);
  }
}

class AdminPanel extends StatefulWidget {
  const AdminPanel({super.key, required this.api, this.myId});
  final AdminApi api;
  final String? myId;
  @override
  State<AdminPanel> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminPanel> {
  AdminApi get api => widget.api;
  AdminStats? _stats;
  String? _statsErr;
  List<AdminUser> _users = [];
  int _total = 0, _offset = 0;
  String _q = '';
  String? _usersErr;
  bool _loadingUsers = true;
  final Map<String, String> _selected = {};
  List<Map<String, dynamic>>? _audit, _bcs, _yg;
  String? _auditErr, _bcErr, _ygErr;
  String _audience = 'all';
  final _title = TextEditingController(), _body = TextEditingController(), _search = TextEditingController();
  final _ygName = TextEditingController(), _ygUrl = TextEditingController(), _ygLogo = TextEditingController();
  String _ygIcon = ygIcons.first;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    for (final c in [_title, _body, _search, _ygName, _ygUrl, _ygLogo, ..._dialogCtrls]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _reload() => Future.wait([_loadStats(), _loadUsers(), _loadAudit(), _loadBcs(), _loadYg()]);

  /// Dialog controllers are kept until the panel closes (a dialog may still be
  /// animating away when it returns), then disposed synchronously in [dispose].
  final List<TextEditingController> _dialogCtrls = [];
  void _later(TextEditingController c) => _dialogCtrls.add(c);

  String _err(Object e) => e is PostgrestException ? e.message : '$e';

  String _fnErr(Object e) {
    if (e is FunctionException) {
      final d = e.details;
      return '${d is Map && d['error'] != null ? d['error'] : (e.reasonPhrase ?? e.status)}';
    }
    return '$e';
  }

  Future<void> _loadStats() async {
    try {
      final s = await api.stats(adminTz(DateTime.now().timeZoneOffset));
      if (mounted) {
        setState(() {
          _stats = s;
          _statsErr = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _statsErr = _err(e));
    }
  }

  Future<void> _loadUsers() async {
    setState(() => _loadingUsers = true);
    try {
      final (list, total) = await api.users(_q, _offset);
      if (mounted) {
        setState(() {
          _users = list;
          _total = total;
          _usersErr = null;
          _loadingUsers = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _usersErr = _err(e);
          _loadingUsers = false;
        });
      }
    }
  }

  Future<void> _loadAudit() async {
    try {
      final a = await api.audit();
      if (mounted) {
        setState(() {
          _audit = a;
          _auditErr = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _auditErr = _err(e));
    }
  }

  Future<void> _loadBcs() async {
    try {
      final b = await api.broadcasts();
      if (mounted) {
        setState(() {
          _bcs = b;
          _bcErr = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _bcErr = _err(e));
    }
  }

  Future<void> _loadYg() async {
    try {
      final y = await api.ygApps();
      if (mounted) {
        setState(() {
          _yg = y;
          _ygErr = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _ygErr = _err(e));
    }
  }

  // ------------------------------------------------ actions
  Future<void> _block(AdminUser u, bool block) async {
    String? reason;
    if (block) {
      final c = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Block ${u.label}?'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('They will see a "blocked" screen and cannot send or receive messages. Their push devices are removed. You can unblock later. Reason (shown to them, optional):'),
              _gap,
              TextField(
                controller: c,
                decoration: const InputDecoration(hintText: 'e.g. spam', labelText: 'Reason'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: d.vc.danger),
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Block'),
            ),
          ],
        ),
      );
      reason = c.text;
      _later(c);
      if (ok != true) return;
    } else if (!await confirm(context, title: 'Unblock ${u.label}?', ok: 'Unblock')) {
      return;
    }
    try {
      await api.setBlock(u.id, block, reason);
      if (mounted) toast(context, block ? 'Blocked' : 'Unblocked');
    } catch (e) {
      if (mounted) toast(context, _err(e));
    }
    _loadUsers();
    _loadStats();
    _loadAudit();
  }

  Future<void> _delete(AdminUser u) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text('Delete ${u.label}?'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('This permanently deletes the account, their profile, every message they sent, their files and empty chats. It cannot be undone. Type DELETE to confirm.'),
              _gap,
              TextField(
                controller: c,
                onChanged: (_) => set(() {}),
                decoration: const InputDecoration(hintText: 'DELETE', labelText: 'Type DELETE'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: d.vc.danger),
              onPressed: c.text == 'DELETE' ? () => Navigator.pop(d, true) : null,
              child: const Text('Delete forever'),
            ),
          ],
        ),
      ),
    );
    _later(c);
    if (ok != true || !mounted) return;
    toast(context, 'Deleting…');
    try {
      final n = await api.deleteUser(u.id);
      _selected.remove(u.id);
      if (mounted) toast(context, 'Account deleted${n > 0 ? ' ($n files removed)' : ''}');
    } catch (e) {
      if (mounted) toast(context, 'Delete failed: ${_fnErr(e)}');
    }
    _loadUsers();
    _loadStats();
    _loadAudit();
  }

  Future<void> _send() async {
    final t = _title.text.trim(), b = _body.text.trim();
    if (t.isEmpty || b.isEmpty) return toast(context, 'Write a title and a message');
    final ids = _audience == 'selected' ? _selected.keys.toList() : null;
    if (ids != null && ids.isEmpty) return toast(context, 'Tick users in the list first');
    final ok = await confirm(
      context,
      title: 'Send announcement?',
      text:
          '“$t” goes to ${ids != null ? '${ids.length} selected user(s)' : 'ALL users'} as a message from Vayro Official${ids != null ? '' : ' (and a push notification where it is on)'}. It is not end-to-end encrypted and cannot be unsent.',
      ok: 'Send',
    );
    if (!ok) return;
    setState(() => _sending = true);
    try {
      await api.broadcast(t, b, ids);
      _title.clear();
      _body.clear();
      if (mounted) toast(context, 'Announcement sent');
    } catch (e) {
      if (mounted) toast(context, _err(e));
    }
    if (mounted) setState(() => _sending = false);
    _loadAudit();
    _loadStats();
    _loadBcs();
  }

  Future<void> _deleteBc(Map<String, dynamic> b) async {
    final ok = await confirm(
      context,
      title: 'Delete announcement?',
      text: '“${b['title']}” is removed from the Vayro Official chat of every user it was sent to. Push notifications that already arrived can’t be taken back.',
      ok: 'Delete',
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await api.deleteBroadcast('${b['id']}');
      if (mounted) {
        setState(() => _bcs = [for (final x in _bcs ?? const <Map<String, dynamic>>[]) if ('${x['id']}' != '${b['id']}') x]);
        toast(context, 'Announcement deleted');
      }
    } catch (e) {
      if (mounted) toast(context, broadcastDeleteError(e));
    }
    _loadBcs();
    _loadStats();
    _loadAudit();
  }

  Future<void> _ygAdd() async {
    final n = _ygName.text.trim(), u = _ygUrl.text.trim(), lg = _ygLogo.text.trim();
    if (n.isEmpty || !validHttpUrl(u)) return toast(context, 'Write a name and a full https:// link');
    if (lg.isNotEmpty && !validHttpUrl(lg)) return toast(context, 'Logo must be a full https:// link');
    final sort = (_yg ?? const []).fold<int>(0, (m, a) => ((a['sort'] as num?)?.toInt() ?? 0) > m ? (a['sort'] as num).toInt() : m) + 1;
    try {
      await api.ygAdd(name: n, url: u, icon: _ygIcon, logo: lg, sort: sort);
      _ygName.clear();
      _ygUrl.clear();
      _ygLogo.clear();
      if (mounted) toast(context, 'App added');
    } catch (e) {
      if (mounted) toast(context, _err(e));
    }
    _loadYg();
  }

  Future<void> _ygEdit(Map<String, dynamic> a) async {
    final n = TextEditingController(text: a['name'] as String?), u = TextEditingController(text: a['url'] as String?);
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Edit app'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: n,
              decoration: const InputDecoration(labelText: 'App name'),
            ),
            _gap,
            TextField(
              controller: u,
              decoration: const InputDecoration(labelText: 'Link (https://…)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save')),
        ],
      ),
    );
    final name = n.text.trim(), url = u.text.trim();
    _later(n);
    _later(u);
    if (ok != true || !mounted) return;
    if (name.isEmpty || !validHttpUrl(url)) return toast(context, 'Write a name and a full https:// link');
    await _ygUpd(a['id'] as String, {'name': name, 'url': url}, 'Saved');
  }

  Future<void> _ygUpd(String id, Map<String, dynamic> patch, String? msg) async {
    try {
      await api.ygUpdate(id, patch);
      if (msg != null && mounted) toast(context, msg);
    } catch (e) {
      if (mounted) toast(context, _err(e));
    }
    _loadYg();
  }

  Future<void> _ygMove(int i, int d) async {
    final yg = _yg!;
    if (i + d < 0 || i + d >= yg.length) return;
    final a = yg[i], b = yg[i + d];
    final sa0 = (a['sort'] as num?)?.toInt() ?? 0, sb0 = (b['sort'] as num?)?.toInt() ?? 0;
    final sa = sa0 == sb0 ? i + 1 : sa0, sb = sa0 == sb0 ? i + 1 + d : sb0;
    try {
      await api.ygUpdate(a['id'] as String, {'sort': sb});
      await api.ygUpdate(b['id'] as String, {'sort': sa});
    } catch (e) {
      if (mounted) toast(context, _err(e));
    }
    _loadYg();
  }

  Future<void> _ygRemove(Map<String, dynamic> a) async {
    if (!await confirm(context, title: 'Remove app?', text: '“${a['name']}” disappears from the You tab.', ok: 'Remove')) return;
    try {
      await api.ygDelete(a['id'] as String);
      if (mounted) toast(context, 'Removed');
    } catch (e) {
      if (mounted) toast(context, _err(e));
    }
    _loadYg();
  }

  // ------------------------------------------------ UI
  Widget _card(String title, IconData icon, List<Widget> children, {String? note}) {
    final vc = context.vc;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(note, style: TextStyle(color: vc.muted, fontSize: 13)),
              ),
            _gap,
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _muted(String t) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(t, style: TextStyle(color: context.vc.muted)),
  );

  Widget _statsGrid() {
    final s = _stats;
    if (s == null) return _muted(_statsErr ?? 'Loading…');
    final nf = NumberFormat.decimalPattern();
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisExtent: 76,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [
        for (final (k, l) in AdminStats.cards)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(nf.format(s.n(k)), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                Text(
                  l,
                  style: TextStyle(color: context.vc.muted, fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _chart() {
    final s = _stats;
    if (s == null) return _muted(_statsErr ?? 'Loading…');
    final days = s.perDay;
    final max = days.fold<int>(1, (m, d) => [m, d.messages, d.signups].reduce((a, b) => a > b ? a : b));
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 120,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final d in days)
                Expanded(
                  child: Tooltip(
                    message: '${d.day}: ${d.messages} messages, ${d.signups} sign-ups',
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Container(height: 120 * d.messages / max, color: accent),
                        ),
                        Expanded(
                          child: Container(height: 120 * d.signups / max, color: context.vc.read),
                        ),
                        const SizedBox(width: 3),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Container(width: 10, height: 10, color: accent),
            const Text(' Messages   '),
            Container(width: 10, height: 10, color: context.vc.read),
            const Text(' Sign-ups'),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                s.timezone,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.vc.muted, fontSize: 12),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _userRow(AdminUser u) {
    final vc = context.vc;
    final me = u.id == widget.myId;
    final seen = u.lastSeen == null ? 'Never opened' : fmtLastSeen(u.lastSeen).replaceFirst(RegExp(r'^last seen ', caseSensitive: false), 'Seen ');
    Widget chip(String t, {Color? color}) => Container(
      margin: const EdgeInsets.only(right: 6, top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: (color ?? vc.muted).withValues(alpha: .14), borderRadius: BorderRadius.circular(10)),
      child: Text(t, style: TextStyle(fontSize: 11, color: color ?? vc.muted)),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(value: _selected.containsKey(u.id), onChanged: (v) => setState(() => v == true ? _selected[u.id] = u.label : _selected.remove(u.id))),
          Avatar(name: u.name, url: u.avatarPath == null ? null : api.avatarUrl(u.avatarPath!), id: u.id, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  u.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${u.label} · ${u.email} · $seen',
                  style: TextStyle(color: vc.muted, fontSize: 12),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Wrap(
                  children: [
                    if (u.isAdmin) chip('Admin', color: Theme.of(context).colorScheme.primary),
                    if (u.blocked) chip('Blocked${u.blockReason?.isNotEmpty == true ? ': ${u.blockReason}' : ''}', color: vc.danger),
                    if (u.devices > 0) chip('🔔 ${u.devices}'),
                    if (u.createdAt != null) chip('Joined ${DateFormat.yMMMd().format(u.createdAt!)}'),
                  ],
                ),
                if (!u.isAdmin && !me)
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(onPressed: () => _block(u, !u.blocked), child: Text(u.blocked ? 'Unblock' : 'Block')),
                      TextButton(
                        onPressed: () => _delete(u),
                        style: TextButton.styleFrom(foregroundColor: vc.danger),
                        child: const Text('Delete'),
                      ),
                    ],
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(me ? 'You' : 'Admin', style: TextStyle(color: vc.muted, fontSize: 12)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// One recent announcement with its Delete button.
  Widget _bcRow(Map<String, dynamic> b) {
    final vc = context.vc;
    return Padding(
      key: ValueKey('bc-${b['id']}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${b['title']}', style: const TextStyle(fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(
                  '${b['audience'] == 'all' ? 'All users' : 'Selected'} · ${fmtListTime(DateTime.tryParse('${b['created_at']}')?.toLocal())}',
                  style: TextStyle(color: vc.muted, fontSize: 12),
                ),
                const SizedBox(height: 2),
                Text('${b['body']}', maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Delete announcement',
            icon: Icon(Icons.delete_outline_rounded, color: vc.danger),
            onPressed: () => _deleteBc(b),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Vayro Admin', style: TextStyle(fontWeight: FontWeight.w600)),
        actions: [IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _reload)],
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.only(bottom: 32 + MediaQuery.viewPaddingOf(context).bottom),
          children: [
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: vc.read.withValues(alpha: .10), borderRadius: BorderRadius.circular(14)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.lock_outline_rounded, size: 20),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Privacy: $_noReadNote\n$_noReadNoteGu', style: const TextStyle(fontSize: 13))),
                ],
              ),
            ),
            _statsGrid(),
            _card('Users', Icons.people_outline_rounded, [
              TextField(
                controller: _search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: 'Search name, username or email',
                  suffixText: _selected.isEmpty ? null : '${_selected.length} selected',
                ),
                onSubmitted: (v) {
                  _q = v.trim();
                  _offset = 0;
                  _loadUsers();
                },
                onChanged: (v) {
                  if (v.isEmpty && _q.isNotEmpty) {
                    _q = '';
                    _offset = 0;
                    _loadUsers();
                  }
                },
              ),
              const SizedBox(height: 4),
              if (_loadingUsers && _users.isEmpty) _muted('Loading…'),
              if (_usersErr != null) _muted(_usersErr!),
              if (!_loadingUsers && _usersErr == null && _users.isEmpty) _muted(_q.isNotEmpty ? 'Nobody matches.' : 'No users yet.'),
              for (final u in _users) _userRow(u),
              if (_users.isNotEmpty)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: _offset == 0
                          ? null
                          : () {
                              _offset = (_offset - AdminApi.page).clamp(0, 1 << 30);
                              _loadUsers();
                            },
                      child: const Text('← Prev'),
                    ),
                    Flexible(
                      child: Text(pagerText(_offset, _users.length, _total), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    TextButton(
                      onPressed: _offset + _users.length >= _total
                          ? null
                          : () {
                              _offset += AdminApi.page;
                              _loadUsers();
                            },
                      child: const Text('Next →'),
                    ),
                  ],
                ),
            ]),
            _card('Announce as Vayro Official', Icons.campaign_outlined, note: 'Shows as a verified, read-only chat for users. Plain text, one-way.', [
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  const ButtonSegment(
                    value: 'all',
                    label: Text('All users', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  ButtonSegment(
                    value: 'selected',
                    label: Text('Selected (${_selected.length})', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ],
                selected: {_audience},
                onSelectionChanged: (v) => setState(() => _audience = v.first),
              ),
              _gap,
              TextField(
                controller: _title,
                maxLength: 80,
                decoration: const InputDecoration(labelText: 'Title', hintText: 'e.g. New feature'),
              ),
              _gap,
              TextField(
                controller: _body,
                maxLength: 1000,
                minLines: 3,
                maxLines: 8,
                keyboardType: TextInputType.multiline,
                decoration: const InputDecoration(labelText: 'Message', hintText: 'Plain text, max 1000 characters', alignLabelWithHint: true),
              ),
              _gap,
              FilledButton.icon(onPressed: _sending ? null : _send, icon: const Icon(Icons.send_rounded, size: 18), label: const Text('Send')),
              const SizedBox(height: 20),
              Text('Recent announcements', style: TextStyle(color: vc.muted, fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              if (_bcs == null) _muted(_bcErr ?? 'Loading…'),
              if (_bcs != null && _bcs!.isEmpty) _muted('None yet.'),
              for (final b in _bcs ?? const <Map<String, dynamic>>[]) _bcRow(b),
            ]),
            _card('Also from YG (app links)', Icons.apps_rounded, note: 'Round app icons at the bottom of the You tab. Changes show in the app the next time the You tab opens.', [
              TextField(
                controller: _ygName,
                maxLength: 40,
                decoration: const InputDecoration(labelText: 'App name', hintText: 'e.g. PDF Editor'),
              ),
              _gap,
              TextField(
                controller: _ygUrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Link', hintText: 'https://…'),
              ),
              _gap,
              DropdownButtonFormField<String>(
                initialValue: _ygIcon,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Icon'),
                items: [for (final i in ygIcons) DropdownMenuItem(value: i, child: Text(i))],
                onChanged: (v) => setState(() => _ygIcon = v ?? _ygIcon),
              ),
              _gap,
              TextField(
                controller: _ygLogo,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Logo link (optional)', hintText: 'Square PNG/JPG, https://…'),
              ),
              _gap,
              FilledButton.icon(onPressed: _ygAdd, icon: const Icon(Icons.add_rounded, size: 18), label: const Text('Add app')),
              const SizedBox(height: 8),
              if (_yg == null) _muted(_ygErr ?? 'Loading…'),
              if (_yg != null && _yg!.isEmpty) _muted('No apps yet. The section is hidden in the app.'),
              for (final (i, a) in (_yg ?? const <Map<String, dynamic>>[]).indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${a['name']}${a['enabled'] == true ? '' : ' (hidden)'}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text('${a['url']}\nIcon: ${a['icon']}${a['logo_url'] != null ? ' · has logo' : ''}', style: TextStyle(color: vc.muted, fontSize: 12)),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          IconButton(tooltip: 'Up', onPressed: i == 0 ? null : () => _ygMove(i, -1), icon: const Icon(Icons.arrow_upward_rounded, size: 20)),
                          IconButton(tooltip: 'Down', onPressed: i == _yg!.length - 1 ? null : () => _ygMove(i, 1), icon: const Icon(Icons.arrow_downward_rounded, size: 20)),
                          TextButton(onPressed: () => _ygEdit(a), child: const Text('Edit')),
                          TextButton(
                            onPressed: () => _ygUpd(a['id'] as String, {'enabled': a['enabled'] != true}, a['enabled'] == true ? 'Hidden' : 'Shown'),
                            child: Text(a['enabled'] == true ? 'Hide' : 'Show'),
                          ),
                          TextButton(
                            onPressed: () => _ygRemove(a),
                            style: TextButton.styleFrom(foregroundColor: vc.danger),
                            child: const Text('Remove'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ]),
            _card('Activity (14 days)', Icons.bar_chart_rounded, [_chart()]),
            _card('Audit log', Icons.shield_outlined, note: 'Every admin action is recorded here and cannot be edited.', [
              if (_audit == null) _muted(_auditErr ?? 'Loading…'),
              if (_audit != null && _audit!.isEmpty) _muted('No admin actions yet.'),
              for (final r in _audit ?? const <Map<String, dynamic>>[])
                () {
                  final (act, who, extra) = auditLine(r);
                  final at = DateTime.tryParse('${r['created_at']}')?.toLocal();
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('$act  $who', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text([if (extra.isNotEmpty) extra, '${at == null ? '' : fmtListTime(at)}${r['admin_id'] == widget.myId ? ' · by you' : ''}'].join('\n')),
                  );
                }(),
            ]),
          ],
        ),
      ),
    );
  }
}
