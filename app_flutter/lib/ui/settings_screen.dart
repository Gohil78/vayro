import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../crypto/e2e.dart' as e2e;
import '../data/secure_store.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import '../push/notifier.dart';
import '../util/format.dart';
import 'hidden_chats.dart';
import 'profile_screen.dart';
import 'profile_setup_screen.dart';
import 'theme.dart';
import 'widgets/common.dart';

/// Settings as its own page (kept for links from other screens).
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(t('Settings'))), body: const SettingsBody());
}

/// Settings content, shown in the "You" tab (settingsContent on the web).
class SettingsBody extends StatelessWidget {
  const SettingsBody({super.key, this.bottomPadding = 16});
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final theme = context.watch<ValueNotifier<ThemeMode>>();
    final vc = context.vc;
    final p = app.profile;
    final jwk = app.crypto?.keyPair.publicJwk;
    final lock = app.hiddenLock;
    void edit() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ProfileSetupScreen(editing: true)));
    Widget head(String s) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
          child: Text(s, style: TextStyle(color: vc.muted, fontSize: 13, fontWeight: FontWeight.w600)),
        );
    return ListView(padding: EdgeInsets.only(bottom: bottomPadding), children: [
      ListTile(
        contentPadding: const EdgeInsets.all(16),
        leading: Avatar(name: p?.name ?? '', url: app.avatarUrl(p), id: p?.id, size: 64),
        title: Text(p?.name ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 18)),
        subtitle: Text('@${p?.username ?? ''}\n${p?.about ?? ''}', maxLines: 3, overflow: TextOverflow.ellipsis),
        isThreeLine: true,
        onTap: edit,
      ),
      ListTile(leading: const Icon(Icons.person_outline_rounded), title: Text(t('Edit profile')), onTap: edit),
      ListTile(
        leading: const Icon(Icons.star_border_rounded),
        title: Text(t('Starred messages')),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StarredScreen())),
      ),
      ListTile(
        leading: const Icon(Icons.lock_reset_rounded),
        title: Text(t('Change password')),
        subtitle: Text(app.me?.email ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: () => changePasswordSheet(context),
      ),
      head(t('Privacy')),
      ListTile(
        leading: const Icon(Icons.visibility_off_outlined),
        title: Text(t('Hidden chats')),
        trailing: Text(lock == null ? t('Set PIN') : (lock.isPin ? t('PIN set — change') : t('Password set — change')), style: TextStyle(color: vc.muted, fontSize: 13)),
        onTap: () async {
          // Changing an existing lock asks for the current PIN / password
          // inside the sheet (even when hidden chats are unlocked).
          await setupHiddenLock(context, first: lock == null);
        },
      ),
      ListTile(
        leading: const Icon(Icons.block_rounded),
        title: Text(t('Blocked contacts')),
        trailing: Text('${app.blocked.length}', style: TextStyle(color: vc.muted)),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BlockedScreen())),
      ),
      head(t('Notifications')),
      ListTile(
        leading: const Icon(Icons.notifications_outlined),
        title: Text(t('Notifications')),
        subtitle: Text(Notifier.pushActive ? t('On — messages arrive even when Vayro is closed') : t('Only while Vayro is running (push is not set up in this build)')),
      ),
      head(t('Appearance')),
      ListTile(
        leading: const Icon(Icons.dark_mode_outlined),
        title: Text(t('Theme')),
        trailing: DropdownButton<ThemeMode>(
          value: theme.value,
          underline: const SizedBox.shrink(),
          items: [
            DropdownMenuItem(value: ThemeMode.system, child: Text(t('System'))),
            DropdownMenuItem(value: ThemeMode.dark, child: Text(t('Dark'))),
            DropdownMenuItem(value: ThemeMode.light, child: Text(t('Light'))),
          ],
          onChanged: (m) {
            if (m == null) return;
            theme.value = m;
            SecureStore.write('vayro.theme', m.name);
          },
        ),
      ),
      ListTile(
        leading: const Icon(Icons.language_rounded),
        title: Text(t('Language')),
        trailing: Text(I18n.langName(), style: TextStyle(color: vc.muted)),
        onTap: () async {
          final code = await actionSheet<String>(context, header: t('Language'), [
            for (final l in langs) SheetAction(l.code, l.code == I18n.lang.value ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, l.name),
          ]);
          if (code != null) await I18n.setLang(code);
        },
      ),
      head(t('Storage & security')),
      if (jwk != null)
        ListTile(
          leading: const Icon(Icons.key_rounded),
          title: Text(t('This device’s key')),
          subtitle: Text(e2e.keyFingerprint(jwk), style: const TextStyle(fontFamily: 'monospace')),
        ),
      if (app.activeElsewhere)
        ListTile(
          leading: const Icon(Icons.devices_other_rounded),
          title: Text(t('Use this device')),
          subtitle: Text(t('Make this phone your active device (the other one stops receiving new messages)')),
          onTap: app.useThisDevice,
        ),
      ListTile(
        leading: const Icon(Icons.public_rounded),
        title: Text(t('Open Vayro on the website')),
        onTap: () => launchUrl(Uri.parse(VayroConfig.websiteUrl), mode: LaunchMode.externalApplication),
      ),
      ListTile(
        leading: const Icon(Icons.privacy_tip_outlined),
        title: Text(t('Privacy policy & grievance')),
        onTap: () => launchUrl(Uri.parse(VayroConfig.privacyUrl), mode: LaunchMode.externalApplication),
      ),
      const Divider(),
      ListTile(
        leading: Icon(Icons.logout_rounded, color: vc.danger),
        title: Text(t('Sign out'), style: TextStyle(color: vc.danger)),
        onTap: () async {
          final ok = await confirm(context,
              title: t('Sign out?'), text: t('Your encryption key stays on this phone, so you can read your chats again when you sign back in here.'), ok: t('Sign out'));
          if (ok && context.mounted) {
            Navigator.of(context).popUntil((r) => r.isFirst);
            await app.signOut();
          }
        },
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Text(t('Messages and files are end-to-end encrypted on your phone. The server only stores locked data.'), style: TextStyle(color: vc.muted, fontSize: 12)),
      ),
    ]);
  }
}

