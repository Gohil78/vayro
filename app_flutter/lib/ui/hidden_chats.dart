// Hidden chats: PIN / password lock (same format and table as the website),
// unlock dialog and the hidden chats list.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/biometric.dart';
import '../data/hidden_lock.dart';
import '../data/models.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import '../util/format.dart';
import 'chat_screen.dart';
import 'theme.dart';
import 'widgets/common.dart';

/// Opens a chat. A hidden (locked) chat asks for the fingerprint or the
/// PIN / password every time it is opened, from the chat list, a
/// notification, search, starred, calls or a profile. Only a chat opened
/// from the Hidden chats list (just unlocked) skips the second ask.
Future<void> openChat(BuildContext context, ChatSummary c, {bool replace = false, (String, Uint8List)? sendOnOpen, bool fromHiddenList = false}) async {
  final app = context.read<VayroApp>();
  if (app.prefOf(c.id).hidden && !(fromHiddenList && app.hiddenUnlocked)) {
    final ok = await unlockHiddenDialog(context, always: true);
    if (!ok || !context.mounted) return;
  }
  if (app.prefOf(c.id).markedUnread) app.setPref(c.id, {'marked_unread': false});
  final route = MaterialPageRoute<void>(builder: (_) => ChatScreen(chat: c, sendOnOpen: sendOnOpen));
  if (replace) {
    await Navigator.of(context).pushReplacement(route);
  } else {
    await Navigator.of(context).push(route);
  }
}

/// Create or change the hidden-chats PIN / password. True when saved.
Future<bool> setupHiddenLock(BuildContext context, {bool first = false}) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _LockSetup(first: first),
  );
  return r == true;
}

class _LockSetup extends StatefulWidget {
  const _LockSetup({required this.first});
  final bool first;
  @override
  State<_LockSetup> createState() => _LockSetupState();
}

class _LockSetupState extends State<_LockSetup> {
  late String _kind = context.read<VayroApp>().hiddenLock?.kind ?? 'pin';

  /// A lock already exists: changing it needs the current PIN / password,
  /// even when hidden chats are unlocked right now.
  late final bool _needOld = context.read<VayroApp>().hiddenLock != null;
  late final bool _oldIsPin = context.read<VayroApp>().hiddenLock?.isPin ?? true;
  final _old = TextEditingController();
  final _a = TextEditingController();
  final _b = TextEditingController();
  String? _msg;
  bool _busy = false;

  @override
  void dispose() {
    _old.dispose();
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final v = _a.text;
    final pin = _kind == 'pin';
    if (pin ? !HiddenLock.validPin(v) : !HiddenLock.validPassword(v)) {
      setState(() => _msg = pin ? t('Use 4 to 8 digits.') : t('Use at least 6 characters.'));
      return;
    }
    if (v != _b.text) {
      setState(() => _msg = t('The two entries do not match.'));
      return;
    }
    setState(() => _busy = true);
    final app = context.read<VayroApp>();
    if (_needOld) {
      if (_old.text.isEmpty) {
        setState(() {
          _busy = false;
          _msg = t('Enter your current PIN or password first.');
        });
        return;
      }
      final err = await app.unlockHidden(_old.text);
      if (!mounted) return;
      if (err != null) {
        _old.clear();
        setState(() {
          _busy = false;
          _msg = err == t('Wrong PIN or password') ? t('The current PIN or password is wrong.') : err;
        });
        return;
      }
    }
    await app.setHiddenLock(v, _kind);
    if (!mounted) return;
    toast(context, t('Hidden chats lock saved'));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final pin = _kind == 'pin';
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.lock_rounded, size: 34),
        const SizedBox(height: 8),
        Text(widget.first ? t('Lock your hidden chats') : t('Change hidden chats lock'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(t('Hidden chats disappear from your chat list. You will need this PIN or password to open them on any device.'),
            textAlign: TextAlign.center, style: TextStyle(color: context.vc.muted)),
        if (_needOld) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _old,
            obscureText: true,
            autofocus: true,
            keyboardType: _oldIsPin ? TextInputType.number : TextInputType.visiblePassword,
            inputFormatters: _oldIsPin ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)] : null,
            decoration: InputDecoration(hintText: _oldIsPin ? t('Current PIN') : t('Current password')),
          ),
        ],
        const SizedBox(height: 14),
        SegmentedButton<String>(
          segments: [ButtonSegment(value: 'pin', label: Text(t('PIN'))), ButtonSegment(value: 'password', label: Text(t('Password')))],
          selected: {_kind},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() {
            _kind = s.first;
            _msg = null;
          }),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _a,
          obscureText: true,
          autofocus: !_needOld,
          keyboardType: pin ? TextInputType.number : TextInputType.visiblePassword,
          inputFormatters: pin ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)] : null,
          decoration: InputDecoration(hintText: pin ? t('New PIN (4–8 digits)') : t('New password (at least 6 characters)')),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _b,
          obscureText: true,
          keyboardType: pin ? TextInputType.number : TextInputType.visiblePassword,
          inputFormatters: pin ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(8)] : null,
          decoration: InputDecoration(hintText: t('Repeat it')),
          onSubmitted: (_) => _save(),
        ),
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

