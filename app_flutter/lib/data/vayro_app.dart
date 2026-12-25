// The signed-in app: session, device key, chat list, realtime, sending.
// A port of the matching parts of js/app.js, talking to the same Supabase
// tables and RPCs so app users and website users share every chat.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../calls/call_manager.dart';
import '../config.dart';
import '../crypto/e2e.dart' as e2e;
import '../push/notifier.dart';
import '../util/format.dart';
import '../i18n/i18n.dart';
import 'avatar_cache.dart';
import 'hidden_lock.dart';
import 'group_rules.dart';
import 'local_flags.dart';
import 'media_store.dart';
import 'message_crypto.dart';
import 'models.dart';
import 'offline_cache.dart';
import 'outbox.dart';
import 'privacy.dart';
import 'favourites.dart';
import 'p2p.dart';
import 'secure_store.dart';
import 'status_store.dart';

enum AppStage { loading, signedOut, blocked, needsProfile, ready, error }

class Member {
  Member(this.uid, this.role, this.profile, this.key);
  final String uid;
  final String? role;
  final Profile? profile;
  final PeerKey? key;
}

/// Something that happened to a message, for the open chat screen.
sealed class MsgEvent {
  const MsgEvent();
}

class MsgInserted extends MsgEvent {
  const MsgInserted(this.row, this.dec);
  final Map<String, dynamic> row;
  final Decrypted dec;
}

class MsgUpdated extends MsgEvent {
  const MsgUpdated(this.row);
  final Map<String, dynamic> row;
}

/// The app came back to the foreground: the open chat should catch up.
class Resync extends MsgEvent {
  const Resync();
}

class ReceiptChanged extends MsgEvent {
  const ReceiptChanged(this.receipt);
  final Receipt receipt;
}

/// A reaction was added, changed (`deleted` false) or removed.
class ReactionChanged extends MsgEvent {
  const ReactionChanged(this.rec, this.deleted);
  final Map<String, dynamic> rec;
  final bool deleted;
}

/// A local (queued / sending / failed) message changed: redraw it.
class LocalChanged extends MsgEvent {
  const LocalChanged(this.id);
  final String id;
}

const _uuid = Uuid();

class VayroApp extends ChangeNotifier with WidgetsBindingObserver {
  VayroApp(this.sb);

  final SupabaseClient sb;

  /// Voice and video calls (js/calls.js port), alive while signed in.
  late final CallManager calls = CallManager(this);

  /// Big files phone-to-phone (js/p2p.js port), alive while signed in.
  late final P2pManager p2p = P2pManager(this);

  /// Status (Updates tab): 24-hour text / photo / video posts of contacts.
  late final StatusStore status = StatusStore(this);

  AppStage stage = AppStage.loading;
  String? error;
  String? blockedReason;
  User? me;
  Profile? profile;
  MessageCrypto? crypto;

  /// The account's active key is on another device (one device at a time).
  bool activeElsewhere = false;

  /// A fresh key was made here although the account had one elsewhere.
  bool newDeviceNotice = false;

  final Map<String, ChatSummary> chats = {};
  final Map<String, Profile> profiles = {};
  final Map<String, ChatPref> prefs = {};
  final Set<String> blocked = {};

  /// Contact requests I sent or received (private accounts, 1.0.11).
  final List<ContactRequest> contactRequests = [];

  /// Favourite chats (the Favourites chip), kept on this device.
  final Set<String> favourites = {};
  bool chatsLoaded = false;
  bool resumed = true;

  /// Hidden chats lock (profile_private.hidden_lock), shared with the website.
  HiddenLock? hiddenLock;

  /// Hidden chats were unlocked in this session (locks again in background).
  bool hiddenUnlocked = false;

  /// This account is in public.admins (shows the Admin panel in You).
  bool isAdmin = false;

  /// "Vayro Official" announcements (my_announcements), for the Updates tab.
  List<Map<String, dynamic>> announcements = [];

  /// Starred / deleted-for-me messages, on this phone only (like the website).
  LocalFlags? flags;

  /// Chat currently on screen (for unread counts and read receipts).
  String? openChatId;

  /// Chat to open because a notification was tapped.
  final ValueNotifier<String?> pendingOpen = ValueNotifier(null);

  final _events = StreamController<MsgEvent>.broadcast();
  Stream<MsgEvent> get events => _events.stream;

  final Map<String, (DateTime, List<Member>)> _members = {};
  final Set<String> _seenInserts = {};
  RealtimeChannel? _db;
  RealtimeChannel? _prefsCh;
  RealtimeChannel? _reqCh;
  RealtimeChannel? _presence;

  /// True while the realtime channel for new messages is joined. When it is
  /// not (no network, Realtime refused the join), open chats and the chat list
  /// poll the database so messages still arrive without a manual refresh.
  bool realtimeOk = false;
  Timer? _pollTimer;
  Timer? _seenTimer;
  Timer? _refreshTimer;
  Timer? _deliveredTimer;
  StreamSubscription<AuthState>? _authSub;
  bool _starting = false;

  // ------------------------------------------------------------ offline mode
  /// Everything last loaded, on this phone (chats, messages, profiles,
  /// Updates, statuses), so the app works like WhatsApp without a network.
  OfflineCache? offline;

  /// False while the phone can't reach the server ("Waiting for network…").
  bool online = true;

  /// Messages written offline (clock icon), sent when the network is back.
  final Outbox outbox = Outbox();

  /// Started from the cache without a network: the online checks of start()
  /// still have to run once the network is back.
  bool _bootedOffline = false;
  bool _syncing = false;
  bool _flushing = false;
  DateTime _connectingUntil = DateTime(2000);
  Timer? _probeTimer;
  Timer? _connectingTimer;
  Timer? _saveChatsTimer;
  Timer? _retryStart;
  bool _statusHooked = false;

  /// Subtle title line instead of error screens: "Waiting for network…"
  /// while offline, "Connecting…" for a moment while realtime reconnects.
  String? get netLine {
    if (stage != AppStage.ready) return null;
    if (!online) return t('Waiting for network…');
    if (!realtimeOk && DateTime.now().isBefore(_connectingUntil)) return t('Connecting…');
    return null;
  }

  String get uid => me!.id;
  String? get kid => crypto?.kid;

