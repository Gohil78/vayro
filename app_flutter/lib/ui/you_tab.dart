import 'dart:ui' as ui;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../crypto/e2e.dart' as e2e;
import '../data/media_store.dart';
import '../data/secure_store.dart';
import '../data/update_checker.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import '../push/notifier.dart';
import '../util/format.dart';
import 'admin_screen.dart';
import 'hidden_chats.dart';
import 'home_screen.dart' show ChatTile;
import 'pick_chats_screen.dart';
import 'profile_setup_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'whats_new_sheet.dart';
import 'update_card.dart';
import 'widgets/common.dart';

/// One row of the You tab (and of its search).
class YouItem {
  const YouItem({required this.icon, required this.label, required this.onTap, this.value, this.subtitle, this.badge = 0, this.external = false, this.danger = false});
  final IconData icon;
  final String label;
  final String? subtitle;
  final void Function(BuildContext context) onTap;
  final String? value;
  final int badge;
  final bool external;
  final bool danger;
}

void _push(BuildContext context, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

void _editProfile(BuildContext context) => _push(context, const ProfileSetupScreen(editing: true));

/// "Invite a friend": the phone's share sheet.
Future<void> inviteFriend(BuildContext context) async {
  final me = context.read<VayroApp>().profile;
  final user = me?.username;
  final text = t('Let’s chat on {app}: private, end-to-end encrypted chat. Get it here: {url}', {'app': 'Vayro', 'url': VayroConfig.downloadUrl}) +
      (user == null || user.isEmpty ? '' : '\n${t('My username: {name}', {'name': '@$user'})}');
  await SharePlus.instance.share(ShareParams(text: text, subject: 'Vayro'));
}

Future<void> _openUrl(BuildContext context, String url) async {
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((_) => false);
  if (!ok && context.mounted) toast(context, t('Could not open the link'));
}

/// The rows of the You tab, in cards (WhatsApp's iOS "You" screen, with only
/// what Vayro has).
List<List<YouItem>> youSections(BuildContext context, VayroApp app) {
  final archivedUnread = app.visibleChats(archived: true).where((c) => c.unread > 0).length;
  return [
    [
      YouItem(icon: Icons.star_border_rounded, label: t('Starred messages'), onTap: (c) => _push(c, const StarredScreen())),
      YouItem(icon: Icons.group_add_outlined, label: t('New group'), onTap: (c) => _push(c, const NewGroupScreen())),
      YouItem(icon: Icons.archive_outlined, label: t('Archived'), value: app.archivedCount > 0 ? '${app.archivedCount}' : null, onTap: (c) => _push(c, const ArchivedChatsScreen())),
      YouItem(icon: Icons.laptop_chromebook_outlined, label: t('Devices'), onTap: (c) => _push(c, const DevicesScreen())),
    ],
    [
      YouItem(icon: Icons.key_outlined, label: t('Account'), onTap: (c) => _push(c, const AccountScreen())),
      YouItem(icon: Icons.lock_outline_rounded, label: t('Privacy'), onTap: (c) => _push(c, const PrivacyScreen())),
      YouItem(icon: Icons.chat_bubble_outline_rounded, label: t('Chats'), badge: archivedUnread, onTap: (c) => _push(c, const ChatsSettingsScreen())),
      YouItem(icon: Icons.palette_outlined, label: t('Appearance'), onTap: (c) => _push(c, const AppearanceScreen())),
      YouItem(icon: Icons.notifications_none_rounded, label: t('Notifications'), onTap: (c) => _push(c, const NotificationsScreen())),
      YouItem(icon: Icons.swap_vert_rounded, label: t('Storage and data'), onTap: (c) => _push(c, const StorageScreen())),
    ],
    // Admins only (same check as the website: my_account_status.is_admin).
    if (app.isAdmin) [YouItem(icon: Icons.admin_panel_settings_outlined, label: t('Admin panel'), onTap: (c) => _push(c, const AdminScreen()))],
    [
      YouItem(icon: Icons.help_outline_rounded, label: t('Help and feedback'), onTap: (c) => _push(c, const HelpScreen())),
      YouItem(icon: Icons.favorite_border_rounded, label: t('Invite a friend'), onTap: inviteFriend),
    ],
  ];
}

/// The "You" tab: floating search button, share/edit pill, big photo with the
/// About text in a thought bubble, the name (collapses into the top bar when
/// scrolled), then rounded cards of rows and "Also from YG".
class YouTab extends StatefulWidget {
  const YouTab({super.key, this.bottomPadding = 16});
  final double bottomPadding;
  @override
  State<YouTab> createState() => _YouTabState();
}

class _YouTabState extends State<YouTab> {
  final _scroll = ScrollController();
  bool _collapsed = false;
  List<YgApp> _yg = VayroConfig.alsoFromYg;

  /// "Also from YG" list from the admin panel (table yg_apps). Keeps the
  /// built-in list when offline or the table is missing.
  Future<void> _loadYg() async {
    try {
      final rows = await context.read<VayroApp>().sb.from('yg_apps').select('name,url,icon,logo_url,sort').eq('enabled', true).order('sort').order('created_at');
      final list = [for (final r in rows) YgApp.fromRow(r)].whereType<YgApp>().toList();
      if (mounted) setState(() => _yg = list);
    } catch (_) {/* keep the built-in list */}
  }

  @override
  void initState() {
    super.initState();
    _loadYg();
    UpdateChecker.instance.check(); // at most every 6 h
    _scroll.addListener(() {
      final c = _scroll.offset > 250;
      if (c != _collapsed) setState(() => _collapsed = c);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _accountSheet(VayroApp app) async {
    final p = app.profile;
    final v = await actionSheet<String>(
      context,
      top: ListTile(
        leading: Avatar(name: p?.name ?? '', url: app.avatarUrl(p), id: p?.id, size: 44),
        title: Text(p?.name ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text([if ((p?.username ?? '').isNotEmpty) '@${p!.username}', app.me?.email ?? ''].where((s) => s.isNotEmpty).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.check_circle_rounded),
      ),
      [
        SheetAction('edit', Icons.edit_outlined, t('Edit profile')),
        SheetAction('out', Icons.logout_rounded, t('Sign out'), danger: true),
      ],
    );
    if (!mounted) return;
    if (v == 'edit') _editProfile(context);
    if (v == 'out') await signOutFlow(context);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    final ink = Theme.of(context).colorScheme.onSurface;
    final p = app.profile;
    final name = p?.name ?? '';
    final about = (p?.about ?? '').trim();
    final top = MediaQuery.paddingOf(context).top;
    final sections = youSections(context, app);

    return Scaffold(
      body: Stack(children: [
        CustomScrollView(controller: _scroll, slivers: [
          SliverToBoxAdapter(child: SizedBox(height: top + 70)),
          SliverToBoxAdapter(
            child: Column(children: [
              if (about.isNotEmpty) ThoughtBubble(text: about, onTap: () => _editProfile(context)) else const SizedBox(height: 12),
              GestureDetector(
                onTap: () => _editProfile(context),
                child: Avatar(name: name, url: app.avatarUrl(p), id: p?.id, size: 136),
              ),
              const SizedBox(height: 18),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _accountSheet(app),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -.5))),
                    const SizedBox(width: 4),
                    Icon(Icons.keyboard_arrow_down_rounded, size: 30, color: ink),
                  ]),
                ),
              ),
              if ((p?.username ?? '').isNotEmpty) Text('@${p!.username}', style: TextStyle(color: vc.muted, fontSize: 15)),
              const SizedBox(height: 18),
              const UpdateBanner(),
            ]),
          ),
          for (final s in sections) SliverToBoxAdapter(child: YouCard(items: s)),
          if (_yg.isNotEmpty) SliverToBoxAdapter(child: AlsoFromYgCard(apps: _yg, onOpen: (url) => _openUrl(context, url))),
          const SliverToBoxAdapter(child: UpdateCard()),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(32, 8, 32, 8),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.lock_outline_rounded, size: 13, color: vc.muted),
                const SizedBox(width: 4),
                Flexible(child: Text(t('Messages and files are end-to-end encrypted on your phone. The server only stores locked data.'), textAlign: TextAlign.center, style: TextStyle(color: vc.muted, fontSize: 12))),
              ]),
            ),
          ),
          SliverToBoxAdapter(child: SizedBox(height: widget.bottomPadding)),
        ]),
        // Top bar: fades in a frosted strip and the name once the header scrolls away.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: _TopBar(
            collapsed: _collapsed,
            name: name,
            onSearch: () => _push(context, const YouSearchScreen()),
            onShare: () => inviteFriend(context),
            onEdit: () => _editProfile(context),
          ),
        ),
      ]),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.collapsed, required this.name, required this.onSearch, required this.onShare, required this.onEdit});
  final bool collapsed;
  final String name;
  final VoidCallback onSearch, onShare, onEdit;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: collapsed ? 18 : 0, sigmaY: collapsed ? 18 : 0),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: EdgeInsets.fromLTRB(14, top + 8, 14, 8),
          color: collapsed ? bg.withValues(alpha: .72) : bg.withValues(alpha: 0),
          child: Row(children: [
            GlassCircleButton(icon: Icons.search_rounded, tooltip: t('Search'), onTap: onSearch),
            Expanded(
              child: AnimatedOpacity(
                opacity: collapsed ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: Text(name, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            ),
            GlassPill(children: [
              IconButton(tooltip: t('Invite a friend'), icon: const Icon(Icons.ios_share_rounded), onPressed: onShare),
              IconButton(tooltip: t('Edit profile'), icon: const Icon(Icons.edit_outlined), onPressed: onEdit),
            ]),
          ]),
        ),
      ),
    );
  }
}

