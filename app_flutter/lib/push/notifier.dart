// Local notifications (WhatsApp style) + FCM token registration.
// Used by the app and by the background push isolate.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase/supabase.dart';

import '../util/format.dart';
import '../data/secure_store.dart';

const chMessages = 'messages';
const chCalls = 'calls';
const chFiles = 'files';

/// Ringing incoming calls: ringtone sound, repeats until answered (FLAG_INSISTENT).
const chRing = 'call_ring';

/// Title/body for one decrypted message.
class NotifText {
  const NotifText(this.title, this.body, {this.isFile = false});
  final String title;
  final String body;
  final bool isFile;
}

/// Files (photo, video, audio, document, big phone-to-phone file) get
/// "Open the app" / "`Sender` is trying to send you a file (`name`, `size`)".
/// Voice notes and text read like WhatsApp: "Sender: text".
NotifText notifTextFor({required String senderName, String? kind, Map<String, dynamic>? payload, String? groupTitle}) {
  final m = payload?['m'] as Map?;
  if (m != null && kind != 'voice') {
    final name = (m['name'] as String?)?.trim();
    final size = m['size'] is num ? fmtSize(m['size'] as num) : '';
    final parts = [if (name != null && name.isNotEmpty) name, if (size.isNotEmpty) size];
    final detail = parts.isEmpty ? '' : ' (${parts.join(', ')})';
    return NotifText('Open the app', '$senderName is trying to send you a file$detail', isFile: true);
  }
  final t = (payload?['t'] as String?)?.trim() ?? '';
  final body = t.isNotEmpty ? t : mediaLabel(kind, m);
  return NotifText(groupTitle ?? senderName, body);
}

class Notifier {
  static final plugin = FlutterLocalNotificationsPlugin();
  static bool _inited = false;

  /// True when Firebase is set up in this build and a token was registered.
  static bool pushActive = false;

  /// Payload / push `chat` value of a contact-request notification: opens
  /// the Requests screen (1.0.19).
  static const requestsPayload = 'requests';

  /// Stable across isolates and app versions (FNV-1a), one notification per chat.
  static int idFor(String chat) {
    var h = 0x811c9dc5;
    for (final c in chat.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    return h & 0x7fffffff;
  }

  static Future<void> init({void Function(String chat)? onTap}) async {
    if (_inited && onTap == null) return;
    const android = AndroidInitializationSettings('@drawable/ic_stat_vayro');
    const darwin = DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false);
    await plugin.initialize(
      settings: const InitializationSettings(android: android, iOS: darwin),
      onDidReceiveNotificationResponse: onTap == null
          ? null
          : (r) {
              final p = r.payload;
              if (p != null && p.isNotEmpty) onTap(p);
            },
    );
    final a = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await a?.createNotificationChannel(const AndroidNotificationChannel(chMessages, 'Messages', description: 'New messages', importance: Importance.high));
    await a?.createNotificationChannel(const AndroidNotificationChannel(chCalls, 'Calls', description: 'Incoming voice and video calls', importance: Importance.max));
    await a?.createNotificationChannel(const AndroidNotificationChannel(chFiles, 'Files', description: 'Someone is trying to send you a file', importance: Importance.high));
    await a?.createNotificationChannel(const AndroidNotificationChannel(
      chRing,
      'Incoming calls',
      description: 'Rings for incoming voice and video calls',
      importance: Importance.max,
      sound: UriAndroidNotificationSound('content://settings/system/ringtone'),
      audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
    ));
    _inited = true;
  }

  static final int _ringId = idFor('vayro-call-ring');