  // ------------------------------------------------------------ lifecycle
  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    _authSub = sb.auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.signedIn && s.session != null && me?.id != s.session!.user.id) {
        start();
      } else if (s.event == AuthChangeEvent.signedOut) {
        if (SecureSessionStorage.explicitSignOut) {
          _teardown();
          stage = AppStage.signedOut;
          notifyListeners();
        } else {
          // gotrue dropped the session by itself (expired, refresh failed):
          // try the stored refresh token before showing the sign-in screen.
          unawaited(_recoverSession());
        }
      }
    });
    final r = await SessionSync.restore(sb.auth);
    if (r == RestoreResult.ok || r == RestoreResult.offline) {
      await start();
    } else {
      stage = AppStage.signedOut;
      notifyListeners();
    }
  }

  bool _recovering = false;

  /// Stay signed in until "Sign out": after an unasked-for signedOut event,
  /// refresh with the stored token; with no network keep the stored session
  /// (the app works offline and refreshes later). Only a refused refresh
  /// token shows the sign-in screen.
  Future<void> _recoverSession() async {
    if (_recovering) return;
    _recovering = true;
    try {
      final r = await SessionSync.restore(sb.auth);
      if (r == RestoreResult.ok || r == RestoreResult.offline) {
        final s = sb.auth.currentSession;
        if (s != null) sb.realtime.setAuth(s.accessToken);
        if (r == RestoreResult.offline) _setOnline(false);
        if (me == null || me!.id != s?.user.id) await start();
        return;
      }
      _teardown();
      stage = AppStage.signedOut;
      notifyListeners();
    } finally {
      _recovering = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authSub?.cancel();
    _teardown();
    super.dispose();
  }

  Future<void> start() async {
    if (_starting) return;
    _starting = true;
    try {
      me = sb.auth.currentUser;
      if (me == null) {
        stage = AppStage.signedOut;
        return;
      }
      stage = AppStage.loading;
      notifyListeners();
      _retryStart?.cancel();
      final Map<String, dynamic>? prof;
      try {
        prof = await sb.from('profiles').select().eq('id', uid).maybeSingle();
      } catch (e) {
        // No network: open with what this phone saved last time.
        // (or a server that is down while the stored token can't be refreshed)
        if ((isNetworkError(e) || '$e'.contains('JWT expired')) && await _startOffline()) return;
        rethrow;
      }
      profile = Profile(prof ?? {'id': uid});
      online = true;
      final st = await sb.rpc('my_account_status');
      final status = st is List ? (st.isEmpty ? null : st.first as Map) : st as Map?;
      // Same check as the website / admin.html: my_account_status.is_admin
      // (server: public.admins). Every admin action is checked again there.
      isAdmin = status?['is_admin'] == true;
      if (status?['blocked'] == true) {
        blockedReason = status?['reason'] as String?;
        stage = AppStage.blocked;
        return;
      }
      if (profile!.username == null || profile!.raw['consent_at'] == null) {
        stage = AppStage.needsProfile;
        return;
      }
      unawaited(_openCache().then((c) => c.write('boot', {'profile': profile!.raw})));
      await _enterApp();
    } catch (e) {
      if (isNetworkError(e)) {
        // First start on this phone and no network yet: try again by itself.
        error = t('No internet connection. Vayro connects by itself when the network is back.');
        _retryStart?.cancel();
        _retryStart = Timer(const Duration(seconds: 5), () {
          if (stage == AppStage.error) start();
        });
      } else {
        error = e is PostgrestException ? e.message : e.toString();
      }
      stage = AppStage.error;
    } finally {
      _starting = false;
      notifyListeners();
    }
  }

  /// Open the signed-in app from this phone's cache (no network at start).
  Future<bool> _startOffline() async {
    try {
      final cache = await _openCache();
      final p = (await cache.readMap('boot'))?['profile'];
      final key = await StoredDeviceKey.load(uid);
      if (p is! Map || key == null) return false;
      profile = Profile(p.cast<String, dynamic>());
      if (profile!.username == null) return false;
      _bootedOffline = true;
      online = false;
      await _enterApp(offlineKey: key);
      return true;
    } catch (e) {
      debugPrint('offline start: $e');
      return false;
    }
  }

  Future<OfflineCache> _openCache() async {
    final have = offline;
    if (have != null) return have;
    final base = await getApplicationSupportDirectory();
    Uint8List key;
    try {
      final k = await SecureStore.read('vayro.cachekey.$uid');
      if (k != null) {
        key = base64Decode(k);
      } else {
        key = e2e.randomBytes(32);
        await SecureStore.write('vayro.cachekey.$uid', base64Encode(key));
      }
    } catch (_) {
      key = e2e.randomBytes(32); // keystore unavailable: this session only
    }
    return offline = OfflineCache(Directory('${base.path}/offline/$uid'), key);
  }

  /// Chats, profiles, Updates and statuses saved last time (shown at once).
  Future<void> _loadCached() async {
    final cache = await _openCache();
    final profs = await cache.readMap('profiles');
    if (profs != null) {
      for (final e in profs.entries) {
        if (e.value is Map && !profiles.containsKey(e.key)) profiles[e.key] = Profile((e.value as Map).cast<String, dynamic>());
      }
    }
    if (chats.isEmpty) {
      final list = await cache.readList('chats');
      if (list != null) {
        for (final j in list) {
          final c = OfflineCache.decodeChat(j);
          if (c != null) chats[c.id] = c;
        }
        chatsLoaded = true;
      }
    }
    final ann = await cache.readList('announcements');
    if (ann != null && announcements.isEmpty) announcements = ann.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    outbox.load(await cache.read('outbox'));
    for (final e in outbox.items) {
      _markLastPending(e);
    }
    await status.loadCached();
    notifyListeners();
  }

  void _markLastPending(OutboxEntry e) {
    final c = chats[e.chatId];
    if (c == null) return;
    final at = parseTs(e.m.row['created_at']);
    if (c.lastMessageAt != null && at != null && at.isBefore(c.lastMessageAt!)) return;
    c.last = e.m.row;
    c.lastPayload = e.m.payload;
    c.lastErr = null;
    if (at != null) c.lastMessageAt = at;
  }

  /// Save the chat list and the profiles it shows (debounced).
  void _saveChatsSoon() {
    if (offline == null || me == null) return;
    _saveChatsTimer?.cancel();
    _saveChatsTimer = Timer(const Duration(seconds: 1), () {
      final cache = offline;
      if (cache == null || me == null) return;
      final ids = <String>{uid, for (final c in chats.values) ...[?c.peerId, if (c.last?['sender_id'] is String) c.last!['sender_id'] as String]};
      unawaited(cache.write('chats', [for (final c in chats.values) OfflineCache.encodeChat(c)]));
      unawaited(cache.write('profiles', {for (final id in ids) if (profiles[id] != null) id: profiles[id]!.raw}));
    });
  }

  Future<void> _saveOutbox() async => (await _openCache()).write('outbox', outbox.toJson());

  Future<void> _enterApp({StoredDeviceKey? offlineKey}) async {
    profiles[uid] = profile!;
    flags = LocalFlags(uid);
    await flags!.load();
    await _openCache();
    await AvatarCache.init();
    if (offlineKey != null) {
      crypto = MessageCrypto(sb, uid, offlineKey.kid, offlineKey.pair);
    } else {
      await _ensureDeviceKey();
    }
    if (!_statusHooked) {
      _statusHooked = true;
      status.addListener(notifyListeners); // status rings in the chat list
    }
    await _loadCached();
    favourites
      ..clear()
      ..addAll(Favourites.decode(await SecureStore.read(Favourites.key(uid))));
    if (offlineKey == null) {
      await _loadPrefs();
      unawaited(loadContactRequests());
    } else {
      await _loadPrefsLocal();
    }
    _subscribe();
    _startPresence();
    unawaited(calls.init().catchError((Object e) => debugPrint('calls: $e')));
    unawaited(p2p.init().catchError((Object e) => debugPrint('p2p: $e')));
    // Every 4 min while open: refresh well before the 1 h token runs out.
    _refreshTimer = Timer.periodic(const Duration(minutes: 4), (_) => _keepSessionFresh());
    stage = AppStage.ready;
    notifyListeners();
    if (offlineKey != null) {
      // Everything else runs when the network is back (_onBackOnline).
      online = true;
      _setOnline(false);
      return;
    }
    _bumpConnecting();
    unawaited(loadAnnouncements());
    unawaited(Notifier.requestPermission().then((_) => Notifier.registerPush(sb)));
    await loadChats();
    unawaited(status.load(force: true));
    unawaited(_rpcQuiet('mark_delivered', {'p_chat': null}));
    unawaited(flushOutbox());
    Future.delayed(const Duration(seconds: 6), cleanupMedia);
  }

  // ------------------------------------------------------------ network state
  void _bumpConnecting() {
    _connectingUntil = DateTime.now().add(const Duration(seconds: 15));
    _connectingTimer?.cancel();
    _connectingTimer = Timer(const Duration(seconds: 15, milliseconds: 50), notifyListeners);
  }

  /// Can the phone reach the server? (Any HTTP answer counts.)
  Future<bool> probe() async {
    try {
      await http.get(Uri.parse('${VayroConfig.supabaseUrl}/auth/v1/health'), headers: {'apikey': VayroConfig.supabaseKey}).timeout(const Duration(seconds: 6));
      return true;
    } catch (_) {
      return false;
    }
  }

  void _setOnline(bool on) {
    if (online == on || me == null) return;
    online = on;
    notifyListeners();
    _probeTimer?.cancel();
    _probeTimer = null;
    if (!on) {
      _probeTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
        if (me != null && await probe()) _setOnline(true);
      });
    } else {
      unawaited(_onBackOnline());
    }
  }

  /// A request failed: when it was the network, switch to offline mode.
  void noteError(Object e) {
    if (isNetworkError(e)) _setOnline(false);
  }

  /// A request worked: the network is there.
  void noteOk() {
    if (!online) _setOnline(true);
  }

  /// Network is back: finish a start that ran offline, rejoin realtime,
  /// fetch what was missed (chats, open chat, statuses, Updates), send the
  /// queued messages.
  Future<void> _onBackOnline() async {
    if (_syncing || me == null) return;
    _syncing = true;
    _bumpConnecting();
    notifyListeners();
    try {
      await _keepSessionFresh();
      if (_bootedOffline) {
        final prof = await sb.from('profiles').select().eq('id', uid).maybeSingle();
        if (prof != null) {
          profile = Profile(prof);
          profiles[uid] = profile!;
          unawaited(offline?.write('boot', {'profile': prof}));
        }
        final st = await sb.rpc('my_account_status');
        final status0 = st is List ? (st.isEmpty ? null : st.first as Map) : st as Map?;
        isAdmin = status0?['is_admin'] == true;
        if (status0?['blocked'] == true) {
          blockedReason = status0?['reason'] as String?;
          stage = AppStage.blocked;
          notifyListeners();
          return;
        }
        await _ensureDeviceKey();
        await _loadPrefs();
        unawaited(loadContactRequests());
        _bootedOffline = false;
        unawaited(Notifier.requestPermission().then((_) => Notifier.registerPush(sb)));
      }
      _rejoinRealtime();
      await loadChats();
      _events.add(const Resync());
      unawaited(status.load(force: true));
      unawaited(loadAnnouncements());
      unawaited(_rpcQuiet('mark_delivered', {'p_chat': null}));
      await flushOutbox();
    } catch (e) {
      debugPrint('back online: $e');
      noteError(e);
    } finally {
      _syncing = false;
    }
  }

  void _rejoinRealtime() {
    if (realtimeOk) return;
    for (final ch in [_db, _prefsCh, _reqCh]) {
      if (ch != null) sb.removeChannel(ch);
    }
    _db = _prefsCh = _reqCh = null;
    _subscribe();
    final pres = _presence;
    if (pres != null) {
      sb.removeChannel(pres);
      _presence = sb.channel('presence:$uid', opts: RealtimeChannelConfig(key: uid, enabled: true, private: VayroConfig.privateChannels));
      _presence!.subscribe((status, _) {
        if (status == RealtimeSubscribeStatus.subscribed && resumed) _track(true);
      });
    }
  }

  // ------------------------------------------------------------ outbox (sent while offline)
  /// Wraps a redraw callback so whichever chat screen shows [id] redraws.
  VoidCallback _redraw(String id, VoidCallback changed) => () {
        changed();
        _events.add(LocalChanged(id));
      };

  Future<void> _queue(String chatId, ChatMessage m, Uint8List? blob) async {
    m.pending = true;
    m.failed = false;
    m.progress = null;
    m.retry = null;
    m.row = {...m.row}..remove('_error');
    if (blob != null && m.localPath == null) {
      try {
        m.localPath = await MediaStore.saveLocal(m.id, ((m.payload?['m'] as Map?)?['name'] as String?) ?? 'file', blob);
      } catch (_) {}
    }
    outbox.add(OutboxEntry(chatId, m, file: m.localPath));
    final c = chats[chatId];
    if (c != null) {
      _markLastPending(outbox.byId(m.id)!);
      notifyListeners();
    }
    _events.add(LocalChanged(m.id));
    await _saveOutbox();
  }

  /// Queued messages of one chat (shown with the clock icon).
  List<ChatMessage> queuedFor(String chatId) => [for (final e in outbox.forChat(chatId)) e.m];

  bool isQueued(String msgId) => outbox.has(msgId);

  /// Send everything that waited for the network, oldest first.
  Future<void> flushOutbox() async {
    if (_flushing || !online || me == null || crypto == null || outbox.isEmpty) return;
    _flushing = true;
    try {
      for (final e in outbox.items) {
        if (!online || me == null) break;
        outbox.remove(e.id);
        Uint8List? blob;
        final f = e.file ?? e.m.localPath;
        if (f != null) {
          try {
            blob = await MediaStore.readFile(f);
          } catch (_) {}
        }
        await _send(e.chatId, e.m, blob: blob, changed: _redraw(e.id, () {}));
        if (outbox.has(e.id)) break; // went back to the queue: still offline
      }
    } catch (e) {
      debugPrint('outbox: $e');
    } finally {
      _flushing = false;
      await _saveOutbox();
      notifyListeners();
    }
  }

  void _teardown() {
    if (me != null) {
      calls.destroy();
      p2p.destroy();
      status.reset();
    }
    for (final ch in [_db, _prefsCh, _reqCh, _presence]) {
      if (ch != null) sb.removeChannel(ch);
    }
    _db = _prefsCh = _reqCh = _presence = null;
    realtimeOk = false;
    _requestsSeen.clear();
    _requestsPrimed = false;
    _pollTimer?.cancel();
    _seenTimer?.cancel();
    _refreshTimer?.cancel();
    _deliveredTimer?.cancel();
    _probeTimer?.cancel();
    _connectingTimer?.cancel();
    _saveChatsTimer?.cancel();
    _retryStart?.cancel();
    _probeTimer = _connectingTimer = _saveChatsTimer = _retryStart = null;
    online = true;
    _bootedOffline = false;
    outbox.clear();
    offline = null;
    chats.clear();
    profiles.clear();
    prefs.clear();
    blocked.clear();
    contactRequests.clear();
    favourites.clear();
    hiddenLock = null;
    hiddenUnlocked = false;
    announcements = [];
    flags = null;
    _members.clear();
    _seenInserts.clear();
    chatsLoaded = false;
    crypto = null;
    me = null;
    profile = null;
    isAdmin = false;
    activeElsewhere = false;
    newDeviceNotice = false;
    e2e.clearKeyCache();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (me == null || stage != AppStage.ready) return;
    if (state == AppLifecycleState.resumed) {
      resumed = true;
      () async {
        if (!await probe()) {
          _setOnline(false);
          return;
        }
        noteOk();
        await _keepSessionFresh();
        _track(true);
        _seen();
        await loadChats();
        unawaited(loadContactRequests());
        _events.add(const Resync());
        unawaited(_rpcQuiet('mark_delivered', {'p_chat': null}));
        final open = openChatId;
        if (open != null) markRead(open);
      }();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (!resumed) return;
      resumed = false;
      if (hiddenUnlocked) {
        hiddenUnlocked = false;
        notifyListeners();
      }
      _track(false);
      _seen();
    }
  }

  /// Refresh the token ourselves (auto refresh is off, see main.dart) so the
  /// background push isolate and the app never use a rotated refresh token.
  Future<void> _keepSessionFresh() async {
    if (!resumed) return;
    try {
      final s = await SessionSync.ensureFresh(sb.auth, margin: const Duration(minutes: 6));
      if (s != null) sb.realtime.setAuth(s.accessToken);
    } catch (_) {}
  }

  Future<dynamic> _rpcQuiet(String fn, [Map<String, dynamic>? params]) async {
    try {
      return await sb.rpc(fn, params: params);
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------ auth
  Future<String?> signIn(String email, String password) async {
    try {
      await sb.auth.signInWithPassword(email: email.trim().toLowerCase(), password: password);
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }

  /// "Email code" sign-in, same as the website: Supabase emails a sign-in
  /// link and a one-time code; a new account is created when needed.
  Future<String?> sendLoginCode(String email) async {
    try {
      await sb.auth.signInWithOtp(email: email.trim().toLowerCase(), emailRedirectTo: VayroConfig.websiteUrl, shouldCreateUser: true);
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }

  /// Checks the code from the email; on success the auth listener signs in.
  Future<String?> verifyLoginCode(String email, String code) async {
    final c = code.replaceAll(RegExp(r'\s'), '');
    if (c.isEmpty) return 'Code from email';
    try {
      await sb.auth.verifyOTP(email: email.trim().toLowerCase(), token: c, type: OtpType.email);
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }

  /// Same rules as the website: at least 8 characters, no confirmation email.
  Future<String?> signUp(String email, String password) async {
    if (password.length < 8) return 'Use at least 8 characters for your password.';
    try {
      final r = await sb.auth.signUp(email: email.trim().toLowerCase(), password: password, emailRedirectTo: VayroConfig.websiteUrl);
      if (r.session == null) return 'Check your inbox and tap the confirmation link, then sign in here.';
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }

  /// Change the account password. The current password is checked first with
  /// a separate, throw-away sign-in (so this phone's session is not touched),
  /// then the new one is saved with updateUser. Returns an error text or null.
  Future<String?> changePassword(String current, String next) async {
    final email = sb.auth.currentUser?.email;
    if (email == null || email.isEmpty) return t('This account has no email address, so its password can’t be changed here.');
    if (next.length < 8) return t('Use at least 8 characters for your password.');
    if (next == current) return t('The new password must be different from the current one.');
    final check = SupabaseClient(VayroConfig.supabaseUrl, VayroConfig.supabaseKey, authOptions: const AuthClientOptions(autoRefreshToken: false));
    try {
      await check.auth.signInWithPassword(email: email, password: current);
    } on AuthException catch (e) {
      final m = e.message.toLowerCase();
      if (m.contains('invalid') || m.contains('credentials') || e.statusCode == '400') return t('The current password is wrong.');
      return e.message;
    } catch (e) {
      return t('No connection. Try again.');
    } finally {
      // End only that check session (scope local), never this phone's.
      try {
        await check.auth.signOut(scope: SignOutScope.local);
      } catch (_) {}
      try {
        await check.dispose();
      } catch (_) {}
    }
    try {
      await SessionSync.ensureFresh(sb.auth);
    } catch (_) {}
    try {
      await sb.auth.updateUser(UserAttributes(password: next));
      return null;
    } on AuthException catch (e) {
      final m = e.message.toLowerCase();
      if (m.contains('weak') || m.contains('at least')) return e.message;
      if (m.contains('reauthentication')) return t('The server asks for an email confirmation before changing the password. Turn off “Secure password change” in Supabase → Authentication, or change it on the website.');
      return e.message;
    } catch (e) {
      return t('No connection. Try again.');
    }
  }

  Future<void> signOut() async {
    await offline?.wipe();
    await Notifier.unregisterPush(sb);
    SecureSessionStorage.explicitSignOut = true;
    try {
      await sb.auth.signOut();
    } catch (_) {}
    await SecureStore.delete(SecureSessionStorage.key);
    SecureSessionStorage.explicitSignOut = false;
    _teardown();
    stage = AppStage.signedOut;
    notifyListeners();
  }

  /// Profile setup (username, name, about, consent), like renderProfileSetup().
  Future<String?> saveProfile({required String username, required String name, required String about, Uint8List? avatarJpeg}) async {
    final u = username.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_]{3,20}$').hasMatch(u)) return 'Username: 3–20 characters, letters a–z, numbers or _';
    try {
      var avatarPath = profile?.avatarPath;
      if (avatarJpeg != null) {
        final path = '$uid/${_uuid.v4()}.jpg';
        await sb.storage.from('avatars').uploadBinary(path, avatarJpeg, fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));
        if (avatarPath != null) unawaited(sb.storage.from('avatars').remove([avatarPath]).then((_) {}, onError: (_) {}));
        avatarPath = path;
      }
      final patch = <String, dynamic>{
        'username': u,
        'display_name': name.trim().isEmpty ? u : name.trim(),
        'about': about.trim(),
        'avatar_path': avatarPath,
      };
      if (profile?.raw['consent_at'] == null) {
        patch['consent_version'] = VayroConfig.privacyVersion;
        patch['consent_at'] = DateTime.now().toUtc().toIso8601String();
      }
      final data = await sb.from('profiles').update(patch).eq('id', uid).select().single();
      profile = Profile(data);
      if (stage == AppStage.ready) {
        profiles[uid] = profile!;
      } else {
        await _enterApp();
      }
      return null;
    } on PostgrestException catch (e) {
      return e.code == '23505' ? 'That username is taken — try another.' : e.message;
    } catch (e) {
      return e.toString();
    } finally {
      notifyListeners();
    }
  }

  // ------------------------------------------------------------ device key (port of ensureDeviceKey)
  Future<void> _ensureDeviceKey() async {
    var k = await StoredDeviceKey.load(uid);
    if (k != null) {
      final row = await sb.from('device_keys').select('id').eq('id', k.kid).maybeSingle();
      if (row == null) k = null; // the key row was deleted on the server
    }
    final current = profile!.currentKeyId;
    final hadOther = current != null && (k == null || k.kid != current);
    if (k == null) {
      final pair = e2e.DeviceKeyPair.generate();
      final row = await sb.from('device_keys').insert({'user_id': uid, 'public_key': pair.publicJwk}).select('id').single();
      k = StoredDeviceKey(row['id'] as String, pair);
      await k.save(uid);
      await sb.from('profiles').update({'current_key_id': k.kid}).eq('id', uid);
      profile = profile!.merge({'current_key_id': k.kid});
      profiles[uid] = profile!;
      newDeviceNotice = hadOther;
    } else if (hadOther) {
      activeElsewhere = true;
    }
    crypto = MessageCrypto(sb, uid, k.kid, k.pair);
  }

  /// "Use this device": make this device's key the account's active key.
  Future<void> useThisDevice() async {
    await sb.from('profiles').update({'current_key_id': kid}).eq('id', uid);
    profile = profile!.merge({'current_key_id': kid});
    profiles[uid] = profile!;
    activeElsewhere = false;
    _members.clear();
    notifyListeners();
  }

  void dismissNewDeviceNotice() {
    newDeviceNotice = false;
    notifyListeners();
  }

  // ------------------------------------------------------------ prefs (chat_prefs / blocks)
  /// Device copy of prefs / blocks / lock, like the website's localStorage
  /// cache: used when the server tables are missing (2026-12-19 SQL not run
  /// yet) or unreachable, so settings still survive an app restart.
  String get _prefsKey => 'vayro.prefs.$uid';

  Future<void> _saveLocalPrefs() async {
    try {
      await SecureStore.write(_prefsKey, jsonEncode({
        'chats': {for (final e in prefs.entries) e.key: e.value.raw},
        'blocked': blocked.toList(),
        'lock': hiddenLock?.raw,
      }));
    } catch (_) {}
  }

  /// Offline start: chat settings, blocks and the hidden lock from the phone.
  Future<void> _loadPrefsLocal() async {
    try {
      final raw = await SecureStore.read(_prefsKey);
      if (raw == null) return;
      final local = jsonDecode(raw) as Map;
      final cs = (local['chats'] as Map?) ?? const {};
      prefs
        ..clear()
        ..addEntries(cs.entries.map((e) => MapEntry(e.key as String, ChatPref((e.value as Map).cast<String, dynamic>()))));
      blocked
        ..clear()
        ..addAll(((local['blocked'] as List?) ?? const []).whereType<String>());
      final l = local['lock'];
      hiddenLock = l is Map ? HiddenLock(l.cast<String, dynamic>()) : null;
    } catch (_) {}
  }

  Future<void> _loadPrefs() async {
    Map? local;
    try {
      final raw = await SecureStore.read(_prefsKey);
      if (raw != null) local = jsonDecode(raw) as Map;
    } catch (_) {}
    try {
      final rows = await sb.from('chat_prefs').select();
      prefs
        ..clear()
        ..addEntries(rows.map((r) => MapEntry(r['chat_id'] as String, ChatPref(r))));
    } catch (_) {
      // Migration not applied yet (or offline): use the device copy.
      final chats = (local?['chats'] as Map?) ?? const {};
      prefs
        ..clear()
        ..addEntries(chats.entries.map((e) => MapEntry(e.key as String, ChatPref((e.value as Map).cast<String, dynamic>()))));
    }
    try {
      final row = await sb.from('profile_private').select('hidden_lock').maybeSingle();
      final l = row?['hidden_lock'];
      hiddenLock = l is Map ? HiddenLock(l.cast<String, dynamic>()) : null;
      final mine = local?['lock'];
      if (hiddenLock == null && mine is Map) {
        // Lock made while the table was missing: upload it now.
        hiddenLock = HiddenLock(mine.cast<String, dynamic>());
        unawaited(_uploadLock(hiddenLock!));
      }
    } catch (_) {
      final l = local?['lock'];
      hiddenLock = l is Map ? HiddenLock(l.cast<String, dynamic>()) : null;
    }
    try {
      final rows = await sb.from('blocks').select('blocked');
      blocked
        ..clear()
        ..addAll(rows.map((r) => r['blocked'] as String));
    } catch (_) {
      blocked
        ..clear()
        ..addAll(((local?['blocked'] as List?) ?? const []).whereType<String>());
    }
    await _saveLocalPrefs();
    await _saveNotifyPrefs();
  }

  Future<void> _uploadLock(HiddenLock lock) async {
    try {
      await sb.from('profile_private').upsert({'user_id': uid, 'hidden_lock': lock.raw, 'updated_at': DateTime.now().toUtc().toIso8601String()});
    } catch (e) {
      debugPrint('hidden lock save: $e');
    }
  }

  ChatPref prefOf(String chatId) => prefs[chatId] ?? ChatPref(const {});

  /// Muted / hidden ids for the background push handler (fallback when it
  /// cannot reach the server), like syncNotify() on the web.
  Future<void> _saveNotifyPrefs() async {
    final muted = [for (final e in prefs.entries) if (e.value.muted) e.key];
    final hidden = [for (final e in prefs.entries) if (e.value.hidden) e.key];
    await Notifier.saveNotifyPrefs(muted: muted, hidden: hidden, blocked: blocked.toList());
  }

  // ------------------------------------------------------------ profiles / members
  Future<void> _loadProfiles(Iterable<String?> ids, {bool force = false}) async {
    final need = ids.whereType<String>().where((id) => force || !profiles.containsKey(id)).toSet().toList();
    for (var i = 0; i < need.length; i += 100) {
      final part = need.sublist(i, i + 100 > need.length ? need.length : i + 100);
      final rows = await sb.from('profiles').select('id,username,display_name,about,avatar_path,current_key_id,last_seen').inFilter('id', part);
      for (final p in rows) {
        final id = p['id'] as String;
        profiles[id] = profiles[id]?.merge(p) ?? Profile(p);
      }
      if (privacyReady) {
        // Separate query: the column only exists after the 2026-12-23 SQL.
        try {
          final types = await sb.from('profiles').select('id,account_type').inFilter('id', part);
          for (final p in types) {
            final id = p['id'] as String;
            profiles[id] = profiles[id]?.merge(p) ?? Profile(p);
          }
        } catch (_) {}
      }
    }
  }

  /// Cached profile, else loaded (null when RLS hides it: not a contact).
  Future<Profile?> profileOf(String id) async {
    if (!profiles.containsKey(id)) {
      try {
        await _loadProfiles([id]);
      } catch (_) {}
    }
    // Not in a chat with me (search, requests): RLS hides the row.
    if (!profiles.containsKey(id) && privacyReady) await loadPeople([id]);
    return profiles[id];
  }

  /// Load names / photos for ids we do not know yet (call log).
  Future<void> ensureProfiles(Iterable<String> ids) async {
    try {
      await _loadProfiles(ids);
      notifyListeners();
    } catch (_) {}
  }

  Future<Profile?> refreshProfile(String id) async {
    await _loadProfiles([id], force: true);
    notifyListeners();
    return profiles[id];
  }

  String nameOf(String? id) {
    if (id == null) return 'Someone';
    if (id == me?.id) return t('You');
    return profiles[id]?.name ?? t('Someone');
  }

  String chatName(ChatSummary c) => c.isGroup ? (c.title?.isNotEmpty == true ? c.title! : t('Group')) : nameOf(c.peerId);

  String? avatarUrl(Profile? p) => p?.avatarPath == null || detailsHidden(p) ? null : sb.storage.from('avatars').getPublicUrl(p!.avatarPath!);

  bool isFavourite(String chatId) => favourites.contains(chatId);

  /// Add / remove a chat from Favourites; returns true when it was added.
  Future<bool> toggleFavourite(String chatId) async {
    final added = Favourites.toggle(favourites, chatId);
    notifyListeners();
    await SecureStore.write(Favourites.key(uid), Favourites.encode(favourites));
    return added;
  }

  // ------------------------------------------------------------ private accounts (1.0.11)
  /// True once the server has profiles.account_type (the 2026-12-23 SQL ran).
  bool get privacyReady => Privacy.supported(profile?.raw);
  bool get isPrivateAccount => Privacy.isPrivate(profile?.raw);

  bool hasDirectChatWith(String id) => chats.values.any((c) => !c.isGroup && c.peerId == id);

  /// Photo / About of a private account stay hidden until they accept.
  bool detailsHidden(Profile? p) =>
      Privacy.detailsHidden(me: me?.id, p: p, supported: privacyReady, directChat: p != null && hasDirectChatWith(p.id), requests: contactRequests);

  List<ContactRequest> get incomingRequests => me == null ? const [] : Privacy.incoming(uid, contactRequests);
  bool requestSentTo(String other) => me != null && Privacy.requestSentTo(uid, other, contactRequests);

  /// Incoming requests already announced (local notification), so a reload
  /// never shows the same one twice.
  final Set<String> _requestsSeen = {};
  bool _requestsPrimed = false;

  Future<void> loadContactRequests() async {
    if (me == null || !privacyReady) return;
    _subscribeRequests();
    try {
      final rows = await sb.from('contact_requests').select().order('created_at', ascending: false).limit(200);
      final hadDirect = contactRequests.where((r) => r.accepted).map((r) => r.id).toSet();
      contactRequests
        ..clear()
        ..addAll(rows.map(ContactRequest.new));
      await loadPeople(contactRequests.map((r) => r.other(uid)));
      _announceNewRequests();
      notifyListeners();
      // A request was just accepted (by me on another device or by them):
      // the one-to-one chat exists now, show it in the list at once.
      if (contactRequests.any((r) => r.accepted && !hadDirect.contains(r.id))) unawaited(loadChats());
    } catch (e) {
      debugPrint('contact requests: $e');
    }
  }

  /// New incoming requests while the app is in the background (alive) and
  /// no server push is set up: a local notification, like messages.
  void _announceNewRequests() {
    final fresh = Privacy.newIncoming(uid, contactRequests, _requestsSeen);
    _requestsSeen.addAll(Privacy.incoming(uid, contactRequests).map((r) => r.id));
    if (!_requestsPrimed) {
      _requestsPrimed = true; // the first load is what was already there
      return;
    }
    if (resumed || Notifier.pushActive) return;
    for (final r in fresh) {
      if (blocked.contains(r.from)) continue;
      final p = profiles[r.from];
      unawaited(Notifier.showSimple(chatId: Notifier.requestsPayload, title: p?.name ?? 'Vayro', body: t('wants to message you')));
    }
  }

  /// Live requests (1.0.19). Before, the channel was created only after the
  /// first load and _rejoinRealtime dropped it on every reconnect without
  /// making it again, so new requests showed up only after a restart.
  void _subscribeRequests() {
    if (_reqCh != null || me == null || !privacyReady) return;
    _reqCh = sb
        .channel('requests:$uid')
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'contact_requests', callback: (_) => unawaited(loadContactRequests()))
        .subscribe((status, _) {
      if (status == RealtimeSubscribeStatus.subscribed) {
        // Catch up on anything that came while the channel was down.
        unawaited(loadContactRequests());
      } else if (status == RealtimeSubscribeStatus.channelError || status == RealtimeSubscribeStatus.timedOut) {
        final ch = _reqCh;
        _reqCh = null;
        if (ch != null) unawaited(sb.removeChannel(ch));
        Future.delayed(const Duration(seconds: 5), () {
          if (me != null) _subscribeRequests();
        });
      }
    });
  }

  /// Switch my account between public and private.
  Future<void> setPrivateAccount(bool private) async {
    final type = private ? 'private' : 'public';
    try {
      // 1.0.15: an RPC, because profiles only allows updates of listed columns
      // (account_type was not one of them: "permission denied for table profiles").
      await sb.rpc('vayro_set_account_type', params: {'p_type': type});
    } catch (e) {
      if (!Privacy.serverMissing(e)) throw PrivacyError(Privacy.friendlyError(e));
      try {
        await sb.from('profiles').update({'account_type': type}).eq('id', uid);
      } catch (e2) {
        throw PrivacyError(Privacy.friendlyError(e2));
      }
    }
    final data = await sb.from('profiles').select().eq('id', uid).single();
    profile = Profile(data);
    profiles[uid] = profile!;
    notifyListeners();
  }

  /// Name, username, account type and can_reach of anyone by id (search
  /// results, requests), photo / About only when I may reach them. Profiles
  /// RLS only shows people I share a chat with, so this goes through the
  /// vayro_people RPC (2026-12-24 SQL); without it, the old profile read.
  Future<void> loadPeople(Iterable<String> ids) async {
    final need = ids.toSet().toList();
    if (need.isEmpty) return;
    try {
      for (var i = 0; i < need.length; i += 200) {
        final part = need.sublist(i, i + 200 > need.length ? need.length : i + 200);
        final rows = await sb.rpc('vayro_people', params: {'p_ids': part}) as List;
        for (final r in rows.cast<Map<String, dynamic>>()) {
          final id = r['id'] as String;
          // Keep what a shared chat already showed (current_key_id, last_seen).
          profiles[id] = profiles[id]?.merge(Privacy.peopleRow(r, profiles[id]?.raw)) ?? Profile(r);
        }
      }
    } catch (e) {
      if (!Privacy.serverMissing(e)) debugPrint('people: $e');
      await _loadProfiles(need);
    }
  }

  /// Ask to chat with [other]. Public accounts (and everyone before the SQL
  /// runs) answer `accepted` at once; private ones get a request.
  Future<ReachResult> requestContact(String other) async {
    if (!privacyReady) return ReachResult.accepted;
    try {
      final r = Privacy.parseReach(await sb.rpc('vayro_request_contact', params: {'p_to': other}));
      if (r != ReachResult.accepted) unawaited(loadContactRequests());
      return r;
    } catch (e) {
      if (Privacy.serverMissing(e)) return ReachResult.accepted;
      rethrow;
    }
  }

  /// Accept or decline a request. Accepting opens the one-to-one chat and
  /// returns its id.
  Future<String?> answerRequest(ContactRequest r, bool accept) async {
    await sb.rpc('vayro_answer_request', params: {'p_id': r.id, 'p_accept': accept});
    final i = contactRequests.indexWhere((x) => x.id == r.id);
    if (i >= 0) contactRequests[i] = ContactRequest({...r.raw, 'status': accept ? 'accepted' : 'declined'});
    notifyListeners();
    if (!accept) return null;
    return startDirectChat(r.from);
  }

  Future<List<Member>> members(String chatId, {bool fresh = false}) async {
    final c = _members[chatId];
    if (c != null && !fresh && DateTime.now().difference(c.$1).inSeconds < 30) return c.$2;
    final mem = await sb.from('chat_members').select('user_id,role').eq('chat_id', chatId);
    final ids = mem.map((m) => m['user_id'] as String).toList();
    await _loadProfiles(ids, force: true);
    await crypto!.prefetchKeys(ids.map((id) => profiles[id]?.currentKeyId));
    final list = [
      for (final m in mem)
        Member(
          m['user_id'] as String,
          m['role'] as String?,
          profiles[m['user_id']],
          crypto!.pubs[profiles[m['user_id']]?.currentKeyId],
        ),
    ];
    _members[chatId] = (DateTime.now(), list);
    unawaited(offline?.write('members_$chatId', [for (final m in mem) {'user_id': m['user_id'], 'role': m['role']}]));
    return list;
  }

  /// Group members saved on this phone, for showing (never for encrypting:
  /// they carry no keys). Offline group info uses this.
  Future<List<Member>> membersOffline(String chatId) async {
    final l = await offline?.readList('members_$chatId') ?? const [];
    return [
      for (final m in l)
        if (m is Map && m['user_id'] is String) Member(m['user_id'] as String, m['role'] as String?, profiles[m['user_id']], null),
    ];
  }

  /// Who a message is encrypted for (port of recipientsFor): every member's
  /// active key, plus this device's own copy when the account's active key
  /// is elsewhere.
  List<e2e.Recipient> recipientsFor(List<Member> ms) {
    final c = crypto!;
    final mine = c.pubs[c.kid]!;
    final r = [
      for (final m in ms)
        if (m.key != null) e2e.Recipient(uid: m.uid, kid: m.key!.kid, pub: m.key!.pub),
    ];
    final own = r.where((x) => x.uid == uid).toList();
    if (own.isEmpty) {
      r.add(e2e.Recipient(uid: uid, kid: c.kid, pub: mine.pub));
    } else if (own.first.kid != c.kid) {
      r.add(e2e.Recipient(uid: uid, slot: '$uid#${c.kid}', kid: c.kid, pub: mine.pub));
    }
    return r;
  }

  // ------------------------------------------------------------ chat list
  Future<void> loadChats() async {
    if (crypto == null) return;
    try {
      final data = (await sb.rpc('my_chats') as List).cast<Map<String, dynamic>>();
      await _loadProfiles(data.map((c) => c['peer_id'] as String?));
      await _loadProfiles(data.map((c) => (c['last_msg'] as Map?)?['sender_id'] as String?));
      await crypto!.prefetchKeys(data.map((c) => (c['last_msg'] as Map?)?['sender_kid'] as String?));
      final mineIds = [
        for (final c in data)
          if (c['last_msg'] != null && c['last_msg']['sender_id'] == uid && c['last_msg']['deleted_at'] == null) c['last_msg']['id'] as String,
      ];
      final rcs = mineIds.isEmpty ? <Map<String, dynamic>>[] : await _inChunks('receipts', 'message_id', mineIds);
      final next = <String, ChatSummary>{};
      for (final raw in data) {
        final c = ChatSummary.fromRpc(raw);
        if (c.last != null) {
          final d = await crypto!.decrypt(c.last!);
          c.lastPayload = d.payload;
          c.lastErr = d.err;
          if (c.last!['sender_id'] == uid) {
            for (final r in rcs.where((r) => r['message_id'] == c.last!['id'])) {
              c.lastReceipts[r['user_id'] as String] = r;
            }
          }
        }
        if (openChatId == c.id) c.unread = 0;
        next[c.id] = c;
      }
      for (final e in outbox.items) {
        final c = next[e.chatId];
        if (c != null && c.last?['id'] != e.id) {
          final prev = chats[e.chatId];
          if (prev?.last?['id'] == e.id || c.last == null) {
            c.last = e.m.row;
            c.lastPayload = e.m.payload;
          }
        }
      }
      chats
        ..clear()
        ..addAll(next);
      chatsLoaded = true;
      noteOk();
      _saveChatsSoon();
      notifyListeners();
    } catch (e) {
      debugPrint('loadChats: $e');
      noteError(e);
    }
  }

  Future<List<Map<String, dynamic>>> _inChunks(String table, String col, List<String> ids) async {
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < ids.length; i += 100) {
      final part = ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
      out.addAll(await sb.from(table).select().inFilter(col, part));
    }
    return out;
  }

  Future<List<Receipt>> receiptsFor(List<String> ids) => ids.isEmpty ? Future.value([]) : _inChunks('receipts', 'message_id', ids);

  bool _isDeletedChat(ChatSummary c) {
    final d = prefOf(c.id).deletedAt;
    return d != null && (c.lastMessageAt == null || !c.lastMessageAt!.isAfter(d));
  }

  /// Chats in the normal list: not hidden, not deleted-for-me. Pinned first.
  List<ChatSummary> visibleChats({bool archived = false}) {
    final list = chats.values.where((c) => !prefOf(c.id).hidden && !_isDeletedChat(c) && prefOf(c.id).archived == archived).toList();
    list.sort((a, b) {
      final pa = prefOf(a.id).pinnedAt, pb = prefOf(b.id).pinnedAt;
      if ((pa != null) != (pb != null)) return pa != null ? -1 : 1;
      if (pa != null && pb != null) return pb.compareTo(pa);
      return (b.lastMessageAt ?? DateTime(2000)).compareTo(a.lastMessageAt ?? DateTime(2000));
    });
    return list;
  }

  int get archivedCount => chats.values.where((c) => !prefOf(c.id).hidden && !_isDeletedChat(c) && prefOf(c.id).archived).length;

  int get totalUnread => visibleChats().where((c) => !prefOf(c.id).muted).fold(0, (s, c) => s + c.unread);

  Tick tickOfLast(ChatSummary c) {
    if (c.last == null || c.last!['sender_id'] != uid || c.last!['deleted_at'] != null) return Tick.none;
    if (outbox.has(c.last!['id'] as String? ?? '')) return Tick.pending;
    return tickFor(c.lastReceipts.values, c.memberCount);
  }

  String lastPreview(ChatSummary c) {
    final l = c.last;
    if (l == null) return '';
    if (l['deleted_at'] != null) return l['sender_id'] == uid ? t('You deleted this message') : t('This message was deleted');
    if (c.lastErr != null) return '🔒 ${t('Encrypted message')}';
    final p = c.lastPayload ?? const {};
    // Group notice ("Ravi added Mira"): the line itself, like the website.
    final sys = GroupSys.of(p);
    if (sys != null) {
      final line = GroupSys.line(sys, (l['sender_id'] as String?) ?? '', (id) => id == uid ? t('You') : nameOf(id), t);
      if (line.isNotEmpty) return line;
    }
    final tx = (p['t'] as String?) ?? '';
    final body = tx.isNotEmpty ? tx : mediaLabel(l['kind'] as String?, p['m'] as Map?);
    if (c.isGroup && l['sender_id'] != uid) return '${nameOf(l['sender_id'] as String?).split(' ').first}: $body';
    return body;
  }

  void _bump(String chatId, Map<String, dynamic> row, Decrypted d) {
    final c = chats[chatId];
    if (c == null) return;
    c.last = row;
    c.lastPayload = d.payload;
    c.lastErr = d.err;
    c.lastMessageAt = parseTs(row['created_at']) ?? DateTime.now();
    if (row['sender_id'] == uid) c.lastReceipts = {};
    _saveChatsSoon();
    notifyListeners();
  }

  Future<String?> startDirectChat(String otherId) async {
    Object? cid;
    try {
      cid = await sb.rpc('start_direct_chat', params: {'other': otherId});
    } catch (e) {
      // The server refuses a NEW chat with a private account (2026-12-24 SQL):
      // send the request instead and say so.
      if (Privacy.isPrivateAccountError(e)) {
        final r = await requestContact(otherId);
        if (r != ReachResult.accepted) throw ReachException(r);
        cid = await sb.rpc('start_direct_chat', params: {'other': otherId});
      } else {
        rethrow;
      }
    }
    await loadChats();
    return cid as String?;
  }

  Future<List<Map<String, dynamic>>> findUsers(String q) async {
    final r = (await sb.rpc('find_users', params: {'q': q}) as List).cast<Map<String, dynamic>>();
    // Account type + can_reach for the lock icon and "Request sent".
    if (privacyReady && r.isNotEmpty) {
      await loadPeople(r.map((u) => u['id'] as String));
      return [for (final u in r) {...u, ...?_typeOf(u['id'] as String)}];
    }
    return r;
  }

  Map<String, dynamic>? _typeOf(String id) {
    final raw = profiles[id]?.raw;
    if (raw == null || !raw.containsKey('account_type')) return null;
    return {'account_type': raw['account_type'], if (raw.containsKey('can_reach')) 'can_reach': raw['can_reach']};
  }

  // ------------------------------------------------------------ realtime
  void _subscribe() {
    final eqMe = PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: uid);
    var wasDown = false;
    // Core channel: only tables that exist since the first schema. Realtime
    // refuses a WHOLE channel when one of its tables is missing, so the
    // optional 2026-12-19 tables (chat_prefs, blocks) get their own channel
    // below. Before this split, a missing chat_prefs table meant no new
    // message ever arrived live.
    _db = sb
        .channel('db:$uid')
        .onPostgresChanges(event: PostgresChangeEvent.insert, schema: 'public', table: 'messages', callback: (p) => _onInsert(p.newRecord))
        .onPostgresChanges(event: PostgresChangeEvent.update, schema: 'public', table: 'messages', callback: (p) => _onUpdate(p.newRecord))
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'receipts', callback: (p) => _onReceipt(p.newRecord))
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'chat_members', filter: eqMe, callback: (_) => loadChats())
        .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'reactions',
            callback: (p) {
              final del = p.eventType == PostgresChangeEvent.delete;
              _events.add(ReactionChanged(del ? p.oldRecord : p.newRecord, del));
            })
        .onPostgresChanges(event: PostgresChangeEvent.insert, schema: 'public', table: 'broadcasts', callback: (_) => loadAnnouncements())
        // An admin deleted an announcement: drop it at once, then reload.
        .onPostgresChanges(
            event: PostgresChangeEvent.delete,
            schema: 'public',
            table: 'broadcasts',
            callback: (p) {
              removeAnnouncement('${p.oldRecord['id'] ?? ''}');
              unawaited(loadAnnouncements());
            })
        .subscribe((status, err) {
      if (status == RealtimeSubscribeStatus.subscribed) {
        realtimeOk = true;
        noteOk();
        notifyListeners();
        if (wasDown) {
          wasDown = false;
          loadChats();
          _events.add(const Resync());
        }
      }
      if (status == RealtimeSubscribeStatus.channelError || status == RealtimeSubscribeStatus.timedOut || status == RealtimeSubscribeStatus.closed) {
        final was = realtimeOk;
        realtimeOk = false;
        wasDown = true;
        if (was && me != null) {
          _bumpConnecting();
          notifyListeners();
          unawaited(probe().then((ok) => ok ? null : _setOnline(false)));
        }
      }
    });
    _prefsCh = sb
        .channel('prefs:$uid')
        .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'chat_prefs',
            filter: eqMe,
            callback: (p) {
              if (p.eventType == PostgresChangeEvent.delete) {
                prefs.remove(p.oldRecord['chat_id']);
              } else {
                prefs[p.newRecord['chat_id'] as String] = ChatPref(p.newRecord);
              }
              _saveNotifyPrefs();
              _saveLocalPrefs();
              notifyListeners();
            })
        .subscribe();
    _subscribeRequests();
    // Safety net: while realtime is down, refresh the chat list (and the
    // requests) every 8 s (open chats poll on their own, see ChatController).
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!realtimeOk && resumed && me != null) {
        unawaited(loadChats());
        unawaited(loadContactRequests());
      }
    });
  }

  /// Messages of one chat newer than `since` (polling fallback for missed
  /// realtime inserts), oldest first.
  Future<List<Map<String, dynamic>>> fetchNewer(String chatId, String since) async {
    final rows = await sb.from('messages').select().eq('chat_id', chatId).gt('created_at', since).order('created_at', ascending: true).limit(50);
    return rows;
  }

  /// Handle a row found by polling exactly like a realtime insert.
  Future<void> injectInsert(Map<String, dynamic> row) => _onInsert(row);

  Future<void> _onInsert(Map<String, dynamic> row) async {
    final chatId = row['chat_id'] as String?;
    if (chatId == null || crypto == null) return;
    if (!chats.containsKey(chatId)) await loadChats();
    final mine = row['sender_id'] == uid;
    await _loadProfiles([row['sender_id'] as String?]);
    final d = await crypto!.decrypt(row);
    final open = openChatId == chatId && resumed;
    final c = chats[chatId];
    if (c != null && !mine && !open && _seenInserts.add(row['id'] as String)) c.unread++;
    _bump(chatId, row, d);
    _events.add(MsgInserted(row, d));
    if (!open) unawaited(offline?.putMessage(chatId, ChatMessage(row, payload: d.payload, err: d.err, deleted: d.deleted)));
    if (!mine) {
      _deliveredSoon();
      if (open) {
        markRead(chatId);
      } else if (!resumed && !Notifier.pushActive && !prefOf(chatId).muted && !blocked.contains(row['sender_id'])) {
        // No Firebase push in this build: show it ourselves while we are alive in the background.
        await Notifier.showForMessage(
          chatId: chatId,
          msgId: row['id'] as String,
          kind: row['kind'] as String?,
          payload: d.payload,
          senderName: nameOf(row['sender_id'] as String?),
          groupTitle: c != null && c.isGroup ? chatName(c) : null,
          hidden: prefOf(chatId).hidden,
        );
      }
    }
  }

  Future<void> _onUpdate(Map<String, dynamic> row) async {
    final c = chats[row['chat_id']];
    if (c?.last?['id'] == row['id']) {
      final merged = {...c!.last!, ...row}; // realtime may leave out big unchanged columns
      final d = await crypto!.decrypt(merged);
      c.last = merged;
      c.lastPayload = d.payload;
      c.lastErr = d.err;
      notifyListeners();
    }
    _events.add(MsgUpdated(row));
  }

  void _onReceipt(Receipt r) {
    if (r.isEmpty) return;
    for (final c in chats.values) {
      if (c.last?['id'] == r['message_id'] && c.last?['sender_id'] == uid) {
        c.lastReceipts[r['user_id'] as String] = r;
        notifyListeners();
      }
    }
    _events.add(ReceiptChanged(r));
  }

  void _deliveredSoon() {
    _deliveredTimer?.cancel();
    _deliveredTimer = Timer(const Duration(milliseconds: 300), () => _rpcQuiet('mark_delivered', {'p_chat': null}));
  }

  Future<void> markRead(String chatId) async {
    if (!resumed || openChatId != chatId) return;
    final c = chats[chatId];
    if (c != null && c.unread > 0) {
      c.unread = 0;
      notifyListeners();
    }
    if (prefOf(chatId).markedUnread) {
      try {
        await sb.from('chat_prefs').update({'marked_unread': false, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('user_id', uid).eq('chat_id', chatId);
      } catch (_) {}
    }
    await Notifier.clearChat(chatId);
    await _rpcQuiet('mark_read', {'p_chat': chatId});
  }

  // ------------------------------------------------------------ presence (online / last seen)
  void _startPresence() {
    _presence = sb.channel('presence:$uid', opts: RealtimeChannelConfig(key: uid, enabled: true, private: VayroConfig.privateChannels));
    _presence!.subscribe((status, _) {
      if (status == RealtimeSubscribeStatus.subscribed && resumed) _track(true);
    });
    _seenTimer = Timer.periodic(const Duration(seconds: 120), (_) {
      if (resumed) _seen();
    });
    _seen();
  }

  void _track(bool on) {
    final ch = _presence;
    if (ch == null) return;
    (on ? ch.track({'at': DateTime.now().millisecondsSinceEpoch}) : ch.untrack()).then((_) {}, onError: (_) {});
  }

  void _seen() {
    if (me == null) return;
    sb.from('profiles').update({'last_seen': DateTime.now().toUtc().toIso8601String()}).eq('id', uid).then((_) {}, onError: (_) {});
  }

  /// Watch one person's presence channel (chat header "online").
  RealtimeChannel watchPresence(String peerId, void Function(bool online) onChange) {
    late final RealtimeChannel ch;
    ch = sb.channel('presence:$peerId', opts: const RealtimeChannelConfig(private: VayroConfig.privateChannels))
      ..onPresenceSync((_) => onChange(ch.presenceState().isNotEmpty))
      ..subscribe();
    return ch;
  }

  // ------------------------------------------------------------ sending (port of send/deliver)
  /// Encrypts and sends. `m` is already shown in the chat as pending;
  /// `changed` redraws it. Files go through the same encrypted storage flow.
  Future<void> send(String chatId, ChatMessage m, {Uint8List? blob, required VoidCallback changed}) async {
    changed = _redraw(m.id, changed);
    if (!online) {
      // No network: keep it with the clock icon, it goes out by itself later.
      await _queue(chatId, m, blob);
      changed();
      return;
    }
    try {
      await _send(chatId, m, blob: blob, changed: changed);
    } catch (e) {
      // Encryption or local storage failed before delivery: never leave the
      // bubble spinning; keep it with a Retry, like the web app.
      _fail(m, changed, 'Could not encrypt the message. Tap to retry.');
      m.retry = () async {
        m.failed = false;
        m.pending = true;
        changed();
        await send(chatId, m, blob: blob, changed: changed);
      };
    }
  }

  Future<void> _send(String chatId, ChatMessage m, {Uint8List? blob, required VoidCallback changed}) async {
    final c = crypto!;
    final kind = m.kind;
    var payload = Map<String, dynamic>.from(m.payload ?? {});
    late List<Member> ms;
    try {
      final cached = _members[chatId];
      ms = await members(chatId, fresh: cached == null || DateTime.now().difference(cached.$1).inSeconds > 15);
    } catch (e) {
      final cached = _members[chatId];
      if (cached == null && isNetworkError(e)) {
        noteError(e);
        await _queue(chatId, m, blob);
        changed();
        return;
      }
      if (cached == null) {
        _fail(m, changed, 'Not sent — no connection. Tap to retry.');
        m.retry = () async {
          m.failed = false;
          m.pending = true;
          changed();
          await send(chatId, m, blob: blob, changed: changed);
        };
        return;
      }
      ms = cached.$2;
    }
    final recipients = recipientsFor(ms);
    String? path;
    Uint8List? cipherData;
    if (blob != null) {
      final enc = await e2e.encryptBlob(blob);
      payload = {
        ...payload,
        'm': {...(payload['m'] as Map? ?? {}), 'k': enc.key, 'iv': enc.iv, 'size': blob.length},
      };
      path = '$chatId/$uid/${_uuid.v4()}.bin';
      cipherData = enc.data;
      m.payload = payload;
      m.localPath ??= await MediaStore.saveLocal(m.id, ((payload['m'] as Map)['name'] as String?) ?? 'file', blob);
    }
    final enc = await e2e.encryptMessage(chatId: chatId, msgId: m.id, payload: payload, senderPriv: c.keyPair.privateKey, senderKid: c.kid, recipients: recipients);
    final row = <String, dynamic>{
      'id': m.id,
      'chat_id': chatId,
      'sender_id': uid,
      'kind': kind,
      'ciphertext': enc.ciphertext,
      'iv': enc.iv,
      'keys': enc.keys,
      'sender_kid': c.kid,
      'reply_to': m.row['reply_to'],
      'media_path': path,
      'media_size': blob?.length,
    };
    c.remember(row, payload);
    var uploaded = false;
    Future<void> deliver({bool retried = false}) async {
      try {
        if (cipherData != null && !uploaded) {
          await MediaStore.upload(sb, path!, cipherData, (p) {
            m.progress = p;
            changed();
          });
          uploaded = true;
        }
        Map<String, dynamic>? saved;
        try {
          saved = await sb.from('messages').insert(row).select().single();
        } on PostgrestException catch (e) {
          if (e.code != '23505') rethrow; // already there: a retry after a lost reply
        }
        m.row = {...m.row, ...row, ...?saved};
        m.pending = false;
        m.failed = false;
        m.progress = null;
        m.retry = null;
        if (outbox.remove(m.id) != null) unawaited(_saveOutbox());
        _bump(chatId, m.row, Decrypted(payload: payload));
        noteOk();
        changed();
      } catch (e) {
        final auth = (e is PostgrestException && (e.code == 'PGRST301' || e.code == 'PGRST303' || (e.message.contains('JWT')))) || (e is UploadFailure && e.message.startsWith('Your login expired'));
        if (!retried && auth) {
          try {
            await sb.auth.refreshSession();
          } catch (_) {}
          return deliver(retried: true);
        }
        if (!auth && isNetworkError(e)) {
          // Lost the network on the way: back to the queue (clock icon).
          noteError(e);
          await _queue(chatId, m, blob);
          changed();
          return;
        }
        final blockedErr = e.toString().contains('blocked');
        _fail(
            m,
            changed,
            blockedErr
                ? 'You can’t message this contact.'
                : e is UploadFailure
                    ? 'File not sent: ${e.message} Tap to retry.'
                    : 'Not sent. Tap to retry.');
        m.retry = () async {
          m.failed = false;
          m.pending = true;
          changed();
          await deliver(retried: true);
        };
      }
    }

    await deliver();
  }

  void _fail(ChatMessage m, VoidCallback changed, String why) {
    m.pending = false;
    m.failed = true;
    m.progress = null;
    m.row = {...m.row, '_error': why};
    changed();
  }

  ChatMessage newLocalMessage(String chatId, String kind, Map<String, dynamic> payload, {String? replyTo, int? size}) {
    final id = _uuid.v4();
    return ChatMessage({
      'id': id,
      'chat_id': chatId,
      'sender_id': uid,
      'kind': kind,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'reply_to': replyTo,
      'media_size': size,
      'keys': const {},
    }, payload: payload, pending: true);
  }

  // ------------------------------------------------------------ media (port of fetchMedia / reportFetched)
  Future<String> fetchMedia(ChatMessage m, void Function(double) onProgress) async {
    final have = m.localPath ?? await MediaStore.localPath(m.id);
    if (have != null) return have;
    final meta = m.media;
    final path = m.row['media_path'] as String?;
    if (meta == null || path == null) throw Exception('No file');
    if (m.row['media_purged'] == true) throw const MediaExpired();
    final data = await MediaStore.download(sb, path, onProgress);
    final plain = await e2e.decryptBlob(data, meta['k'] as String, meta['iv'] as String);
    final saved = await MediaStore.saveLocal(m.id, (meta['name'] as String?) ?? 'file', plain);
    if (m.senderId != uid) unawaited(_reportFetched(m.id, path));
    return saved;
  }

  Future<void> _reportFetched(String msgId, String path) async {
    final r = await _rpcQuiet('mark_fetched', {'p_message': msgId});
    if (r == true) {
      await _purge([
        {'message_id': msgId, 'media_path': path},
      ]);
    }
  }

  Future<void> _purge(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) return;
    try {
      await sb.storage.from('media').remove(items.map((i) => i['media_path'] as String).toList());
      await sb.rpc('mark_media_purged', params: {'p_ids': items.map((i) => i['message_id']).toList()});
    } catch (_) {}
  }

  Future<void> cleanupMedia() async {
    if (me == null) return;
    final data = await _rpcQuiet('media_cleanup_candidates');
    if (data is List && data.isNotEmpty) await _purge(data.cast<Map<String, dynamic>>());
  }

  // ------------------------------------------------------------ helpers for the chat screen
  Future<List<Map<String, dynamic>>> fetchPage(String chatId, {String? before}) async {
    var q = sb.from('messages').select().eq('chat_id', chatId);
    final cleared = prefOf(chatId).clearedAt;
    if (cleared != null) q = q.gt('created_at', cleared.toUtc().toIso8601String());
    if (before != null) q = q.lt('created_at', before);
    final rows = await q.order('created_at', ascending: false).limit(VayroConfig.pageSize);
    return rows.reversed.toList();
  }

  /// Short text for a quoted reply (web: snippet()).
  String snippet(ChatMessage m) {
    final t = (m.payload?['t'] as String?) ?? '';
    final s = t.isNotEmpty ? t : mediaLabel(m.kind, m.media);
    return s.length > 80 ? s.substring(0, 80) : s;
  }

  // ------------------------------------------------------------ chat actions (port of chatActions & co in js/app.js)
  /// Save per-chat settings: the whole chat_prefs row is upserted, like Prefs.set() on the website.
  Future<String?> setPref(String chatId, Map<String, dynamic> patch) async {
    final next = ChatPref({...prefOf(chatId).raw, ...patch});
    prefs[chatId] = next;
    notifyListeners();
    unawaited(_saveNotifyPrefs());
    unawaited(_saveLocalPrefs());
    try {
      await sb.from('chat_prefs').upsert(next.toRow(uid, chatId));
      return null;
    } catch (e) {
      return e is PostgrestException ? e.message : e.toString();
    }
  }

  int get pinnedCount => prefs.values.where((p) => p.pinnedAt != null).length;

  /// Returns a message for the user when the pin limit (3) is reached.
  Future<String?> togglePin(String chatId) async {
    final pinned = prefOf(chatId).pinnedAt != null;
    if (!pinned && pinnedCount >= 3) return t('You can only pin up to 3 chats');
    await setPref(chatId, {'pinned_at': pinned ? null : DateTime.now().toUtc().toIso8601String()});
    return null;
  }

  static const muteForever = '9999-12-31T00:00:00Z';

  Future<void> muteChat(String chatId, Duration? d) => setPref(chatId, {
        'muted_until': d == null ? muteForever : DateTime.now().add(d).toUtc().toIso8601String(),
      });

  Future<void> unmuteChat(String chatId) => setPref(chatId, {'muted_until': null});

  Future<void> toggleUnread(String chatId) async {
    final c = chats[chatId];
    if ((c?.unread ?? 0) > 0 || prefOf(chatId).markedUnread) {
      c?.unread = 0;
      await setPref(chatId, {'marked_unread': false});
      unawaited(_rpcQuiet('mark_read', {'p_chat': chatId}));
    } else {
      await setPref(chatId, {'marked_unread': true});
    }
  }

  Future<void> setArchived(String chatId, bool on) => setPref(chatId, {'archived': on});

  Future<void> clearChat(String chatId) => setPref(chatId, {'cleared_at': DateTime.now().toUtc().toIso8601String()});

  Future<void> deleteChat(String chatId) {
    final now = DateTime.now().toUtc().toIso8601String();
    return setPref(chatId, {'deleted_at': now, 'cleared_at': now, 'pinned_at': null, 'archived': false, 'marked_unread': false});
  }

  Future<void> hideChat(String chatId, bool on) => setPref(chatId, on ? {'hidden': true, 'pinned_at': null} : {'hidden': false});

  bool isBlocked(String? id) => id != null && blocked.contains(id);

  Future<String?> setBlocked(String other, bool on) async {
    if (on) {
      blocked.add(other);
    } else {
      blocked.remove(other);
    }
    notifyListeners();
    unawaited(_saveNotifyPrefs());
    unawaited(_saveLocalPrefs());
    try {
      final tb = sb.from('blocks');
      if (on) {
        await tb.upsert({'blocker': uid, 'blocked': other});
      } else {
        await tb.delete().eq('blocker', uid).eq('blocked', other);
      }
      return null;
    } catch (e) {
      return e is PostgrestException ? e.message : e.toString();
    }
  }

  Future<String?> report(String other, String? chatId, String reason) async {
    try {
      await sb.from('reports').insert({'reporter': uid, 'reported': other, 'chat_id': chatId, 'reason': reason.length > 1000 ? reason.substring(0, 1000) : reason});
      return null;
    } catch (e) {
      return e is PostgrestException ? e.message : e.toString();
    }
  }

  /// Hidden chats (newest first).
  List<ChatSummary> hiddenChats() =>
      chats.values.where((c) => prefOf(c.id).hidden).toList()..sort((a, b) => (b.lastMessageAt ?? DateTime(2000)).compareTo(a.lastMessageAt ?? DateTime(2000)));

  /// A hidden chat needs the PIN before it opens.
  bool needsUnlock(String chatId) => prefOf(chatId).hidden && (hiddenLock != null || _bioOnlyLock) && !hiddenUnlocked;
  bool _bioOnlyLock = false;

  Future<void> setHiddenLock(String secret, String kind) async {
    final lock = await HiddenLock.create(secret, kind);
    hiddenLock = lock;
    hiddenUnlocked = true;
    notifyListeners();
    await _saveLocalPrefs();
    await _uploadLock(lock);
  }

  int _badTries = 0;
  DateTime _lockWait = DateTime(2000);

  /// The phone's fingerprint / face check passed (see Biometric).
  void unlockHiddenBiometric() {
    if (hiddenLock == null) _bioOnlyLock = true;
    hiddenUnlocked = true;
    _badTries = 0;
    notifyListeners();
  }

  /// null when unlocked, else the message to show.
  Future<String?> unlockHidden(String secret) async {
    if (DateTime.now().isBefore(_lockWait)) return t('Too many tries. Wait a moment.');
    final l = hiddenLock;
    if (l == null || await l.check(secret)) {
      hiddenUnlocked = true;
      _badTries = 0;
      notifyListeners();
      return null;
    }
    if (++_badTries >= 5) {
      _lockWait = DateTime.now().add(const Duration(seconds: 30));
      _badTries = 0;
    }
    return t('Wrong PIN or password');
  }

  // ------------------------------------------------------------ groups
  Future<String> createGroup(String title, List<String> memberIds) async {
    final cid = await sb.rpc('create_group', params: {'p_title': title, 'p_members': memberIds});
    await loadChats();
    return cid as String;
  }

  /// Group creator / admins from the server, or null when the server doesn't
  /// have the group admin update (SQL 2026-12-22) yet.
  Future<GroupMeta?> groupMeta(String chatId) async {
    try {
      final r = await sb.rpc('vayro_group_meta', params: {'p_chat': chatId});
      return r is Map ? GroupMeta.fromJson(r) : null;
    } catch (e) {
      debugPrint('group meta: $e');
      return null;
    }
  }

  /// A small encrypted notice in the group ("X added Y", "X left").
  Future<void> sendGroupNotice(String chatId, Map<String, dynamic> payload) async {
    final m = newLocalMessage(chatId, 'text', payload);
    await send(chatId, m, changed: () {});
    if (m.failed) debugPrint('group notice not sent');
  }

  String _groupErr(Object e) {
    final s = e is PostgrestException ? e.message : '$e';
    if (s.contains('only group admins')) return t('Only group admins can do that');
    if (s.contains('creator')) return t('The group creator can’t be removed or dismissed');
    if (s.contains('PGRST202') || s.contains('Could not find the function')) return t('This needs a server update (the owner runs the Supabase SQL).');
    return s;
  }

  /// Admins add people. Returns an error to show, or null.
  Future<String?> groupAdd(String chatId, List<String> ids) async {
    try {
      await sb.rpc('vayro_group_add', params: {'p_chat': chatId, 'p_users': ids});
      _members.remove(chatId);
      for (final id in ids) {
        await sendGroupNotice(chatId, GroupSys.payload(GroupSys.added, user: id, fallback: t('{a} added {b}', {'a': profile?.name ?? '', 'b': nameOf(id)})));
      }
      await loadChats();
      return null;
    } catch (e) {
      return _groupErr(e);
    }
  }

  Future<String?> groupRemove(String chatId, String user) async {
    try {
      // Tell the group first, while the removed person can still read it.
      await sendGroupNotice(chatId, GroupSys.payload(GroupSys.removed, user: user, fallback: t('{a} removed {b}', {'a': profile?.name ?? '', 'b': nameOf(user)})));
      await sb.rpc('vayro_group_remove', params: {'p_chat': chatId, 'p_user': user});
      _members.remove(chatId);
      await loadChats();
      return null;
    } catch (e) {
      return _groupErr(e);
    }
  }

  Future<String?> groupSetAdmin(String chatId, String user, bool admin) async {
    try {
      await sb.rpc('vayro_group_set_admin', params: {'p_chat': chatId, 'p_user': user, 'p_admin': admin});
      _members.remove(chatId);
      await sendGroupNotice(
          chatId,
          GroupSys.payload(admin ? GroupSys.admin : GroupSys.unadmin,
              user: user, fallback: admin ? t('{a} made {b} an admin', {'a': profile?.name ?? '', 'b': nameOf(user)}) : t('{a} dismissed {b} as admin', {'a': profile?.name ?? '', 'b': nameOf(user)})));
      return null;
    } catch (e) {
      return _groupErr(e);
    }
  }

  /// Leave a group: "X left" goes to the group first, then the membership ends.
  Future<String?> groupLeave(String chatId) async {
    try {
      await sendGroupNotice(chatId, GroupSys.payload(GroupSys.left, fallback: t('{a} left', {'a': profile?.name ?? ''})));
      await sb.rpc('vayro_group_leave', params: {'p_chat': chatId});
      _members.remove(chatId);
      chats.remove(chatId);
      notifyListeners();
      unawaited(loadChats());
      return null;
    } catch (e) {
      return _groupErr(e);
    }
  }

  /// Everyone I have a 1:1 chat with, with fresh device keys, plus me
  /// (the audience of my status).
  Future<List<Member>> contactMembers() async {
    final ids = {uid, ...contacts()}.toList();
    await _loadProfiles(ids, force: true);
    await crypto!.prefetchKeys(ids.map((id) => profiles[id]?.currentKeyId));
    return [
      for (final id in ids)
        if (!isBlocked(id)) Member(id, null, profiles[id], crypto!.pubs[profiles[id]?.currentKeyId]),
    ];
  }

  /// People I have a 1:1 chat with (who can be added to a group).
  List<String> contacts() => [
        for (final c in chats.values)
          if (!c.isGroup && c.peerId != null) c.peerId!,
      ];

  // ------------------------------------------------------------ message actions (edit / unsend / forward)
  /// Re-encrypts the new text for the same message id (port of App.edit).
  /// The server only allows it within 2 minutes. Returns the saved row.
  Future<Map<String, dynamic>> editMessage(String chatId, ChatMessage m, String text) async {
    final ms = await members(chatId, fresh: true);
    final payload = {...?m.payload, 't': text};
    final c = crypto!;
    final enc = await e2e.encryptMessage(chatId: chatId, msgId: m.id, payload: payload, senderPriv: c.keyPair.privateKey, senderKid: c.kid, recipients: recipientsFor(ms));
    final data = await sb.from('messages').update({'ciphertext': enc.ciphertext, 'iv': enc.iv, 'keys': enc.keys}).eq('id', m.id).select().maybeSingle();
    if (data == null) throw Exception(t('The 2-minute edit window has passed'));
    c.remember(data, payload);
    return data;
  }

  /// Delete for everyone (sets deleted_at; the server clears the content).
  Future<void> unsend(ChatMessage m) async {
    await sb.from('messages').update({'deleted_at': DateTime.now().toUtc().toIso8601String()}).eq('id', m.id).select().single();
    final path = m.row['media_path'] as String?;
    if (path != null) unawaited(_purge([{'message_id': m.id, 'media_path': path}]));
  }

  /// Forward to other chats (port of App.forward): media is downloaded,
  /// decrypted and encrypted again with a fresh key for each chat.
  Future<int> forward(ChatMessage m, List<String> chatIds) async {
    final p = m.payload ?? const {};
    if (m.isP2p) throw Exception(t('Big files sent directly can’t be forwarded'));
    Uint8List? blob;
    if (m.media != null) {
      try {
        final path = await fetchMedia(m, (_) {});
        blob = await MediaStore.readFile(path);
      } catch (_) {
        throw Exception(t('This media is no longer available to forward'));
      }
    }
    final media = m.media == null ? null : (Map<String, dynamic>.from(m.media!)..remove('k')..remove('iv'));
    var n = 0;
    for (final cid in chatIds) {
      final payload = <String, dynamic>{'t': (p['t'] as String?) ?? '', 'fw': true, 'm': ?media};
      final msg = newLocalMessage(cid, m.kind, payload, size: blob?.length);
      await send(cid, msg, blob: blob, changed: () {});
      if (!msg.failed) n++;
    }
    return n;
  }

  // ------------------------------------------------------------ shared media (profile page)
  Future<List<ChatMessage>> sharedMedia(String chatId) async {
    try {
      return await _sharedMediaServer(chatId);
    } catch (e) {
      noteError(e);
      // Offline: the photos / files among the messages saved on this phone.
      final ms = await offline?.loadMessages(chatId) ?? const <ChatMessage>[];
      return ms.reversed.where((m) => !m.deleted && const ['image', 'video', 'doc', 'audio'].contains(m.kind) && m.media != null).take(60).toList();
    }
  }

  Future<List<ChatMessage>> _sharedMediaServer(String chatId) async {
    var q = sb.from('messages').select().eq('chat_id', chatId).inFilter('kind', ['image', 'video', 'doc', 'audio']).isFilter('deleted_at', null);
    final cleared = prefOf(chatId).clearedAt;
    if (cleared != null) q = q.gt('created_at', cleared.toUtc().toIso8601String());
    final rows = await q.order('created_at', ascending: false).limit(60);
    final out = <ChatMessage>[];
    for (final r in rows) {
      final d = await crypto!.decrypt(r);
      if (d.payload?['m'] is Map) out.add(ChatMessage(r, payload: d.payload));
    }
    return out;
  }

  // ------------------------------------------------------------ announcements (Updates tab)
  Future<void> loadAnnouncements() async {
    try {
      final r = await sb.rpc('my_announcements', params: {'p_limit': 50});
      announcements = (r as List).cast<Map<String, dynamic>>();
      unawaited(offline?.write('announcements', announcements));
      notifyListeners();
    } catch (e) {
      debugPrint('announcements: $e');
      noteError(e);
    }
  }

  /// Removes a deleted announcement from the list and the offline cache.
  void removeAnnouncement(String id) {
    if (id.isEmpty) return;
    final next = withoutAnnouncement(announcements, id);
    if (next.length == announcements.length) return;
    announcements = next;
    unawaited(offline?.write('announcements', announcements));
    notifyListeners();
  }

  int get announcementsUnread => announcements.where((a) => a['is_read'] != true).length;

  Future<void> markAnnouncementsRead() async {
    if (announcementsUnread == 0) return;
    announcements = [for (final a in announcements) {...a, 'is_read': true}];
    notifyListeners();
    await _rpcQuiet('mark_announcements_read');
  }

  // ------------------------------------------------------------ your data (port of exportData / deleteAccount)
  /// Everything the server holds about me, with my sent messages decrypted
  /// on the phone: the same JSON as the website's "Download my data".
  Future<String> exportDataJson() async {
    final prof = await sb.from('profiles').select().eq('id', uid).single();
    final keys = await sb.from('device_keys').select('id,public_key,created_at').eq('user_id', uid);
    final chatRows = (await sb.rpc('my_chats') as List).cast<Map<String, dynamic>>();
    final sent = <Map<String, dynamic>>[];
    for (var from = 0;; from += 500) {
      final data = await sb.from('messages').select().eq('sender_id', uid).order('created_at', ascending: true).range(from, from + 499);
      for (final r in data) {
        final d = await crypto!.decrypt(r);
        final m = d.payload?['m'];
        sent.add({
          'id': r['id'],
          'chat_id': r['chat_id'],
          'kind': r['kind'],
          'created_at': r['created_at'],
          'edited_at': r['edited_at'],
          'deleted_at': r['deleted_at'],
          'text': r['deleted_at'] != null ? null : d.payload != null ? (d.payload!['t'] ?? '') : '[encrypted for an older device — not readable here]',
          if (m is Map) 'file': {'name': m['name'], 'size': m['size'], 'type': m['mime']},
        });
      }
      if (data.length < 500) break;
    }
    final reacts = await sb.from('reactions').select('message_id,emoji,created_at').eq('user_id', uid);
    return const JsonEncoder.withIndent('  ').convert({
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'app': VayroConfig.appName,
      'note': 'Your personal data held by this service. Message text is decrypted on your device for this export; the server only stores ciphertext.',
      'account': {'id': uid, 'email': me?.email, 'created_at': me?.createdAt},
      'profile': prof,
      'device_public_keys': keys,
      'chats': [
        for (final c in chatRows)
          {
            'chat_id': c['chat_id'],
            'is_group': c['is_group'],
            'title': c['title'],
            if (c['peer_id'] != null) 'with': nameOf(c['peer_id'] as String),
            'members': c['member_count'],
            'last_message_at': c['last_message_at'],
          },
      ],
      'messages_sent': sent,
      'reactions': reacts,
      'on_this_device': {
        'starred': [
          for (final f in flags?.starredAll ?? const []) {'id': f.id, 'chat': f.chatId, 'snippet': f.snippet, 'at': f.at, 'sender': f.sender},
        ],
      },
    });
  }

  /// Delete the account and all its data (same steps as the website): my
  /// uploaded files, then everything in the database, then this phone's copy.
  Future<void> deleteAccount() async {
    final files = (await sb.rpc('my_media_paths') as List).cast<Map<String, dynamic>>();
    for (final bucket in ['media', 'avatars']) {
      final paths = [for (final f in files) if (f['bucket_id'] == bucket && f['media_path'] is String) f['media_path'] as String];
      for (var i = 0; i < paths.length; i += 100) {
        await sb.storage.from(bucket).remove(paths.sublist(i, i + 100 > paths.length ? paths.length : i + 100));
      }
    }
    await sb.rpc('delete_my_account');
    final id = uid;
    await Notifier.unregisterPush(sb);
    try {
      await MediaStore.clearAll();
    } catch (_) {}
    await StoredDeviceKey.forget(id);
    await SecureStore.delete(_prefsKey);
    await SecureStore.delete('vayro.calls.$id');
    await offline?.wipe();
    await SecureStore.delete('vayro.cachekey.$id');
    await AvatarCache.clear();
    SecureSessionStorage.explicitSignOut = true;
    try {
      await sb.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
    await SecureStore.delete(SecureSessionStorage.key);
    SecureSessionStorage.explicitSignOut = false;
    _teardown();
    stage = AppStage.signedOut;
    notifyListeners();
  }

  /// Reactions for a set of messages (user id → emoji per message).
  Future<List<Map<String, dynamic>>> reactionsFor(List<String> ids) => ids.isEmpty ? Future.value([]) : _inChunks('reactions', 'message_id', ids);

  Future<void> react(String chatId, String msgId, String? emoji) async {
    final tb = sb.from('reactions');
    if (emoji == null) {
      await tb.delete().eq('message_id', msgId).eq('user_id', uid);
    } else {
      await tb.upsert({'message_id': msgId, 'user_id': uid, 'chat_id': chatId, 'emoji': emoji});
    }
  }
}

/// [list] without the announcement whose id is [id] (ids compared as text).
List<Map<String, dynamic>> withoutAnnouncement(List<Map<String, dynamic>> list, String id) => [
      for (final a in list)
        if ('${a['id']}' != id) a,
    ];