BoxDecoration _glass(BuildContext context, {required BorderRadius radius}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return BoxDecoration(
    borderRadius: radius,
    color: dark ? const Color(0xFF1C1C1E) : Colors.white,
    border: Border.all(color: dark ? const Color(0x24FFFFFF) : const Color(0x0F000000)),
    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? .45 : .08), blurRadius: 18, offset: const Offset(0, 4))],
  );
}

/// Floating round button (top-left search).
class GlassCircleButton extends StatelessWidget {
  const GlassCircleButton({super.key, required this.icon, required this.onTap, this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  @override
  Widget build(BuildContext context) => Container(
        width: 50,
        height: 50,
        decoration: _glass(context, radius: BorderRadius.circular(25)),
        child: IconButton(tooltip: tooltip, icon: Icon(icon, size: 26), onPressed: onTap),
      );
}

/// Floating pill holding a few icon buttons (top-right).
class GlassPill extends StatelessWidget {
  const GlassPill({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: _glass(context, radius: BorderRadius.circular(25)),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      );
}

/// The About text in a thought bubble above the photo.
class ThoughtBubble extends StatelessWidget {
  const ThoughtBubble({super.key, required this.text, this.onTap});
  final String text;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final deco = _glass(context, radius: BorderRadius.circular(24));
    Widget dot(double s) => Container(width: s, height: s, decoration: deco.copyWith(borderRadius: BorderRadius.circular(s)));
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            decoration: deco,
            child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
          ),
          Transform.translate(
            offset: const Offset(-34, 0),
            child: Column(children: [const SizedBox(height: 3), dot(13), const SizedBox(height: 3), Padding(padding: const EdgeInsets.only(left: 14), child: dot(7))]),
          ),
          const SizedBox(height: 2),
        ]),
      ),
    );
  }
}

