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
      head(t('Privacy')),
      ListTile(
        leading: const Icon(Icons.visibility_off_outlined),
        title: Text(t('Hidden chats')),
        trailing: Text(lock == null ? t('Set PIN') : (lock.isPin ? t('PIN set — change') : t('Password set — change')), style: TextStyle(color: vc.muted, fontSize: 13)),
        onTap: () async {
          if (lock == null) {
            await setupHiddenLock(context, first: true);
          } else if (await unlockHiddenDialog(context) && context.mounted) {
            await setupHiddenLock(context);
          }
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
        subtitle: Text(t('For calls, big files and other features not in the app yet')),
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
  const StarredScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    final list = app.flags?.starredAll ?? const [];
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
