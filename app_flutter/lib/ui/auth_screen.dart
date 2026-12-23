import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import 'theme.dart';

/// What the sign-in screen needs; [VayroApp] in the app, a fake in tests.
abstract class AuthBackend {
  Future<String?> signIn(String email, String password);
  Future<String?> signUp(String email, String password);
  Future<String?> sendLoginCode(String email);
  Future<String?> verifyLoginCode(String email, String code);
}

class _AppAuth implements AuthBackend {
  _AppAuth(this.app);
  final VayroApp app;
  @override
  Future<String?> signIn(String e, String p) => app.signIn(e, p);
  @override
  Future<String?> signUp(String e, String p) => app.signUp(e, p);
  @override
  Future<String?> sendLoginCode(String e) => app.sendLoginCode(e);
  @override
  Future<String?> verifyLoginCode(String e, String c) => app.verifyLoginCode(e, c);
}

enum AuthMode { signin, signup, code }

/// Sign in / create account / email code (same three tabs and rules as the website).
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, this.backend});
  final AuthBackend? backend;
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _code = TextEditingController();
  AuthMode _mode = AuthMode.signin;
  bool get _signup => _mode == AuthMode.signup;

  /// Email the code was sent to: the screen shows the "Check your email" step.
  String? _codeSentTo;
  bool _agree = false;
  bool _busy = false;
  bool _hide = true;
  String? _msg;

  @override
  void dispose() {
    _email.dispose();
    _pass.dispose();
    _code.dispose();
    super.dispose();
  }

  AuthBackend get _api => widget.backend ?? _AppAuth(context.read<VayroApp>());

  Future<void> _submit() async {
    final email = _email.text.trim();
    if (email.isEmpty) return;
    if (_mode != AuthMode.code && _pass.text.isEmpty) return;
    if (_mode != AuthMode.signin && !_agree) {
      setState(() => _msg = t('Please read the privacy notice and tick “I agree” to continue.'));
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    final api = _api;
    final err = switch (_mode) {
      AuthMode.signup => await api.signUp(email, _pass.text),
      AuthMode.signin => await api.signIn(email, _pass.text),
      AuthMode.code => await api.sendLoginCode(email),
    };
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = err == null ? null : t(err);
      if (err == null && _mode == AuthMode.code) {
        _codeSentTo = email.toLowerCase();
        _code.clear();
      }
    });
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.isEmpty || _codeSentTo == null) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    final err = await _api.verifyLoginCode(_codeSentTo!, code);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = err == null ? null : t(err);
    });
  }

  Widget _codeStep(BuildContext context) {
    final vc = context.vc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.mark_email_read_rounded, size: 56),
        const SizedBox(height: 12),
        Text(
          t('Check your email'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          t('We sent a sign-in link and code to {email}. Tap the link, or type the code here.', {'email': _codeSentTo}),
          textAlign: TextAlign.center,
          style: TextStyle(color: vc.muted),
        ),
        const SizedBox(height: 20),
        TextField(
          key: const ValueKey('otp'),
          controller: _code,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          maxLength: 10,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, letterSpacing: 6),
          onSubmitted: (_) => _verify(),
          decoration: InputDecoration(hintText: '••••••', counterText: '', labelText: t('Code from email')),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _verify,
          child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : Text(t('Verify')),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy
              ? null
              : () => setState(() {
                  _codeSentTo = null;
                  _msg = null;
                }),
          child: Text(t('Back')),
        ),
        if (_msg != null) ...[
          const SizedBox(height: 12),
          Text(
            _msg!,
            textAlign: TextAlign.center,
            style: TextStyle(color: vc.danger),
          ),
        ],
      ],
    );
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
                child: _codeSentTo != null
                    ? _codeStep(context)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Icon(Icons.forum_rounded, size: 56),
                          const SizedBox(height: 12),
                          Text(
                            VayroConfig.appName,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineLarge?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            t('Private chat, beautifully simple.'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: vc.muted),
                          ),
                          const SizedBox(height: 20),
                          _perk(Icons.lock_rounded, t('End-to-end encrypted messages, media & calls')),
                          _perk(Icons.shield_rounded, t('No ads. No tracking. Media auto-deletes from the server')),
                          const SizedBox(height: 20),
                          SegmentedButton<AuthMode>(
                            showSelectedIcon: false,
                            segments: [
                              ButtonSegment(
                                value: AuthMode.signin,
                                label: Text(t('Sign in'), maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                              ButtonSegment(
                                value: AuthMode.signup,
                                label: Text(t('Create account'), maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                              ButtonSegment(
                                value: AuthMode.code,
                                label: Text(t('Email code'), maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                            ],
                            selected: {_mode},
                            onSelectionChanged: (s) => setState(() {
                              _mode = s.first;
                              _msg = null;
                            }),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: _email,
                            keyboardType: TextInputType.emailAddress,
                            autofillHints: const [AutofillHints.email],
                            autocorrect: false,
                            decoration: InputDecoration(hintText: t('Email')),
                          ),
                          if (_mode != AuthMode.code) ...[
                            const SizedBox(height: 12),
                            TextField(
                              controller: _pass,
                              obscureText: _hide,
                              autofillHints: [_signup ? AutofillHints.newPassword : AutofillHints.password],
                              onSubmitted: (_) => _submit(),
                              decoration: InputDecoration(
                                hintText: _signup ? t('Password (min 8 characters)') : t('Password'),
                                suffixIcon: IconButton(icon: Icon(_hide ? Icons.visibility_rounded : Icons.visibility_off_rounded), onPressed: () => setState(() => _hide = !_hide)),
                              ),
                            ),
                          ],
                          if (_mode != AuthMode.signin) ...[
                            const SizedBox(height: 12),
                            CheckboxListTile(
                              value: _agree,
                              onChanged: (v) => setState(() => _agree = v ?? false),
                              contentPadding: EdgeInsets.zero,
                              controlAffinity: ListTileControlAffinity.leading,
                              title: const Text('I agree to the privacy notice'),
                              subtitle: GestureDetector(
                                onTap: () => launchUrl(Uri.parse(VayroConfig.privacyUrl), mode: LaunchMode.externalApplication),
                                child: Text(
                                  'Read the privacy policy',
                                  style: TextStyle(decoration: TextDecoration.underline, color: vc.muted),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _busy ? null : _submit,
                            child: _busy
                                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                                : Text(switch (_mode) {
                                    AuthMode.signin => t('Sign in'),
                                    AuthMode.signup => t('Create account'),
                                    AuthMode.code => t('Email me a code'),
                                  }),
                          ),
                          if (_msg != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _msg!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: vc.danger),
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _perk(IconData icon, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Icon(icon, size: 16),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}