/// A rounded card of rows with inset dividers.
class YouCard extends StatelessWidget {
  const YouCard({super.key, required this.items});
  final List<YouItem> items;
  @override
  Widget build(BuildContext context) {
    final card = Theme.of(context).colorScheme.surfaceContainerHigh;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(26),
        border: dark ? Border.all(color: const Color(0x14FFFFFF)) : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const Divider(indent: 60, endIndent: 16, height: 1),
          YouRow(item: items[i]),
        ],
      ]),
    );
  }
}

class YouRow extends StatelessWidget {
  const YouRow({super.key, required this.item});
  final YouItem item;
  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    final ink = item.danger ? vc.danger : Theme.of(context).colorScheme.onSurface;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        item.onTap(context);
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 14, 10),
          child: Row(children: [
            Icon(item.icon, size: 26, color: ink),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.label, style: TextStyle(fontSize: 17, color: ink)),
                if (item.subtitle != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(item.subtitle!, style: TextStyle(color: vc.muted, fontSize: 13, fontFamily: item.icon == Icons.key_rounded ? 'monospace' : null))),
              ]),
            ),
            if (item.value != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Padding(padding: const EdgeInsets.only(left: 8), child: Text(item.value!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: vc.muted, fontSize: 16))),
              ),
            if (item.badge > 0)
              Container(
                margin: const EdgeInsets.only(left: 8),
                constraints: const BoxConstraints(minWidth: 26),
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 7),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: vc.muted, borderRadius: BorderRadius.circular(13)),
                child: Text(item.badge > 99 ? '99+' : '${item.badge}', style: TextStyle(color: Theme.of(context).colorScheme.surface, fontWeight: FontWeight.w700, fontSize: 13)),
              ),
            const SizedBox(width: 6),
            Icon(item.external ? Icons.north_east_rounded : Icons.chevron_right_rounded, color: vc.muted, size: item.external ? 20 : 24),
          ]),
        ),
      ),
    );
  }
}

