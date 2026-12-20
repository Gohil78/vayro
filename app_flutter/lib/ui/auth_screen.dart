import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import 'theme.dart';

/// Email + password sign in / create account (same rules as the website).
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  bool _signup = false;
  bool _agree = false;
  bool _busy = false;
  bool _hide = true;
  String? _msg;

  @override
  void dispose() {
    _email.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _email.text.trim();
    if (email.isEmpty || _pass.text.isEmpty) return;
    if (_signup && !_agree) {
      setState(() => _msg = 'Please read the privacy notice and tick “I agree” to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    final app = context.read<VayroApp>();
    final err = _signup ? await app.signUp(email, _pass.text) : await app.signIn(email, _pass.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final vc = context.vc;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AutofillGroup(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Icon(Icons.forum_rounded, size: 56),
                  const SizedBox(height: 12),
                  Text(VayroConfig.appName, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineLarge?.copyWith(fontWeight: FontWeight.w700)),
                  Text('Private chat, beautifully simple.', textAlign: TextAlign.center, style: TextStyle(color: vc.muted)),
                  const SizedBox(height: 20),
                  _perk(Icons.lock_rounded, 'End-to-end encrypted messages, media & calls'),
                  _perk(Icons.shield_rounded, 'No ads. No tracking. Media auto-deletes from the server'),
                  const SizedBox(height: 20),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Sign in')),
                      ButtonSegment(value: true, label: Text('Create account')),
                    ],
                    selected: {_signup},
                    onSelectionChanged: (s) => setState(() {
                      _signup = s.first;
                      _msg = null;
                    }),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    autocorrect: false,
                    decoration: const InputDecoration(hintText: 'Email'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _pass,
                    obscureText: _hide,
                    autofillHints: [_signup ? AutofillHints.newPassword : AutofillHints.password],
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      hintText: _signup ? 'Password (at least 8 characters)' : 'Password',
                      suffixIcon: IconButton(icon: Icon(_hide ? Icons.visibility_rounded : Icons.visibility_off_rounded), onPressed: () => setState(() => _hide = !_hide)),
                    ),
                  ),
                  if (_signup) ...[
                    const SizedBox(height: 12),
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
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : Text(_signup ? t('Create account') : t('Sign in')),
                  ),
                  if (_msg != null) ...[
                    const SizedBox(height: 12),
                    Text(_msg!, textAlign: TextAlign.center, style: TextStyle(color: vc.danger)),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _perk(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [Icon(icon, size: 16), const SizedBox(width: 8), Expanded(child: Text(text))]),
      );
}
