// Handles FCM pushes when the app is closed or in the background.
//
// The `push-message` Edge Function (supabase/functions/push-message) sends a
// push with a NOTIFICATION part ("Sender" / "New message", so Android shows it
// even if this code can't run) and a DATA part {type, chat, msg, kind, title,
// body, tag}. The older `push` function sends DATA-only {type, title, body,
// chat, tag} (never message text). Here the phone
// signs in with its saved session, fetches the new message, DECRYPTS it with
// this device's key and shows "Sender: text" like WhatsApp. If anything fails
// it falls back to "<title>: New message". Muted chats are skipped, hidden
// chats show only "Vayro: New message", blocked senders are skipped — like
// VayroMessagingService.java / sw.js on the old app and the website.
import 'dart:convert';
import 'dart:ui';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase/supabase.dart';

import '../config.dart';
import '../data/message_crypto.dart';
import '../data/secure_store.dart';
import 'notifier.dart';

@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  DartPluginRegistrant.ensureInitialized();
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
  } catch (_) {}
  // Android already showed the push's own notification ("New message"):
  // replace it quietly with the decrypted one.
  await handlePushData(message.data, systemShown: message.notification != null);
}

Future<void> _queue = Future.value();

/// Shared by the background handler. Never throws. Pushes are handled one at a
/// time so two pushes for the same message never notify twice.
Future<void> handlePushData(Map<String, dynamic> data, {bool systemShown = false}) {
  final next = _queue.then((_) => _handle(data, systemShown));
  _queue = next.catchError((_) {});
  return next;
}

Future<void> _handle(Map<String, dynamic> data, bool systemShown) async {
  final type = (data['type'] as String?) ?? 'message';
  final chat = (data['chat'] as String?) ?? '';
  final title = (data['title'] as String?)?.trim();
  try {
    await Notifier.init();
    final np = await Notifier.notifyPrefs();
    final hiddenLocal = np['hidden']!.contains(chat);
    if (type == 'call') {
      // The `push` function sends {type:'call', title: caller, body:
      // 'Incoming voice call' | 'Incoming video call', chat}. Ring like a phone.
      final body = (data['body'] as String?) ?? '';
      await Notifier.showIncomingCall(
        chatId: chat,
        title: hiddenLocal ? 'Vayro' : (title?.isNotEmpty == true ? title! : 'Vayro'),
        body: body.toLowerCase().contains('video') ? 'Incoming video call' : 'Incoming voice call',
      );
      return;
    }
    if (type == 'request') {
      // 1.0.19: a contact request. Android already showed the push's own
      // notification when the app was closed; otherwise show it here.
      if (!systemShown) {
        await Notifier.showSimple(chatId: Notifier.requestsPayload, title: title?.isNotEmpty == true ? title! : 'Vayro', body: (data['body'] as String?) ?? 'wants to message you');
      }
      return;
    }
    if (type != 'message' && type != 'file') {
      // announcements and anything else: show what the server sent
      await Notifier.showSimple(chatId: chat, title: title?.isNotEmpty == true ? title! : 'Vayro', body: (data['body'] as String?) ?? 'New message');
      return;
    }
    if (np['muted']!.contains(chat)) {
      if (systemShown) await Notifier.cancelSystem(chat);
      return;
    }
    final ok = await _decryptAndShow(data, chat, systemShown);
    if (ok && systemShown) await Notifier.cancelSystem(chat);
    if (!ok && systemShown) return; // keep Android's own "New message" notification
    if (!ok) {
      if (hiddenLocal) {
        await Notifier.showSimple(chatId: chat, title: 'Vayro', body: 'New message');
      } else if (type == 'file') {
        await Notifier.showSimple(chatId: chat, title: 'Open the app', body: (data['body'] as String?) ?? 'Someone is trying to send you a file', channel: chFiles);
      } else {
        await Notifier.showSimple(chatId: chat, title: title?.isNotEmpty == true ? title! : 'Vayro', body: 'New message');
      }
    }
  } catch (_) {
    try {
      await Notifier.showSimple(chatId: chat, title: title?.isNotEmpty == true ? title! : 'Vayro', body: 'New message');
    } catch (_) {}
  }
}