/// "Also from YG": round icons with labels that open links in the browser.
/// Edit the list in lib/config.dart (VayroConfig.alsoFromYg).
class AlsoFromYgCard extends StatelessWidget {
  const AlsoFromYgCard({super.key, required this.apps, required this.onOpen});
  final List<YgApp> apps;
  final void Function(String url) onOpen;
  @override
  Widget build(BuildContext context) {
    if (apps.isEmpty) return const SizedBox.shrink();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final circle = context.vc.field;
    final ink = Theme.of(context).colorScheme.onSurface;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 14),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(26),
        border: dark ? Border.all(color: const Color(0x14FFFFFF)) : null,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text(t('Also from {name}', {'name': 'YG'}), style: const TextStyle(fontSize: 17))),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final a in apps)
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => onOpen(a.url),
                child: SizedBox(
                  width: 84,
                  child: Column(children: [
                    const SizedBox(height: 4),
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(color: circle, shape: BoxShape.circle),
                      clipBehavior: Clip.antiAlias,
                      alignment: Alignment.center,
                      child: a.logoUrl == null
                          ? Icon(a.icon, size: 28, color: ink)
                          : Image.network(a.logoUrl!, width: 56, height: 56, fit: BoxFit.cover, errorBuilder: (_, _, _) => Icon(a.icon, size: 28, color: ink)),
                    ),
                    const SizedBox(height: 8),
                    Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14)),
                    const SizedBox(height: 4),
                  ]),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ sub-pages

class _Page extends StatelessWidget {
  const _Page({required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
        body: ListView(padding: const EdgeInsets.only(top: 4, bottom: 24), children: children),
      );
}

Widget _note(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 12),
      child: Text(text, style: TextStyle(color: context.vc.muted, fontSize: 13)),
    );

/// Search the rows of the You tab.
class YouSearchScreen extends StatefulWidget {
  const YouSearchScreen({super.key});
  @override
  State<YouSearchScreen> createState() => _YouSearchScreenState();
}

class _YouSearchScreenState extends State<YouSearchScreen> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final extra = <YouItem>[
      YouItem(icon: Icons.edit_outlined, label: t('Edit profile'), onTap: _editProfile),
      YouItem(icon: Icons.lock_reset_rounded, label: t('Change password'), onTap: changePasswordSheet),
      YouItem(icon: Icons.block_rounded, label: t('Blocked contacts'), onTap: (c) => _push(c, const BlockedScreen())),
      YouItem(icon: Icons.visibility_off_outlined, label: t('Hidden chats'), onTap: (c) => _push(c, const ChatsSettingsScreen())),
      YouItem(icon: Icons.dark_mode_outlined, label: t('Theme'), onTap: (c) => _push(c, const AppearanceScreen())),
      YouItem(icon: Icons.language_rounded, label: t('Language'), onTap: (c) => _push(c, const AppearanceScreen())),
      YouItem(icon: Icons.privacy_tip_outlined, label: t('Privacy policy & grievance'), external: true, onTap: (c) => _openUrl(c, VayroConfig.privacyUrl)),
      YouItem(icon: Icons.logout_rounded, label: t('Sign out'), danger: true, onTap: signOutFlow),
    ];
    final all = [...youSections(context, app).expand((s) => s), ...extra];
    final q = _q.toLowerCase();
    final hits = q.isEmpty ? all : all.where((i) => i.label.toLowerCase().contains(q)).toList();
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          autofocus: true,
          onChanged: (v) => setState(() => _q = v.trim()),
          decoration: InputDecoration(hintText: t('Search'), prefixIcon: const Icon(Icons.search_rounded), isDense: true),
        ),
        actions: const [SizedBox(width: 12)],
      ),
      body: ListView(children: [
        if (hits.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(t('No results'), style: TextStyle(color: context.vc.muted)))),
        if (hits.isNotEmpty) YouCard(items: hits),
      ]),
    );
  }
}

