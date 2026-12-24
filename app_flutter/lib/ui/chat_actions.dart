// Long-press menu on a chat and the shared chat actions (port of
// chatActions / muteChat / clearChat / deleteChat / toggleBlock / report in
// js/app.js). Everything is saved to chat_prefs / blocks / reports, so the
// website shows the same state.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/models.dart';
import '../data/vayro_app.dart';
import '../i18n/i18n.dart';
import 'hidden_chats.dart';
import 'profile_screen.dart';
import 'widgets/common.dart';

enum _A { pin, fav, mute, unread, archive, hide, profile, block, clear, delete }

Future<void> showChatActions(BuildContext context, ChatSummary c) async {
  final app = context.read<VayroApp>();
  HapticFeedback.mediumImpact();
  final pf = app.prefOf(c.id);
  final hidden = pf.hidden;
  final unread = c.unread > 0 || pf.markedUnread;
  final blocked = !c.isGroup && app.isBlocked(c.peerId);
  final a = await actionSheet<_A>(context, header: app.chatName(c), [
    SheetAction(_A.pin, pf.pinnedAt != null ? Icons.push_pin_outlined : Icons.push_pin_rounded, pf.pinnedAt != null ? t('Unpin') : t('Pin')),
    SheetAction(_A.fav, app.isFavourite(c.id) ? Icons.favorite_rounded : Icons.favorite_border_rounded, app.isFavourite(c.id) ? t('Remove from Favourites') : t('Add to Favourites')),
    SheetAction(_A.mute, pf.muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, pf.muted ? t('Unmute') : t('Mute')),
    SheetAction(_A.unread, unread ? Icons.mark_chat_read_outlined : Icons.mark_chat_unread_outlined, unread ? t('Mark as read') : t('Mark as unread')),
    SheetAction(_A.archive, pf.archived ? Icons.unarchive_outlined : Icons.archive_outlined, pf.archived ? t('Unarchive') : t('Archive')),
    SheetAction(_A.hide, hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, hidden ? t('Unhide chat') : t('Hide chat')),
    SheetAction(_A.profile, c.isGroup ? Icons.groups_outlined : Icons.person_outline_rounded, c.isGroup ? t('Group info') : t('View profile')),
    if (!c.isGroup) SheetAction(_A.block, Icons.block_rounded, blocked ? t('Unblock') : t('Block')),
    SheetAction(_A.clear, Icons.cleaning_services_outlined, t('Clear chat'), danger: true),
    SheetAction(_A.delete, Icons.delete_outline_rounded, t('Delete chat'), danger: true),
  ]);
  if (a == null || !context.mounted) return;
  switch (a) {
    case _A.pin:
      final msg = await app.togglePin(c.id);
      if (msg != null && context.mounted) toast(context, msg);
    case _A.fav:
      final added = await app.toggleFavourite(c.id);
      if (context.mounted) toast(context, added ? t('Added to Favourites') : t('Removed from Favourites'));
    case _A.mute:
      await muteFlow(context, c.id);
    case _A.unread:
      await app.toggleUnread(c.id);
    case _A.archive:
      await app.setArchived(c.id, !pf.archived);
      if (context.mounted) toast(context, pf.archived ? t('Chat unarchived') : t('Chat archived'));
    case _A.hide:
      if (hidden) {
        await app.hideChat(c.id, false);
        if (context.mounted) toast(context, t('Chat is visible again'));
      } else {
        await hideFlow(context, c.id);
      }
    case _A.profile:
      await openProfile(context, c);
    case _A.block:
      await blockFlow(context, c.peerId!);
    case _A.clear:
      await clearFlow(context, c.id);
    case _A.delete:
      await deleteFlow(context, c.id);
  }
}

Future<void> muteFlow(BuildContext context, String chatId) async {
  final app = context.read<VayroApp>();
  if (app.prefOf(chatId).muted) {
    await app.unmuteChat(chatId);
    if (context.mounted) toast(context, t('Notifications on'));
    return;
  }
  final d = await actionSheet<int>(context, header: t('Mute notifications for…'), [
    SheetAction(1, Icons.schedule_rounded, t('8 hours')),
    SheetAction(2, Icons.date_range_rounded, t('1 week')),
    SheetAction(3, Icons.notifications_off_outlined, t('Always')),
  ]);
  if (d == null) return;
  await app.muteChat(chatId, switch (d) { 1 => const Duration(hours: 8), 2 => const Duration(days: 7), _ => null });
  if (context.mounted) toast(context, t('Muted'));
}

/// Hide a chat; the first time asks for a PIN / password.
Future<bool> hideFlow(BuildContext context, String chatId) async {
  final app = context.read<VayroApp>();
  if (app.hiddenLock == null) {
    final ok = await setupHiddenLock(context, first: true);
    if (!ok || !context.mounted) return false;
  }
  await app.hideChat(chatId, true);
  if (context.mounted) toast(context, t('Chat hidden. To open hidden chats: pull the chat list down, then press and hold the “Chats” title.'));
  return true;
}

Future<bool> clearFlow(BuildContext context, String chatId) async {
  final ok = await confirm(context,
      title: t('Clear this chat?'), text: t('Messages are removed from this chat on your devices. Other people still have them.'), ok: t('Clear chat'), danger: true);
  if (!ok || !context.mounted) return false;
  await context.read<VayroApp>().clearChat(chatId);
  if (context.mounted) toast(context, t('Chat cleared'));
  return true;
}

Future<bool> deleteFlow(BuildContext context, String chatId) async {
  final ok = await confirm(context,
      title: t('Delete this chat?'), text: t('The chat and its messages are removed from your list. It comes back if a new message arrives.'), ok: t('Delete chat'), danger: true);
  if (!ok || !context.mounted) return false;
  await context.read<VayroApp>().deleteChat(chatId);
  if (context.mounted) toast(context, t('Chat deleted'));
  return true;
}

Future<bool> blockFlow(BuildContext context, String other) async {
  final app = context.read<VayroApp>();
  final was = app.isBlocked(other);
  final name = app.nameOf(other);
  if (!was) {
    final ok = await confirm(context,
        title: t('Block {name}?', {'name': name}), text: t('Blocked contacts cannot call you or send you messages, and you cannot message them.'), ok: t('Block'), danger: true);
    if (!ok) return false;
  }
  final err = await app.setBlocked(other, !was);
  if (context.mounted) {
    toast(context, err ?? (!was ? t('{name} is blocked', {'name': name}) : t('{name} is unblocked', {'name': name})));
  }
  return err == null;
}

Future<void> reportFlow(BuildContext context, String other, String? chatId) async {
  final app = context.read<VayroApp>();
  final name = app.nameOf(other);
  final ctl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: Text(t('Report {name}?', {'name': name})),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(t('The Vayro team gets the name and your reason. Your messages stay encrypted and are not sent.')),
        const SizedBox(height: 12),
        TextField(controller: ctl, maxLines: 3, decoration: InputDecoration(hintText: t('Reason (optional)'))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(t('Cancel'))),
        TextButton(onPressed: () => Navigator.pop(c, true), child: Text(t('Report'))),
      ],
    ),
  );
  final reason = ctl.text;
  ctl.dispose();
  if (ok != true || !context.mounted) return;
  final err = await app.report(other, chatId, reason);
  if (!context.mounted) return;
  toast(context, err ?? t('Thanks — report sent'));
  if (err == null && !app.isBlocked(other)) await blockFlow(context, other);
}
