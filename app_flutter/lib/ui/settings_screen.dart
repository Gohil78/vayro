import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../crypto/e2e.dart' as e2e;
import '../data/secure_store.dart';
import '../data/vayro_app.dart';
import '../push/notifier.dart';
import 'theme.dart';
import 'widgets/common.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final theme = context.watch<ValueNotifier<ThemeMode>>();
    final vc = context.vc;
    final p = app.profile;
    final jwk = app.crypto?.keyPair.publicJwk;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(children: [
        ListTile(
          contentPadding: const EdgeInsets.all(16),
          leading: Avatar(name: p?.name ?? '', url: app.avatarUrl(p), id: p?.id, size: 56),
          title: Text(p?.name ?? '', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 18)),
          subtitle: Text('@${p?.username ?? ''}\n${p?.about ?? ''}'),
          isThreeLine: true,
        ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.dark_mode_outlined),
          title: const Text('Theme'),
          trailing: DropdownButton<ThemeMode>(
            value: theme.value,
            underline: const SizedBox.shrink(),
            items: const [
              DropdownMenuItem(value: ThemeMode.system, child: Text('System')),
              DropdownMenuItem(value: ThemeMode.dark, child: Text('Dark')),
              DropdownMenuItem(value: ThemeMode.light, child: Text('Light')),
            ],
            onChanged: (m) {
              if (m == null) return;
              theme.value = m;
              SecureStore.write('vayro.theme', m.name);
            },
          ),
        ),
        ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: const Text('Notifications'),
          subtitle: Text(Notifier.pushActive ? 'On — messages arrive even when Vayro is closed' : 'Only while Vayro is running (push is not set up in this build)'),
        ),
        if (jwk != null)
          ListTile(
            leading: const Icon(Icons.key_rounded),
            title: const Text('This device’s key'),
            subtitle: Text(e2e.keyFingerprint(jwk), style: const TextStyle(fontFamily: 'monospace')),
          ),
        if (app.activeElsewhere)
          ListTile(
            leading: const Icon(Icons.devices_other_rounded),
            title: const Text('Use this device'),
            subtitle: const Text('Make this phone your active device (the other one stops receiving new messages)'),
            onTap: app.useThisDevice,
          ),
        ListTile(
          leading: const Icon(Icons.public_rounded),
          title: const Text('Open Vayro on the website'),
          subtitle: const Text('For calls, groups, big files and other features not in the app yet'),
          onTap: () => launchUrl(Uri.parse(VayroConfig.websiteUrl), mode: LaunchMode.externalApplication),
        ),
        ListTile(
          leading: const Icon(Icons.privacy_tip_outlined),
          title: const Text('Privacy policy'),
          onTap: () => launchUrl(Uri.parse(VayroConfig.privacyUrl), mode: LaunchMode.externalApplication),
        ),
        const Divider(),
        ListTile(
          leading: Icon(Icons.logout_rounded, color: vc.danger),
          title: Text('Sign out', style: TextStyle(color: vc.danger)),
          onTap: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text('Sign out?'),
                content: const Text('Your encryption key stays on this phone, so you can read your chats again when you sign back in here.'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                  TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sign out')),
                ],
              ),
            );
            if (ok == true && context.mounted) {
              Navigator.of(context).popUntil((r) => r.isFirst);
              await app.signOut();
            }
          },
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text('Messages and files are end-to-end encrypted on your phone. The server only stores locked data.', style: TextStyle(color: vc.muted, fontSize: 12)),
        ),
      ]),
    );
  }
}