/// Returns true when it showed a notification (or deliberately showed none).
Future<bool> _decryptAndShow(Map<String, dynamic> data, String chat, bool silent) async {
  if (chat.isEmpty) return false;
  final stored = await SecureStore.read(SecureSessionStorage.key);
  if (stored == null) return false;
  final sb = SupabaseClient(VayroConfig.supabaseUrl, VayroConfig.supabaseKey, authOptions: const AuthClientOptions(autoRefreshToken: false));
  try {
    final before = jsonDecode(stored) as Map;
    final session = await SessionSync.ensureFresh(sb.auth).timeout(const Duration(seconds: 12));
    if (session == null) return false;
    if (session.refreshToken != before['refresh_token']) {
      // We rotated the refresh token: store it so the app keeps working.
      await SecureStore.write(SecureSessionStorage.key, jsonEncode(session.toJson()));
    }
    final uid = session.user.id;
    final key = await StoredDeviceKey.load(uid);
    if (key == null) return false;
    final crypto = MessageCrypto(sb, uid, key.kid, key.pair);

    // Server-side chat settings win over the cached ones.
    var hidden = false;
    try {
      final p = await sb.from('chat_prefs').select('muted_until,hidden').eq('chat_id', chat).maybeSingle();
      if (p != null) {
        final mu = DateTime.tryParse((p['muted_until'] as String?) ?? '');
        if (mu != null && mu.isAfter(DateTime.now())) return true; // muted: no notification
        hidden = p['hidden'] == true;
      }
    } catch (_) {
      hidden = (await Notifier.notifyPrefs())['hidden']!.contains(chat);
    }

    // The exact message when the push names it, else the newest ones from others.
    final msgId = data['msg'] as String?;
    List<Map<String, dynamic>> rows;
    if (msgId != null && msgId.isNotEmpty) {
      rows = await sb.from('messages').select().eq('id', msgId).limit(1);
    } else {
      final since = DateTime.now().toUtc().subtract(const Duration(hours: 24)).toIso8601String();
      rows = (await sb.from('messages').select().eq('chat_id', chat).neq('sender_id', uid).gt('created_at', since).order('created_at', ascending: false).limit(5))
          .reversed
          .toList();
    }
    if (rows.isEmpty) return false; // nothing found: show the plain fallback
    rows = [
      for (final r in rows)
        if (r['sender_id'] != uid && r['deleted_at'] == null && !await Notifier.alreadyNotified(r['id'] as String)) r,
    ];
    if (rows.isEmpty) return true; // already shown (the other push for this message won)

    // Read receipts already say we read it on another device? Then skip.
    final rcs = await sb.from('receipts').select('message_id,read_at').eq('user_id', uid).inFilter('message_id', rows.map((r) => r['id']).toList());
    final read = {for (final r in rcs) if (r['read_at'] != null) r['message_id']};
    rows = rows.where((r) => !read.contains(r['id'])).toList();
    if (rows.isEmpty) return true;

    final senders = rows.map((r) => r['sender_id'] as String).toSet().toList();
    final blockedLocal = (await Notifier.notifyPrefs())['blocked']!;
    final profs = await sb.from('profiles').select('id,username,display_name').inFilter('id', senders);
    String nameOf(String id) {
      final p = profs.where((p) => p['id'] == id).firstOrNull;
      final d = (p?['display_name'] as String?)?.trim();
      if (d != null && d.isNotEmpty) return d;
      final u = p?['username'] as String?;
      return u != null ? '@$u' : 'Someone';
    }

    final members = await sb.from('chat_members').select('user_id').eq('chat_id', chat);
    final isGroup = members.length > 2;
    final groupTitle = isGroup ? ((data['title'] as String?)?.trim().isNotEmpty == true ? data['title'] as String : 'Group') : null;

    var shown = false;
    for (final row in rows) {
      final sender = row['sender_id'] as String;
      if (blockedLocal.contains(sender)) continue;
      final d = await crypto.decrypt(row);
      if (d.payload == null) continue;
      await Notifier.showForMessage(
        chatId: chat,
        msgId: row['id'] as String,
        kind: row['kind'] as String?,
        payload: d.payload,
        senderName: nameOf(sender),
        groupTitle: groupTitle,
        hidden: hidden,
        at: DateTime.tryParse((row['created_at'] as String?) ?? '')?.toLocal(),
        silent: silent,
      );
      shown = true;
    }
    // Two grey ticks for the sender, like when the app receives it live.
    try {
      await sb.rpc('mark_delivered', params: {'p_chat': null});
    } catch (_) {}
    return shown;
  } catch (_) {
    return false;
  } finally {
    await sb.dispose();
  }
}