Future<void> signOutFlow(BuildContext context) async {
  final app = context.read<VayroApp>();
  final ok = await confirm(context, title: t('Sign out?'), text: t('Your encryption key stays on this phone, so you can read your chats again when you sign back in here.'), ok: t('Sign out'));
  if (ok && context.mounted) {
    Navigator.of(context).popUntil((r) => r.isFirst);
    await app.signOut();
  }
}

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    return _Page(title: t('Account'), children: [
      YouCard(items: [
        YouItem(icon: Icons.mail_outline_rounded, label: app.me?.email ?? '', onTap: (_) {}),
        YouItem(icon: Icons.edit_outlined, label: t('Edit profile'), onTap: _editProfile),
        YouItem(icon: Icons.lock_reset_rounded, label: t('Change password'), onTap: changePasswordSheet),
      ]),
      YouCard(items: [
        YouItem(
          icon: app.isPrivateAccount ? Icons.lock_outline_rounded : Icons.public_rounded,
          label: t('Account privacy'),
          subtitle: app.privacyReady ? null : t('Available after the next server update.'),
          value: app.isPrivateAccount ? t('Private') : t('Public'),
          onTap: (c) {
            if (app.privacyReady) accountPrivacySheet(c);
          },
        ),
      ]),
      _note(context, app.isPrivateAccount
          ? t('Private: new people send a request first. Your photo, About and status stay hidden until you accept.')
          : t('Public: anyone who finds your username can message you.')),
      YouCard(items: [
        YouItem(icon: Icons.download_rounded, label: t('Download my data'), onTap: exportDataFlow),
        YouItem(icon: Icons.delete_forever_outlined, label: t('Delete my account and all data'), danger: true, onTap: deleteAccountFlow),
      ]),
      YouCard(items: [YouItem(icon: Icons.logout_rounded, label: t('Sign out'), danger: true, onTap: signOutFlow)]),
    ]);
  }
}

/// "Download my data": the same JSON as the website, shared with the phone's share sheet.
Future<void> exportDataFlow(BuildContext context) async {
  final app = context.read<VayroApp>();
  toast(context, t('Preparing your data…'));
  try {
    final json = await app.exportDataJson();
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/vayro-my-data-${DateTime.now().toIso8601String().substring(0, 10)}.json');
    await f.writeAsString(json, flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/json')], subject: 'Vayro data'));
  } catch (e) {
    if (context.mounted) toast(context, t('Export failed: {e}', {'e': '$e'}));
  }
}

/// Delete the account and all data, after typing DELETE (like the website).
Future<void> deleteAccountFlow(BuildContext context) async {
  final app = context.read<VayroApp>();
  final ctl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        scrollable: true,
        title: Text(t('Delete account and all data?')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t('This permanently deletes your profile, your keys, every message you sent, your reactions and all files you uploaded. It cannot be undone. Type DELETE to confirm. · આ પાછું લાવી શકાશે નહીં.')),
          const SizedBox(height: 12),
          TextField(controller: ctl, autofocus: true, onChanged: (_) => setS(() {}), decoration: const InputDecoration(hintText: 'DELETE')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(t('Cancel'))),
          TextButton(
            onPressed: ctl.text.trim() == 'DELETE' ? () => Navigator.pop(c, true) : null,
            child: Text(t('Delete forever'), style: TextStyle(color: ctl.text.trim() == 'DELETE' ? context.vc.danger : null)),
          ),
        ],
      ),
    ),
  );
  ctl.dispose();
  if (ok != true || !context.mounted) return;
  toast(context, t('Deleting…'));
  try {
    Navigator.of(context).popUntil((r) => r.isFirst);
    await app.deleteAccount();
  } catch (e) {
    if (context.mounted) toast(context, t('Delete failed: {e}', {'e': '$e'}));
  }
}