/// Ask for the fingerprint or the PIN / password. True when unlocked (or
/// there is no lock at all). [always] asks even when hidden chats were
/// unlocked a moment ago (opening one hidden chat).
Future<bool> unlockHiddenDialog(BuildContext context, {bool always = false}) async {
  final app = context.read<VayroApp>();
  if (!always && app.hiddenUnlocked) return true;
  final bio = await Biometric.available();
  if (!context.mounted) return false;
  if (app.hiddenLock == null) {
    if (!bio) return true; // nothing to ask with
    final ok = await Biometric.authenticate(t('Unlock hidden chats'));
    if (ok) app.unlockHiddenBiometric();
    return ok;
  }
  final r = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (_) => _Unlock(biometric: bio));
  return r == true;
}

class _Unlock extends StatefulWidget {
  const _Unlock({this.biometric = false});
  final bool biometric;
  @override
  State<_Unlock> createState() => _UnlockState();
}

class _UnlockState extends State<_Unlock> {
  final _c = TextEditingController();
  String? _msg;
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // Fingerprint first (like WhatsApp's chat lock); the PIN field stays.
    if (widget.biometric) WidgetsBinding.instance.addPostFrameCallback((_) => _bio());
  }

  Future<void> _bio() async {
    if (_busy) return;
    final ok = await Biometric.authenticate(t('Unlock hidden chats'));
    if (!mounted || !ok) return;
    context.read<VayroApp>().unlockHiddenBiometric();
    Navigator.pop(context, true);
  }

  Future<void> _go() async {
    if (_busy) return;
    setState(() => _busy = true);
    final err = await context.read<VayroApp>().unlockHidden(_c.text);
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context, true);
      return;
    }
    HapticFeedback.heavyImpact();
    _c.clear();
    setState(() {
      _busy = false;
      _msg = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pin = context.read<VayroApp>().hiddenLock?.isPin ?? true;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Icon(Icons.lock_rounded, size: 34),
        const SizedBox(height: 8),
        Text(t('Hidden chats'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 14),
        TextField(
          controller: _c,
          obscureText: true,
          autofocus: true,
          textAlign: TextAlign.center,
          keyboardType: pin ? TextInputType.number : TextInputType.visiblePassword,
          style: const TextStyle(fontSize: 22, letterSpacing: 6),
          decoration: InputDecoration(hintText: pin ? '••••' : t('Password')),
          onSubmitted: (_) => _go(),
        ),
        if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!, textAlign: TextAlign.center, style: TextStyle(color: context.vc.danger))),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _busy ? null : _go,
          child: _busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)) : Text(t('Unlock')),
        ),
        if (widget.biometric) ...[
          const SizedBox(height: 6),
          TextButton.icon(onPressed: _busy ? null : _bio, icon: const Icon(Icons.fingerprint_rounded), label: Text(t('Use fingerprint'))),
        ],
      ]),
    );
  }
}

/// Unlock, then show the hidden chats.
Future<void> showHiddenChats(BuildContext context) async {
  if (!await unlockHiddenDialog(context) || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HiddenChatsScreen()));
}

class HiddenChatsScreen extends StatelessWidget {
  const HiddenChatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    final list = app.hiddenChats();
    if (app.hiddenLock != null && !app.hiddenUnlocked) {
      // Locked again (the app went to the background).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.of(context).maybePop();
      });
    }
    return Scaffold(
      appBar: AppBar(title: Row(children: [const Icon(Icons.visibility_off_outlined, size: 20), const SizedBox(width: 8), Text(t('Hidden chats'))])),
      body: ListView(children: [
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(t('No hidden chats. Press and hold a chat in the list and choose “Hide chat”.'), style: TextStyle(color: vc.muted)),
          ),
        for (final c in list)
          ListTile(
            leading: Avatar(name: app.chatName(c), url: c.isGroup ? null : app.avatarUrl(app.profiles[c.peerId]), id: c.isGroup ? c.id : c.peerId, group: c.isGroup, size: 44),
            title: Text(app.chatName(c), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(app.lastPreview(c), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: vc.muted)),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (c.unread > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(color: vc.badge, borderRadius: BorderRadius.circular(12)),
                  child: Text('${c.unread}', style: TextStyle(color: vc.badgeInk, fontSize: 12, fontWeight: FontWeight.w700)),
                )
              else
                Text(fmtListTime(c.lastMessageAt), style: TextStyle(color: vc.muted, fontSize: 12)),
              IconButton(
                tooltip: t('Unhide chat'),
                icon: const Icon(Icons.visibility_outlined),
                onPressed: () async {
                  await app.hideChat(c.id, false);
                  if (context.mounted) toast(context, t('Chat is visible again'));
                },
              ),
            ]),
            onTap: () => openChat(context, c, fromHiddenList: true),
          ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.password_rounded),
          title: Text(t('Change PIN / password')),
          onTap: () => setupHiddenLock(context),
        ),
      ]),
    );
  }
}
