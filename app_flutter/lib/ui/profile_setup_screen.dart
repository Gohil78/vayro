import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../data/vayro_app.dart';
import 'theme.dart';
import 'widgets/common.dart';

/// Username, name, about, optional photo and consent (renderProfileSetup on the web).
class ProfileSetupScreen extends StatefulWidget {
  const ProfileSetupScreen({super.key});
  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  late final TextEditingController _user;
  late final TextEditingController _name;
  late final TextEditingController _about;
  Uint8List? _avatar;
  bool _agree = false;
  bool _busy = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    final app = context.read<VayroApp>();
    final p = app.profile;
    final fromEmail = (app.me?.email ?? '').split('@').first.toLowerCase().replaceAll(RegExp('[^a-z0-9_]'), '');
    _user = TextEditingController(text: p?.username ?? (fromEmail.length > 20 ? fromEmail.substring(0, 20) : fromEmail));
    _name = TextEditingController(text: p?.displayName ?? '');
    _about = TextEditingController(text: p?.about ?? 'Hey there! I’m on Vayro');
    _agree = p?.raw['consent_at'] != null;
  }

  @override
  void dispose() {
    _user.dispose();
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 320, maxHeight: 320, imageQuality: 85);
    if (f == null) return;
    final b = await f.readAsBytes();
    setState(() => _avatar = b);
  }

  Future<void> _save() async {
    final app = context.read<VayroApp>();
    if (app.profile?.raw['consent_at'] == null && !_agree) {
      setState(() => _msg = 'Please tick “I agree” to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    final err = await app.saveProfile(username: _user.text, name: _name.text, about: _about.text, avatarJpeg: _avatar);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    final needConsent = app.profile?.raw['consent_at'] == null;
    return Scaffold(
      appBar: AppBar(title: const Text('Set up your profile'), actions: [TextButton(onPressed: app.signOut, child: const Text('Sign out'))]),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(24), children: [
          Text('People can find you by your username or email.', style: TextStyle(color: vc.muted)),
          const SizedBox(height: 20),
          Center(
            child: GestureDetector(
              onTap: _pick,
              child: Column(children: [
                _avatar != null
                    ? ClipOval(child: Image.memory(_avatar!, width: 96, height: 96, fit: BoxFit.cover))
                    : Avatar(name: _name.text.isEmpty ? _user.text : _name.text, url: app.avatarUrl(app.profile), id: app.me?.id, size: 96),
                const SizedBox(height: 6),
                Text('Add photo (optional)', style: TextStyle(color: vc.muted, fontSize: 12)),
              ]),
            ),
          ),
          const SizedBox(height: 20),
          TextField(controller: _user, autocorrect: false, decoration: const InputDecoration(labelText: 'Username', prefixText: '@')),
          const SizedBox(height: 12),
          TextField(controller: _name, maxLength: 40, decoration: const InputDecoration(labelText: 'Name')),
          TextField(controller: _about, maxLength: 140, decoration: const InputDecoration(labelText: 'About')),
          if (needConsent)
            CheckboxListTile(
              value: _agree,
              onChanged: (v) => setState(() => _agree = v ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('I agree to the privacy notice'),
              subtitle: GestureDetector(
                onTap: () => launchUrl(Uri.parse(VayroConfig.privacyUrl), mode: LaunchMode.externalApplication),
                child: Text('Read the privacy policy', style: TextStyle(decoration: TextDecoration.underline, color: vc.muted)),
              ),
            ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _busy ? null : _save, child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Continue')),
          if (_msg != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_msg!, style: TextStyle(color: vc.danger))),
        ]),
      ),
    );
  }
}