class PrivacyScreen extends StatelessWidget {
  const PrivacyScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    return _Page(title: t('Privacy'), children: [
      YouCard(items: [
        YouItem(icon: Icons.block_rounded, label: t('Blocked contacts'), value: '${app.blocked.length}', onTap: (c) => _push(c, const BlockedScreen())),
        YouItem(icon: Icons.visibility_off_outlined, label: t('Hidden chats'), onTap: (c) => _push(c, const ChatsSettingsScreen())),
      ]),
      YouCard(items: [
        YouItem(icon: Icons.privacy_tip_outlined, label: t('Privacy policy & grievance'), external: true, onTap: (c) => _openUrl(c, VayroConfig.privacyUrl)),
      ]),
      _note(context, t('Messages and files are end-to-end encrypted on your phone. The server only stores locked data.')),
    ]);
  }
}

class ChatsSettingsScreen extends StatelessWidget {
  const ChatsSettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final lock = app.hiddenLock;
    return _Page(title: t('Chats'), children: [
      YouCard(items: [
        YouItem(icon: Icons.archive_outlined, label: t('Archived'), value: '${app.archivedCount}', onTap: (c) => _push(c, const ArchivedChatsScreen())),
        YouItem(
          icon: Icons.visibility_off_outlined,
          label: t('Hidden chats'),
          value: lock == null ? t('Set PIN') : (lock.isPin ? t('PIN set — change') : t('Password set — change')),
          // Changing an existing lock asks for the current PIN / password in the sheet.
          onTap: (c) => setupHiddenLock(c, first: lock == null),
        ),
      ]),
      _note(context, t('To open hidden chats: pull the chat list down, then press and hold the “Chats” title.')),
    ]);
  }
}

class ArchivedChatsScreen extends StatelessWidget {
  const ArchivedChatsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final list = app.visibleChats(archived: true);
    return Scaffold(
      appBar: AppBar(title: Text(t('Archived'))),
      body: list.isEmpty
          ? Center(child: Text(t('No chats match.'), style: TextStyle(color: context.vc.muted)))
          : ListView.builder(itemCount: list.length, itemBuilder: (_, i) => ChatTile(chat: list[i], onTap: () => openChat(context, list[i]))),
    );
  }
}

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ValueNotifier<ThemeMode>>();
    void setMode(ThemeMode m) {
      theme.value = m;
      SecureStore.write('vayro.theme', m.name);
    }

    YouItem mode(ThemeMode m, String label, IconData icon) => YouItem(
          icon: icon,
          label: label,
          value: theme.value == m ? '✓' : null,
          onTap: (_) => setMode(m),
        );
    return ValueListenableBuilder<String>(
      valueListenable: I18n.lang,
      builder: (context, code, _) => _Page(title: t('Appearance'), children: [
        Padding(padding: const EdgeInsets.fromLTRB(28, 8, 28, 0), child: Text(t('Theme'), style: TextStyle(color: context.vc.muted, fontWeight: FontWeight.w600))),
        YouCard(items: [
          mode(ThemeMode.system, t('System'), Icons.brightness_auto_outlined),
          mode(ThemeMode.dark, t('Dark'), Icons.dark_mode_outlined),
          mode(ThemeMode.light, t('Light'), Icons.light_mode_outlined),
        ]),
        Padding(padding: const EdgeInsets.fromLTRB(28, 8, 28, 0), child: Text(t('Language'), style: TextStyle(color: context.vc.muted, fontWeight: FontWeight.w600))),
        YouCard(items: [
          for (final l in langs) YouItem(icon: Icons.language_rounded, label: l.name, value: l.code == code ? '✓' : null, onTap: (_) => I18n.setLang(l.code)),
        ]),
      ]),
    );
  }
}

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context) => _Page(title: t('Notifications'), children: [
        YouCard(items: [
          YouItem(
            icon: Notifier.pushActive ? Icons.notifications_active_outlined : Icons.notifications_paused_outlined,
            label: t('Notifications'),
            subtitle: Notifier.pushActive ? t('On — messages arrive even when Vayro is closed') : t('Only while Vayro is running (push is not set up in this build)'),
            onTap: (_) {},
          ),
        ]),
        _note(context, t('To mute one chat, press and hold it in the chat list and choose Mute.')),
      ]);
}

