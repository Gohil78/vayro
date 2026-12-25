import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/privacy.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import 'hidden_chats.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/soft.dart';

/// Open the one-to-one chat with [uid], or send a request when their account
/// is private ("Request sent").
Future<void> messageOrRequest(BuildContext context, String uid) async {
  final app = context.read<VayroApp>();
  try {
    final reach = await app.requestContact(uid);
    if (!context.mounted) return;
    if (reach == ReachResult.blocked) return toast(context, t('You can’t message this person'));
    if (reach == ReachResult.pending) return toast(context, t('Request sent'));
    final cid = await app.startDirectChat(uid);
    final chat = cid == null ? null : app.chats[cid];
    if (!context.mounted) return;
    if (chat == null) return toast(context, t('Could not open the chat'));
    await openChat(context, chat, replace: true);
  } catch (e) {
    if (context.mounted) toast(context, e.toString());
  }
}

/// "Requests" in Chats: people who want to message my private account.
class RequestsScreen extends StatefulWidget {
  const RequestsScreen({super.key});
  @override
  State<RequestsScreen> createState() => _RequestsScreenState();
}

class _RequestsScreenState extends State<RequestsScreen> {
  final Set<String> _busy = {};

  Future<void> _answer(ContactRequest r, bool accept) async {
    final app = context.read<VayroApp>();
    setState(() => _busy.add(r.id));
    try {
      final cid = await app.answerRequest(r, accept);
      if (!mounted) return;
      toast(context, accept ? t('Request accepted') : t('Request declined'));
      final chat = cid == null ? null : app.chats[cid];
      if (chat != null) await openChat(context, chat);
    } catch (e) {
      if (mounted) toast(context, e.toString());
    } finally {
      if (mounted) setState(() => _busy.remove(r.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    final vc = context.vc;
    final incoming = app.incomingRequests;
    final sent = Privacy.sent(app.uid, app.contactRequests);
    // Same layout as the website's Requests sheet (js/app.js showRequests):
    // photo, name and @username, then Decline and Accept on the same line,
    // each person on a soft card.
    Widget head(String s) => SoftHeading(s, padding: const EdgeInsets.fromLTRB(4, 10, 4, 14));
    return Scaffold(
      appBar: softAppBar(context, t('Requests')),
      body: RefreshIndicator(
        onRefresh: app.loadContactRequests,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(18, 8, 18, 24), children: [
          if (incoming.isEmpty && sent.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 60, 14, 0),
              child: Column(children: [
                SoftIconWell(icon: Icons.person_add_alt_1_rounded, size: 64, color: vc.muted),
                const SizedBox(height: 14),
                Text(t('No requests. When someone asks to message your private account, it shows here.'), textAlign: TextAlign.center, style: TextStyle(color: vc.muted)),
              ]),
            ),
          if (incoming.isNotEmpty) head(t('Wants to message you')),
          for (final r in incoming)
            SoftRow(
              key: ValueKey('req-${r.id}'),
              leading: Avatar(name: app.nameOf(r.from), url: app.avatarUrl(app.profiles[r.from]), id: r.from, size: 44),
              title: Text(app.nameOf(r.from)),
              subtitle: app.profiles[r.from]?.username == null ? null : Text('@${app.profiles[r.from]!.username}'),
              trailing: _busy.contains(r.id)
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : Row(mainAxisSize: MainAxisSize.min, children: [
                      SoftPillButton(label: t('Decline'), color: vc.danger, onTap: () => _answer(r, false)),
                      const SizedBox(width: 10),
                      SoftPillButton(label: t('Accept'), filled: true, onTap: () => _answer(r, true)),
                    ]),
            ),
          if (sent.isNotEmpty) head(t('Sent')),
          for (final r in sent)
            SoftRow(
              leading: Avatar(name: app.nameOf(r.to), url: app.avatarUrl(app.profiles[r.to]), id: r.to, size: 44),
              title: Text(app.nameOf(r.to)),
              trailing: Text(t('Request sent'), style: TextStyle(color: vc.muted, fontSize: 13)),
            ),
        ]),
      ),
    );
  }
}