  /// Ring for an incoming call (app closed or in the background): a
  /// full-screen, insistent call notification. Tapping it opens Vayro, where
  /// the caller's repeated offer brings up the call screen.
  static Future<void> showIncomingCall({required String chatId, required String title, required String body}) async {
    await init();
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        chRing,
        'Incoming calls',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        fullScreenIntent: true,
        ongoing: true,
        autoCancel: true,
        timeoutAfter: 45000,
        visibility: NotificationVisibility.public,
        sound: const UriAndroidNotificationSound('content://settings/system/ringtone'),
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
        additionalFlags: Int32List.fromList([4]), // FLAG_INSISTENT: keep ringing
      ),
      iOS: const DarwinNotificationDetails(interruptionLevel: InterruptionLevel.timeSensitive),
    );
    await plugin.show(id: _ringId, title: title, body: body, notificationDetails: details, payload: 'call:$chatId');
  }

  static Future<void> cancelIncomingCall() async {
    try {
      await plugin.cancel(id: _ringId);
    } catch (_) {}
  }

  /// The chat to open if the app was started by tapping a notification.
  static Future<String?> launchChat() async {
    final d = await plugin.getNotificationAppLaunchDetails();
    if (d?.didNotificationLaunchApp != true) return null;
    final p = d?.notificationResponse?.payload;
    return p == null || p.isEmpty ? null : p;
  }

  static Future<void> requestPermission() async {
    final a = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await a?.requestNotificationsPermission();
  }

  // ---- small shared state file (both isolates): notified ids + lines per chat
  static Future<File> _stateFile() async => File('${(await getApplicationSupportDirectory()).path}/notif_state.json');

  static Future<Map<String, dynamic>> _readState() async {
    try {
      final f = await _stateFile();
      if (await f.exists()) return (jsonDecode(await f.readAsString()) as Map).cast<String, dynamic>();
    } catch (_) {}
    return {'notified': <String>[], 'lines': <String, dynamic>{}};
  }

  static Future<void> _writeState(Map<String, dynamic> s) async {
    try {
      final f = await _stateFile();
      await f.writeAsString(jsonEncode(s), flush: true);
    } catch (_) {}
  }

  static Future<bool> alreadyNotified(String msgId) async => ((await _readState())['notified'] as List).contains(msgId);

  static Future<void> clearChat(String chatId) async {
    final s = await _readState();
    (s['lines'] as Map).remove(chatId);
    await _writeState(s);
    try {
      await plugin.cancel(id: idFor(chatId));
    } catch (_) {}
    await cancelSystem(chatId);
  }

  /// Remove the notification Android showed by itself for a push that had a
  /// "notification" part (FCM uses the push's tag, which is the chat id, and id 0).
  static Future<void> cancelSystem(String chatId) async {
    if (chatId.isEmpty) return;
    try {
      await plugin.cancel(id: 0, tag: chatId);
    } catch (_) {}
  }

  // ---- muted / hidden / blocked lists written by the app (fallback for the push isolate)
  static const _prefsKey = 'vayro.notifyPrefs';
  static Future<void> saveNotifyPrefs({required List<String> muted, required List<String> hidden, required List<String> blocked}) =>
      SecureStore.write(_prefsKey, jsonEncode({'muted': muted, 'hidden': hidden, 'blocked': blocked}));

  static Future<Map<String, List<String>>> notifyPrefs() async {
    try {
      final j = jsonDecode(await SecureStore.read(_prefsKey) ?? '{}') as Map;
      return {for (final k in ['muted', 'hidden', 'blocked']) k: ((j[k] as List?) ?? const []).cast<String>()};
    } catch (_) {
      return {'muted': [], 'hidden': [], 'blocked': []};
    }
  }

  /// Show (or add to) the chat's notification for one decrypted message.
  static Future<void> showForMessage({
    required String chatId,
    required String msgId,
    required String? kind,
    required Map<String, dynamic>? payload,
    required String senderName,
    String? groupTitle,
    bool hidden = false,
    DateTime? at,
    bool silent = false,
  }) async {
    await init();
    final s = await _readState();
    final notified = (s['notified'] as List).cast<String>();
    if (notified.contains(msgId)) return;
    notified.add(msgId);
    if (notified.length > 300) notified.removeRange(0, notified.length - 300);
    s['notified'] = notified;

    if (hidden) {
      await _writeState(s);
      return showSimple(chatId: chatId, title: 'Vayro', body: 'New message', silent: silent);
    }
    final nt = notifTextFor(senderName: senderName, kind: kind, payload: payload, groupTitle: groupTitle);
    if (nt.isFile) {
      await _writeState(s);
      return showSimple(chatId: chatId, title: nt.title, body: nt.body, channel: chFiles, silent: silent);
    }
    final lines = ((s['lines'] as Map)[chatId] as List? ?? []).cast<Map>().toList();
    final text = groupTitle != null ? nt.body : nt.body;
    lines.add({'s': senderName, 't': text, 'at': (at ?? DateTime.now()).millisecondsSinceEpoch});
    while (lines.length > 7) {
      lines.removeAt(0);
    }
    (s['lines'] as Map)[chatId] = lines;
    await _writeState(s);

    const me = Person(name: 'You', key: 'me');
    final style = MessagingStyleInformation(
      me,
      conversationTitle: groupTitle,
      groupConversation: groupTitle != null,
      messages: [
        for (final l in lines)
          Message(l['t'] as String, DateTime.fromMillisecondsSinceEpoch(l['at'] as int), Person(name: l['s'] as String, key: l['s'] as String)),
      ],
    );
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        chMessages,
        'Messages',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.message,
        styleInformation: style,
        autoCancel: true,
        silent: silent,
      ),
      iOS: DarwinNotificationDetails(threadIdentifier: chatId),
    );
    await plugin.show(
      id: idFor(chatId),
      title: groupTitle ?? senderName,
      body: groupTitle != null ? '$senderName: ${nt.body}' : nt.body,
      notificationDetails: details,
      payload: chatId,
    );
  }

  static Future<void> showSimple({required String chatId, required String title, required String body, String channel = chMessages, bool silent = false}) async {
    await init();
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        channel,
        channel == chCalls ? 'Calls' : (channel == chFiles ? 'Files' : 'Messages'),
        importance: channel == chCalls ? Importance.max : Importance.high,
        priority: Priority.high,
        category: channel == chCalls ? AndroidNotificationCategory.call : AndroidNotificationCategory.message,
        styleInformation: BigTextStyleInformation(body),
        autoCancel: true,
        silent: silent,
      ),
      iOS: const DarwinNotificationDetails(),
    );
    await plugin.show(id: idFor(chatId.isEmpty ? 'vayro' : chatId), title: title, body: body, notificationDetails: details, payload: chatId);
  }

  // ---- FCM token (same register_push_token RPC as the website / old app)
  static String get _platform => Platform.isIOS ? 'ios' : 'android';

  static Future<void> registerPush(SupabaseClient sb) async {
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    } catch (_) {
      pushActive = false; // no google-services.json in this build
      return;
    }
    try {
      final fm = FirebaseMessaging.instance;
      await fm.requestPermission();
      // Token API on purpose: the existing `push` Edge Function sends to FCM
      // registration tokens (register_push_token), not to installation ids.
      // ignore: deprecated_member_use
      final token = await fm.getToken();
      if (token == null) return;
      await sb.rpc('register_push_token', params: {'p_token': token, 'p_platform': _platform});
      await SecureStore.write('vayro.pushToken', token);
      pushActive = true;
      // ignore: deprecated_member_use
      fm.onTokenRefresh.listen((t) async {
        try {
          await sb.rpc('register_push_token', params: {'p_token': t, 'p_platform': _platform});
          await SecureStore.write('vayro.pushToken', t);
        } catch (_) {}
      });
    } catch (_) {
      pushActive = false;
    }
  }

  static Future<void> unregisterPush(SupabaseClient sb) async {
    final token = await SecureStore.read('vayro.pushToken');
    if (token == null) return;
    try {
      await sb.rpc('unregister_push_token', params: {'p_token': token});
    } catch (_) {}
    try {
      // ignore: deprecated_member_use
      if (Firebase.apps.isNotEmpty) await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
    await SecureStore.delete('vayro.pushToken');
    pushActive = false;
  }
}