class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key});
  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  int? _used;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final n = await MediaStore.usedBytes().catchError((_) => 0);
    if (mounted) setState(() => _used = n);
  }

  @override
  Widget build(BuildContext context) => _Page(title: t('Storage and data'), children: [
        YouCard(items: [
          YouItem(icon: Icons.folder_outlined, label: t('Downloaded files on this phone'), value: _used == null ? '…' : fmtSize(_used), onTap: (_) {}),
          YouItem(
            icon: Icons.delete_outline_rounded,
            label: t('Clear downloaded files'),
            danger: true,
            onTap: (c) async {
              final ok = await confirm(c, title: t('Clear downloaded files?'), text: t('Photos and files you opened are removed from this phone. Files still on the server can be downloaded again.'), ok: t('Clear'), danger: true);
              if (!ok) return;
              await MediaStore.clearAll();
              await _load();
              if (c.mounted) toast(c, t('Done'));
            },
          ),
        ]),
        _note(context, t('Files up to {mb} MB can be sent. Files up to {auto} MB download automatically.', {'mb': VayroConfig.maxUploadMb, 'auto': VayroConfig.autoDownloadBytes ~/ (1024 * 1024)})),
      ]);
}

class DevicesScreen extends StatelessWidget {
  const DevicesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final jwk = app.crypto?.keyPair.publicJwk;
    return _Page(title: t('Devices'), children: [
      YouCard(items: [
        if (jwk != null) YouItem(icon: Icons.key_rounded, label: t('This device’s key'), subtitle: e2e.keyFingerprint(jwk), onTap: (_) {}),
        if (app.activeElsewhere) YouItem(icon: Icons.devices_other_rounded, label: t('Use this device'), onTap: (_) => app.useThisDevice()),
        YouItem(icon: Icons.public_rounded, label: t('Open Vayro on the website'), external: true, onTap: (c) => _openUrl(c, VayroConfig.websiteUrl)),
      ]),
      _note(context, t('{app} works on one device at a time.', {'app': 'Vayro'})),
    ]);
  }
}

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});
  @override
  Widget build(BuildContext context) {
    context.watch<UpdateChecker>();
    return _Page(title: t('Help and feedback'), children: [
        YouCard(items: [
          YouItem(icon: Icons.public_rounded, label: t('Open Vayro on the website'), external: true, onTap: (c) => _openUrl(c, VayroConfig.websiteUrl)),
          YouItem(icon: Icons.privacy_tip_outlined, label: t('Privacy policy & grievance'), external: true, onTap: (c) => _openUrl(c, VayroConfig.privacyUrl)),
          YouItem(
            icon: Icons.system_update_rounded,
            label: t('Check for updates'),
            value: UpdateChecker.instance.installed == null ? null : 'v${UpdateChecker.instance.installed}',
            badge: UpdateChecker.instance.hasUpdate ? 1 : 0,
            onTap: checkForUpdates,
          ),
          YouItem(icon: Icons.auto_awesome_rounded, label: t("What's new"), onTap: openWhatsNew),
        ]),
        _note(context, t('For files over 50 MB (sent phone to phone), use the website for now.')),
      ]);
  }
}

/// Settings > Account > Account privacy: Public / Private.
Future<void> accountPrivacySheet(BuildContext context) async {
  final app = context.read<VayroApp>();
  final v = await actionSheet<bool>(context, header: t('Account privacy'), [
    SheetAction(false, !app.isPrivateAccount ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, t('Public')),
    SheetAction(true, app.isPrivateAccount ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, t('Private')),
  ]);
  if (v == null || v == app.isPrivateAccount) return;
  try {
    await app.setPrivateAccount(v);
    if (context.mounted) toast(context, v ? t('Your account is now private') : t('Your account is now public'));
  } catch (e) {
    if (context.mounted) toast(context, e.toString());
  }
}