class BlockedScreen extends StatefulWidget {
  const BlockedScreen({super.key});
  @override
  State<BlockedScreen> createState() => _BlockedScreenState();
}

class _BlockedScreenState extends State<BlockedScreen> {
  @override
  void initState() {
    super.initState();
    final app = context.read<VayroApp>();
    for (final id in app.blocked.where((id) => !app.profiles.containsKey(id))) {
      app.refreshProfile(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final ids = app.blocked.toList();
    return Scaffold(
      appBar: AppBar(title: Text(t('Blocked contacts'))),
      body: ids.isEmpty
          ? Center(child: Text(t('No blocked contacts'), style: TextStyle(color: context.vc.muted)))
          : ListView(children: [
              for (final id in ids)
                ListTile(
                  leading: Avatar(name: app.nameOf(id), url: app.avatarUrl(app.profiles[id]), id: id, size: 42),
                  title: Text(app.nameOf(id)),
                  subtitle: app.profiles[id]?.username == null ? null : Text('@${app.profiles[id]!.username}'),
                  trailing: TextButton(
                    onPressed: () async {
                      final err = await app.setBlocked(id, false);
                      if (context.mounted) toast(context, err ?? t('{name} is unblocked', {'name': app.nameOf(id)}));
                    },
                    child: Text(t('Unblock')),
                  ),
                  onTap: () => openUserProfile(context, id),
                ),
            ]),
    );
  }
}

/// Starred messages (kept on this phone only, like the website).
class StarredScreen extends StatelessWidget {
  const StarredScreen({super.key, this.chatId});

  /// Only this chat's stars (chat menu → Starred messages).
  final String? chatId;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    final all = app.flags?.starredAll ?? const [];
    final list = chatId == null ? all : all.where((f) => f.chatId == chatId).toList();
    return Scaffold(
      appBar: AppBar(title: Text(t('Starred messages'))),
      body: list.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(t('Long-press any message and tap Star to keep it here. Stars stay on this device only.'), textAlign: TextAlign.center, style: TextStyle(color: vc.muted)),
              ),
            )
          : ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, _) => const Divider(),
              itemBuilder: (_, i) {
                final f = list[i];
                final c = app.chats[f.chatId];
                return ListTile(
                  leading: const Icon(Icons.star_rounded),
                  title: Text(f.snippet ?? '', maxLines: 3, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${app.nameOf(f.sender)}${c != null ? ' · ${app.chatName(c)}' : ''} · ${fmtListTime(parseTs(f.at))}', style: TextStyle(color: vc.muted, fontSize: 12)),
                  onTap: c == null ? null : () => openChat(context, c),
                );
              },
            ),
    );
  }
}


/// Change the account password: current password, new one twice.
Future<void> changePasswordSheet(BuildContext context) async {
  final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => const _ChangePassword());
  if (ok == true && context.mounted) toast(context, t('Password changed'));
}

class _ChangePassword extends StatefulWidget {
  const _ChangePassword();
  @override
  State<_ChangePassword> createState() => _ChangePasswordState();
}

class _ChangePasswordState extends State<_ChangePassword> {
  final _cur = TextEditingController();
  final _a = TextEditingController();
  final _b = TextEditingController();
  String? _msg;
  bool _busy = false;
  bool _show = false;

  @override
  void dispose() {
    _cur.dispose();
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_cur.text.isEmpty) {
      setState(() => _msg = t('Enter your current password.'));
      return;
    }
    if (_a.text.length < 8) {
      setState(() => _msg = t('Use at least 8 characters for your password.'));
      return;
    }
    if (_a.text != _b.text) {
      setState(() => _msg = t('The two entries do not match.'));
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    final err = await context.read<VayroApp>().changePassword(_cur.text, _a.text);
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _busy = false;
      _msg = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration deco(String hint) => InputDecoration(
          hintText: hint,
          suffixIcon: IconButton(
            icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined),
            onPressed: () => setState(() => _show = !_show),
          ),
        );
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.lock_reset_rounded, size: 34),
        const SizedBox(height: 8),
        Text(t('Change password'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 14),
        TextField(controller: _cur, obscureText: !_show, autofocus: true, autofillHints: const [AutofillHints.password], decoration: deco(t('Current password'))),
        const SizedBox(height: 10),
        TextField(controller: _a, obscureText: !_show, autofillHints: const [AutofillHints.newPassword], decoration: deco(t('New password (at least 8 characters)'))),
        const SizedBox(height: 10),
        TextField(controller: _b, obscureText: !_show, decoration: deco(t('Repeat it')), onSubmitted: (_) => _save()),
        if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!, style: TextStyle(color: context.vc.danger))),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : Text(t('Save')),
        ),
      ]),
    );
  }
}
