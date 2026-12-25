// Vayro — app shell: auth, consent, profile, chat list, settings, sending,
// device keys, realtime subscriptions, offline outbox, storage hygiene.
import { CONFIG } from '../config.js';
import { getClient, configured, chOpts, isNetworkError, isAuthError } from './supa.js';
import { h, $, icon, iconBtn, toast, haptic, sheet, confirmDialog, fmtListTime, fmtFull, fmtSize, fmtLastSeen, fmtDur, avatar, uuid, debounce, downloadBlob, popMenu, onLongPress, isTouch } from './util.js';
import * as E2E from './crypto.js';
import { t, LANGS, getLang, setLang } from './i18n.js';
import * as S from './store.js';
import { uploadEncrypted, compressImage } from './media.js';
import { ChatView, mediaLabel } from './chatview.js';
import { CallManager } from './calls.js';
import { pushConfigured, pushAvailable, pushState, enablePush, disablePush, refreshPush, forgetPush } from './push.js';
import { Prefs } from './prefs.js';
import { P2P } from './p2p.js';
import { isNative, appHidden, onAppState, setNativeTheme, nativeNotify, onOpenChat, nativeInfo } from './native.js';
import { StatusStore, statusSection, openStatusSheet, ringAvatar, openStatusOf } from './status.js';
import { cacheGet, cachePut, cacheWipe, packChat, unpackChat, addCachedMsg } from './offline.js';
import { Contacts } from './privacy.js';
import { OfficialView, OFFICIAL_ID, officialName, officialAvatar, officialBanner, verifiedBadge } from './official.js';
import { withoutAnnouncement } from './announce.js';

const root = document.getElementById('app');

// ------------------------------------------------------------------ theme
const THEME_KEY = 'hush.theme';
function applyTheme(t) {
  const mode = t || localStorage.getItem(THEME_KEY) || (matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark');
  document.documentElement.dataset.theme = mode;
  document.querySelector('meta[name=theme-color]')?.setAttribute('content', mode === 'light' ? '#faf8f3' : '#000000');
  setNativeTheme(mode !== 'light');
  return mode;
}
applyTheme();
// "Automatic" (no saved choice): follow the phone / computer, like the app's System theme.
try { matchMedia('(prefers-color-scheme: light)').addEventListener('change', () => { if (!localStorage.getItem(THEME_KEY)) applyTheme(); }); } catch {}

// ------------------------------------------------------------------ bilingual consent text (DPDP)
export const CONSENT = {
  en: [
    `${CONFIG.APP_NAME} needs your email address (to sign you in), a username, a display name, and optionally a photo and an “about” line, so that people can find and message you.`,
    'Your messages, photos, voice notes, files and calls are end-to-end encrypted on your device. We cannot read them. The server only keeps encrypted data and the minimum needed to deliver it (who is in a chat, times, delivery/read ticks, reactions).',
    'Media is deleted from the server as soon as every recipient has downloaded it, and after 30 days at most.',
    'No ads, no tracking, no analytics. We never sell or share your data.',
    'You can download your data or delete your account and all data at any time from Settings. You can withdraw consent by deleting your account.',
  ],
  gu: [
    `${CONFIG.APP_NAME}ને તમારું ઈમેલ (લૉગિન માટે), યુઝરનેમ, નામ, અને ઇચ્છો તો ફોટો અને “about” જોઈએ છે, જેથી લોકો તમને શોધી અને મેસેજ કરી શકે.`,
    'તમારા મેસેજ, ફોટા, વૉઇસ નોટ, ફાઇલ અને કૉલ તમારા ફોનમાં જ એન્ક્રિપ્ટ (તાળાબંધ) થાય છે. અમે તે વાંચી શકતા નથી.',
    'બધા લોકો મીડિયા ડાઉનલોડ કરી લે પછી, અથવા વધુમાં વધુ 30 દિવસમાં, તે સર્વર પરથી કાઢી નાખવામાં આવે છે.',
    'કોઈ જાહેરાત નહીં, કોઈ ટ્રેકિંગ નહીં. અમે તમારો ડેટા વેચતા કે આપતા નથી.',
    'Settingsમાંથી તમે ગમે ત્યારે તમારો ડેટા ડાઉનલોડ કરી શકો છો અથવા એકાઉન્ટ અને બધો ડેટા કાઢી શકો છો.',
  ],
};
function consentBlock(checkbox) {
  return h('div', { class: 'consent glass' },
    h('div', { class: 'consent-head' }, icon('shield', 20), h('b', null, 'Privacy notice · ગોપનીયતા સૂચના')),
    h('div', { class: 'consent-cols' },
      h('ul', { lang: 'en' }, CONSENT.en.map((t) => h('li', null, t))),
      h('ul', { lang: 'gu' }, CONSENT.gu.map((t) => h('li', null, t)))),
    h('p', { class: 'small muted' }, 'Full policy: ', h('a', { href: 'privacy.html', target: '_blank', rel: 'noopener' }, 'Privacy policy / ગોપનીયતા નીતિ'),
      ` · Grievance: ${CONFIG.GRIEVANCE_EMAIL}`),
    checkbox ? h('label', { class: 'check' }, checkbox, h('span', null, 'I have read this notice and I agree. · મેં આ સૂચના વાંચી છે અને હું સંમત છું.')) : null);
}

const order4 = () => ['updates', 'calls', 'chats', 'you'];

// ------------------------------------------------------------------ App
class App {
  constructor(sb) {
    this.sb = sb;
    this.me = null;
    this.profile = null;
    this.chats = new Map();
    this.profiles = new Map();
    this.pubs = new Map();         // kid → {pub, jwk, uid}
    this.memberCache = new Map();  // chatId → {at, list}
    this.decCache = new Map();     // id|edited → result
    this.view = null;
    this.announcements = [];
    this.isAdmin = false;
    this.subs = [];
    this.intervals = [];
  }

  // ---------------------------------------------------------------- lifecycle
  async boot() {
    const { data: { session } } = await this.sb.auth.getSession();
    this.sb.auth.onAuthStateChange((ev, s) => {
      if (ev === 'SIGNED_IN' && s && (!this.me || this.me.id !== s.user.id)) this.start(s);
      if (ev === 'SIGNED_OUT') { this.teardown(); this.renderAuth(); }
    });
    if (session) await this.start(session); else this.renderAuth();
  }

  async start(session) {
    if (this.starting) return; this.starting = true;
    try {
      this.me = session.user;
      root.replaceChildren(h('div', { class: 'splash' }, h('div', { class: 'logo-orb' }), h('p', { class: 'muted' }, t('Unlocking your chats…'))));
      const { data: prof, error } = await this.sb.from('profiles').select('*').eq('id', this.me.id).maybeSingle();
      if (error) {
        // No network: open with what this browser saved last time (WhatsApp-like).
        if (isNetworkError(error) && await this.startOffline()) return;
        throw error;
      }
      this.profile = prof || { id: this.me.id };
      cachePut(this.me.id, 'boot', { profile: this.profile });
      const { data: st } = await this.sb.rpc('my_account_status');
      const status = Array.isArray(st) ? st[0] : st;
      this.isAdmin = !!status?.is_admin;
      if (status?.blocked) { this.renderBlocked(status.reason); return; }
      if (!this.profile.username || !this.profile.consent_at) { this.renderProfileSetup(); return; }
      await this.enterApp();
    } catch (e) {
      console.error(e);
      root.replaceChildren(h('div', { class: 'center-card glass' }, h('h2', null, t('Could not connect')), h('p', { class: 'muted' }, String(e.message || e)),
        h('button', { class: 'btn primary', onclick: () => location.reload() }, 'Retry')));
    } finally { this.starting = false; }
  }

  /** Open from this browser's cache when there is no network at start. */
  async startOffline() {
    try {
      const boot = await cacheGet(this.me.id, 'boot');
      const k = await S.kvGet('device:' + this.me.id).catch(() => null);
      if (!boot?.profile?.username || !boot.profile.consent_at || !k) return false;
      this.profile = boot.profile;
      this.bootedOffline = true;
      await this.enterApp(k);
      return true;
    } catch (e) { console.warn('offline start', e); return false; }
  }

  /** Chats, profiles and Updates saved last time: shown at once, and offline. */
  async loadCached() {
    const uid = this.me.id;
    const [profs, list, ann] = await Promise.all([cacheGet(uid, 'profiles'), cacheGet(uid, 'chats'), cacheGet(uid, 'announcements')]);
    for (const [id, p] of Object.entries(profs || {})) if (!this.profiles.has(id)) this.profiles.set(id, p);
    if (!this.chats.size && Array.isArray(list)) for (const j of list) { const c = unpackChat(j); if (c) this.chats.set(c.id, c); }
    if (!this.announcements.length && Array.isArray(ann)) this.announcements = ann;
    this.renderChatList(); this.updateTitle();
  }

  saveChatsSoon = debounce(() => {
    if (!this.me) return;
    const ids = new Set([this.me.id]);
    for (const c of this.chats.values()) { if (c.peer_id) ids.add(c.peer_id); if (c.last?.sender_id) ids.add(c.last.sender_id); }
    cachePut(this.me.id, 'chats', [...this.chats.values()].map(packChat));
    cachePut(this.me.id, 'profiles', Object.fromEntries([...ids].filter((id) => this.profiles.has(id)).map((id) => [id, this.profiles.get(id)])));
  }, 800);

  // ---------------------------------------------------------------- network state
  /** Can we reach the server? (Any HTTP answer counts.) navigator.onLine alone lies on Wi-Fi without internet. */
  async probe() {
    try { await fetch(CONFIG.SUPABASE_URL + '/auth/v1/health', { headers: { apikey: CONFIG.SUPABASE_ANON_KEY }, cache: 'no-store' }); return true; } catch { return false; }
  }
  /** Lost the network: quiet "Waiting for network…" line, keep showing what we have, check every 5 s. */
  goOffline() {
    if (!this.me) return;
    this.netState = 'offline'; this.setOffline(true);
    if (!this.probeTimer) this.probeTimer = setInterval(async () => { if (navigator.onLine && await this.probe()) this.backOnline(); }, 5000);
  }
  noteError(err) { if (isNetworkError(err)) this.goOffline(); }
  /** Network is back: finish an offline start, rejoin realtime, fetch what was missed, send the queue. */
  async backOnline() {
    clearInterval(this.probeTimer); this.probeTimer = null;
    if (!this.me || this.syncing) return;
    this.syncing = true; this.netState = 'connecting'; this.setOffline(false);
    try {
      if (this.bootedOffline) {
        const { data: prof, error } = await this.sb.from('profiles').select('*').eq('id', this.me.id).maybeSingle();
        if (error) throw error;
        if (prof) { this.profile = prof; this.profiles.set(this.me.id, prof); cachePut(this.me.id, 'boot', { profile: prof }); }
        const { data: st } = await this.sb.rpc('my_account_status');
        const status = Array.isArray(st) ? st[0] : st;
        this.isAdmin = !!status?.is_admin;
        if (status?.blocked) { this.renderBlocked(status.reason); return; }
        await this.ensureDeviceKey();
        await this.prefs.load().catch(() => {});
        this.bootedOffline = false;
        refreshPush(this.sb);
      }
      for (const ch of this.subs) this.sb.removeChannel(ch);
      this.subs = [];
      this.subscribe();
      this.status?.reset?.();
      await this.loadChats();
      if (this.contacts) { this.contacts.reset(); this.contacts.load(); }
      this.status?.load(true);
      this.loadAnnouncements();
      this.sb.rpc('mark_delivered', { p_chat: null });
      await this.flushOutbox();
      if (this.view && this.view.chat.id !== OFFICIAL_ID) this.openChat(this.view.chat.id, false);
    } catch (e) {
      console.warn('back online', e); this.noteError(e);
    } finally {
      this.syncing = false;
      if (this.netState === 'connecting') { this.netState = null; this.setOffline(false); }
    }
  }

  async enterApp(offlineKey = null) {
    this.profiles.set(this.me.id, this.profile);
    if (offlineKey) this.useKey(offlineKey); else await this.ensureDeviceKey();
    this.prefs = new Prefs(this);
    this.prefs.loadLocal();
    if (!offlineKey) await this.prefs.load().catch((e) => console.warn('prefs', e));
    this.renderShell();
    this.status = new StatusStore(this);
    await this.loadCached();
    await this.status.loadCached();
    this.p2p = new P2P(this);
    this.calls = new CallManager(this);
    this.calls.init();
    this.subscribe();
    this.contacts = new Contacts(this);
    this.contacts.load();
    this.startPresence();
    this.onOnline = () => this.backOnline();
    this.onOffline = () => this.goOffline();
    addEventListener('online', this.onOnline); addEventListener('offline', this.onOffline);
    onOpenChat((chat) => this.openFromNotification(chat));
    if (offlineKey) this.goOffline();
    else {
      await this.loadChats();
      this.status.load(true);
      if (isNative) this.autoNativePush();
      this.sb.rpc('mark_delivered', { p_chat: null });
      this.flushOutbox();
      this.loadAnnouncements();
      refreshPush(this.sb);
      if (!navigator.onLine) this.goOffline();
    }
    setTimeout(() => this.cleanupMedia(), 6000);
    this.intervals.push(setInterval(() => this.cleanupMedia(), 10 * 60e3));
    const want = new URLSearchParams(location.search).get('chat') || sessionStorage.getItem('hush.open');
    const fromLink = new URLSearchParams(location.search).get('chat');
    if (fromLink) history.replaceState(history.state, '', location.pathname);   // opened from a notification
    if (want === OFFICIAL_ID && (fromLink || innerWidth >= 900)) this.openChat(OFFICIAL_ID, !!fromLink);
    else if (want && this.chats.has(want) && (fromLink || innerWidth >= 900)) this.openChat(want, !!fromLink);
  }

  teardown() {
    this.view?.destroy(); this.view = null;
    this.calls?.destroy(); this.calls = null;
    this.p2p?.destroy(); this.p2p = null;
    this.status = null;
    this.contacts?.reset(); this.contacts = null;
    this._fav = null;
    for (const ch of this.subs) this.sb.removeChannel(ch);
    this.subs = [];
    this.intervals.forEach(clearInterval); this.intervals = [];
    removeEventListener('online', this.onOnline); removeEventListener('offline', this.onOffline);
    clearInterval(this.probeTimer); this.probeTimer = null; this.netState = null; this.bootedOffline = false;
    document.removeEventListener('visibilitychange', this.onVis);
    this.offAppState?.();
    this.stopAudio();
    this.announcements = []; this.isAdmin = false;
    this.chats.clear(); this.profiles.clear(); this.pubs.clear(); this.memberCache.clear(); this.decCache.clear();
    E2E.clearKeyCache();
    this.me = null; this.priv = null;
  }

  // ---------------------------------------------------------------- device keys
  async ensureDeviceKey() {
    const slot = 'device:' + this.me.id;
    let k = await S.kvGet(slot);
    if (k) {
      // make sure the key row still exists on the server
      const { data } = await this.sb.from('device_keys').select('id').eq('id', k.kid).maybeSingle();
      if (!data) k = null;
    }
    const hadOther = !!this.profile.current_key_id && (!k || k.kid !== this.profile.current_key_id);
    if (!k) {
      const kp = await E2E.generateDeviceKey();
      const jwk = await E2E.exportPublicJwk(kp.publicKey);
      const { data, error } = await this.sb.from('device_keys').insert({ user_id: this.me.id, public_key: jwk }).select('id').single();
      if (error) throw error;
      k = { kid: data.id, priv: kp.privateKey, pub: kp.publicKey, jwk };
      await S.kvSet(slot, k);
      await this.sb.from('profiles').update({ current_key_id: k.kid }).eq('id', this.me.id);
      this.profile.current_key_id = k.kid;
      if (hadOther) this.later(() => this.newDeviceNotice(), 400);
    } else if (hadOther) {
      this.later(() => this.replacedNotice(k), 400);
    }
    this.useKey(k);
  }
  useKey(k) {
    this.kid = k.kid; this.priv = k.priv; this.myJwk = k.jwk;
    this.pubs.set(k.kid, { pub: k.pub, jwk: k.jwk, uid: this.me.id });
  }
  later(fn, ms) { setTimeout(fn, ms); }

  newDeviceNotice() {
    const s = sheet(h('div', { class: 'dialog' }, h('div', { class: 'shield-hero' }, icon('lock', 36)),
      h('h3', null, t('New device, new keys')),
      h('p', null, t('You signed in on a new device (or cleared this browser). For your security, a fresh encryption key was created here.')),
      h('p', { class: 'muted' }, t('Messages sent before now were locked to your old device, so they can’t be read here — just like WhatsApp without a backup. New messages work normally. Your contacts will see that your security code changed.')),
      h('div', { class: 'row-end' }, h('button', { class: 'btn primary', onclick: () => s.close() }, t('Got it')))));
  }
  replacedNotice(k) {
    const s = sheet(h('div', { class: 'dialog' }, h('div', { class: 'shield-hero' }, icon('shield', 36)),
      h('h3', null, t('Your account is active on another device')),
      h('p', { class: 'muted' }, t('{app} works on one device at a time. New messages are being encrypted for your other device, so this one can’t read them.', { app: CONFIG.APP_NAME })),
      h('div', { class: 'row-end' },
        h('button', { class: 'btn ghost', onclick: () => { s.close(); this.signOut(); } }, t('Sign out here')),
        h('button', { class: 'btn primary', onclick: async () => { await this.sb.from('profiles').update({ current_key_id: k.kid }).eq('id', this.me.id); this.profile.current_key_id = k.kid; s.close(); toast(t('This device is now active')); } }, t('Use this device')))));
  }

  // ---------------------------------------------------------------- keys / members / decrypt
  async prefetchKeys(kids) {
    const need = [...new Set(kids.filter((k) => k && !this.pubs.has(k)))];
    if (!need.length) return;
    const { data } = await this.sb.from('device_keys').select('id,user_id,public_key').in('id', need);
    for (const r of data || []) {
      try { this.pubs.set(r.id, { pub: await E2E.importPublicJwk(r.public_key), jwk: r.public_key, uid: r.user_id }); } catch {}
    }
  }

  async decrypt(row) {
    if (row.deleted_at) return { deleted: true };
    if (row.kind === 'system') return { payload: { t: '' } };
    const ck = row.id + '|' + (row.edited_at || '');
    if (this.decCache.has(ck)) return this.decCache.get(ck);
    let res;
    try {
      await this.prefetchKeys([row.sender_kid]);
      res = { payload: await E2E.decryptMessage(row, this.me.id, this.kid, this.priv, this.pubs.get(row.sender_kid)?.pub) };
    } catch (e) { res = { err: e.code || 'bad' }; }
    if (this.decCache.size > 3000) this.decCache.delete(this.decCache.keys().next().value);
    this.decCache.set(ck, res);
    return res;
  }

  async members(chatId, fresh = false) {
    const c = this.memberCache.get(chatId);
    if (c && !fresh && Date.now() - c.at < 30e3) return c.list;
    const { data: mem, error } = await this.sb.from('chat_members').select('user_id,role').eq('chat_id', chatId);
    if (error) throw error;
    const ids = mem.map((m) => m.user_id);
    const { data: profs } = await this.sb.from('profiles').select('id,username,display_name,about,avatar_path,current_key_id,last_seen').in('id', ids);
    for (const p of profs || []) this.profiles.set(p.id, { ...this.profiles.get(p.id), ...p });
    await this.prefetchKeys((profs || []).map((p) => p.current_key_id));
    const list = mem.map((m) => {
      const p = this.profiles.get(m.user_id);
      const k = p?.current_key_id && this.pubs.get(p.current_key_id);
      return { uid: m.user_id, role: m.role, profile: p, kid: k ? p.current_key_id : null, pub: k?.pub, jwk: k?.jwk };
    });
    this.memberCache.set(chatId, { at: Date.now(), list });
    return list;
  }

  async inChunks(table, col, ids) {
    const out = [];
    for (let i = 0; i < ids.length; i += 100) {
      const { data } = await this.sb.from(table).select('*').in(col, ids.slice(i, i + 100));
      if (data) out.push(...data);
    }
    return out;
  }

  async profileOf(uid) {
    if (this.profiles.has(uid)) return this.profiles.get(uid);
    const { data } = await this.sb.from('profiles').select('id,username,display_name,about,avatar_path,current_key_id,last_seen').eq('id', uid).maybeSingle();
    if (data) this.profiles.set(uid, data);
    return data;
  }
  nameOf(uid) { if (uid === this.me?.id) return 'You'; const p = this.profiles.get(uid); return p?.display_name || (p?.username ? '@' + p.username : t('Someone')); }
  myName() { return this.profile?.display_name || this.profile?.username || t('Someone'); }
  hueOf(uid) { let x = 0; for (const c of uid || '') x = (x * 33 + c.charCodeAt(0)) >>> 0; return x % 360; }
  avatarUrl(p) { return p?.avatar_path && !this.contacts?.hidden(p) ? this.sb.storage.from('avatars').getPublicUrl(p.avatar_path).data.publicUrl : null; }
  chatName(c) { return c.is_group ? (c.title || t('Group')) : this.nameOf(c.peer_id); }

  // ---------------------------------------------------------------- sending
  async send(chatId, kind, payload, { blob = null, replyTo = null } = {}) {
    const id = uuid();
    const view = () => (this.view?.chat.id === chatId ? this.view : null);
    let item;
    try {
      let members;
      try { members = await this.members(chatId, !navigator.onLine ? false : Date.now() - (this.memberCache.get(chatId)?.at || 0) > 15e3); }
      catch (e) { members = this.memberCache.get(chatId)?.list; if (!members) throw e; }
      const recipients = this.recipientsFor(members);
      const missing = members.filter((m) => !m.pub && m.uid !== this.me.id);
      if (missing.length) toast(t('{names} hasn’t set up {app} on a device yet and won’t be able to read this.', { names: missing.map((m) => this.nameOf(m.uid)).join(', '), app: CONFIG.APP_NAME }), 4500);
      const now = new Date().toISOString();
      const localRow = { id, chat_id: chatId, sender_id: this.me.id, kind, created_at: now, reply_to: replyTo, media_size: blob?.size || null, keys: {}, media_path: null };
      view()?.addLocal(localRow, payload);
      item = { id, chatId, at: now };
      if (blob) {
        await S.mediaPut(id, blob);
        const enc = await E2E.encryptBlob(blob);
        payload = { ...payload, m: { ...payload.m, k: enc.key, iv: enc.iv, size: blob.size, mime: payload.m?.mime || blob.type } };
        item.path = `${chatId}/${this.me.id}/${uuid()}.bin`;
        item.data = enc.data;
        localRow.media_path = item.path;
        const v = view(); if (v?.msgs.get(id)) v.msgs.get(id).payload = payload;
      }
      const e = await E2E.encryptMessage({ chatId, msgId: id, payload, senderPriv: this.priv, senderKid: this.kid, recipients });
      item.row = { id, chat_id: chatId, sender_id: this.me.id, kind, ciphertext: e.ciphertext, iv: e.iv, keys: e.keys, sender_kid: this.kid, reply_to: replyTo, media_path: item.path || null, media_size: blob?.size || null };
      this.decCache.set(id + '|', { payload });
      this.bumpChat(chatId, { ...localRow, ...item.row, created_at: now }, payload);
      await this.deliver(item);
      return id;
    } catch (err) {
      console.warn('send failed', err);
      if (!item?.row) { view()?.removeLocal(id); toast(t('Could not encrypt the message: {e}', { e: err.message || err })); }
    }
  }

  // Who a message is encrypted for. BUG FIX (messages "disappearing" for the
  // sender): the sender's own copy used to be wrapped only for the account's
  // *active* key (profiles.current_key_id). When the same account was also
  // opened on another device (e.g. the Android app and the website each make
  // their own key), the sending device could not decrypt its own messages any
  // more once its in-memory cache was gone, so they turned into "can't be
  // decrypted" bubbles. Now the sending device always gets its own copy too.
  recipientsFor(members) {
    const me = this.me.id;
    const myPub = this.pubs.get(this.kid).pub;
    const r = members.filter((m) => m.pub).map((m) => ({ uid: m.uid, kid: m.kid, pub: m.pub }));
    const mine = r.find((x) => x.uid === me);
    if (!mine) r.push({ uid: me, kid: this.kid, pub: myPub });
    else if (mine.kid !== this.kid) r.push({ uid: me, slot: me + '#' + this.kid, kid: this.kid, pub: myPub });
    return r;
  }

  async deliver(item) {
    const view = () => (this.view?.chat.id === item.chatId ? this.view : null);
    try {
      if (item.data && !item.uploaded) {
        await uploadEncrypted(this.sb, item.path, item.data, (p) => view()?.setProgress(item.id, p));
        item.uploaded = true;
      }
      const { data, error } = await this.sb.from('messages').insert(item.row).select().single();
      if (error && error.code !== '23505') throw error;
      await S.outboxDel(item.id);
      view()?.markSent(item.id, data);
      haptic(5);
    } catch (err) {
      // BUG FIX: an expired session (phone asleep / app in background for an
      // hour) used to count as a hard failure, and the bubble was removed —
      // the message silently "disappeared". Refresh the session and retry once;
      // anything else is kept in the outbox (queued or failed + Retry), never dropped.
      if (!item.retried && isAuthError(err)) {
        item.retried = true;
        await this.sb.auth.refreshSession().catch(() => {});
        return this.deliver(item);
      }
      const soft = isNetworkError(err) || isAuthError(err);
      await S.outboxPut({ id: item.id, chatId: item.chatId, at: item.at, row: item.row, path: item.path, data: item.uploaded ? null : item.data, uploaded: !!item.uploaded, failed: !soft, error: soft ? null : String(err.message || err) });
      if (soft) { view()?.markQueued(item.id); this.noteError(err); }
      else {
        view()?.markFailed(item.id);
        toast(/blocked/i.test(err.message || '') ? t('You can’t message this contact.') : t('Message not sent: {e}', { e: err.message || 'error' }));
      }
    }
  }

  async retry(id) {
    const it = (await S.outboxAll()).find((i) => i.id === id);
    if (!it) return;
    it.failed = false;
    await S.outboxPut(it);
    if (this.view?.chat.id === it.chatId) this.view.markQueued(id);
    await this.deliver({ ...it });
  }

  async discard(id) {
    await S.outboxDel(id);
    this.view?.removeLocal(id);
  }

  async flushOutbox() {
    if (this.netState === 'offline' || this.flushing) return;
    this.flushing = true;
    try {
      const items = await S.outboxAll();
      for (const it of items.sort((a, b) => a.at.localeCompare(b.at))) {
        if (this.netState === 'offline') break;
        if (it.failed) continue;
        await this.deliver({ ...it });
      }
    } finally { this.flushing = false; }
  }

  async edit(chatId, m, text) {
    try {
      const members = await this.members(chatId, true);
      const recipients = this.recipientsFor(members);
      const payload = { ...m.payload, t: text };
      const e = await E2E.encryptMessage({ chatId, msgId: m.row.id, payload, senderPriv: this.priv, senderKid: this.kid, recipients });
      const { data, error } = await this.sb.from('messages').update({ ciphertext: e.ciphertext, iv: e.iv, keys: e.keys }).eq('id', m.row.id).select().single();
      if (error || !data) { toast(/2 minutes|window/.test(error?.message || '') || !data ? t('The 2-minute edit window has passed') : t('Edit failed: {e}', { e: error.message })); return null; }
      this.decCache.set(data.id + '|' + (data.edited_at || ''), { payload });
      haptic(8);
      return data;
    } catch (err) { toast(t('Edit failed')); return null; }
  }

  async forward(m) {
    const list = this.visibleChats();
    const picked = new Set();
    const go = h('button', { class: 'btn primary', disabled: true, onclick: async () => {
      s.close();
      let blob = null;
      if (m.payload.m?.p2p) return toast(t('Big files sent directly can’t be forwarded'));
      if (m.payload.m) {
        try { const { fetchMedia } = await import('./media.js'); blob = await fetchMedia(this, m); }
        catch { return toast(t('This media is no longer available to forward')); }
      }
      const payload = { t: m.payload.t || '', fw: true, m: m.payload.m ? { ...m.payload.m, k: undefined, iv: undefined } : undefined };
      for (const cid of picked) await this.send(cid, m.row.kind, payload, { blob });
      toast(t('Forwarded to {n} chat(s)', { n: picked.size }));
    } }, icon('forward', 18), ' Forward');
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, t('Forward to…')),
      h('div', { class: 'list pick' }, list.map((c) => {
        const cb = h('input', { type: 'checkbox', 'aria-label': this.chatName(c), onchange: () => { cb.checked ? picked.add(c.id) : picked.delete(c.id); go.disabled = !picked.size; } });
        return h('label', { class: 'list-item' }, avatar(this.chatName(c), c.is_group ? null : this.avatarUrl(this.profiles.get(c.peer_id)), 38), h('div', { class: 'grow' }, this.chatName(c)), cb);
      })), h('div', { class: 'row-end' }, go)));
  }

  // ---------------------------------------------------------------- receipts & media hygiene
  markRead = debounce(async (chatId) => {
    if (appHidden() || this.view?.chat.id !== chatId) return;
    const c = this.chats.get(chatId);
    if (c && c.unread) { c.unread = 0; this.renderChatItem(c); this.updateTitle(); }
    await this.sb.rpc('mark_read', { p_chat: chatId });
  }, 400);

  async reportFetched(row) {
    const { data } = await this.sb.rpc('mark_fetched', { p_message: row.id });
    if (data === true) this.purgeMedia([{ message_id: row.id, media_path: row.media_path }]);
  }

  async purgeMedia(items) {
    if (!items?.length) return;
    const { error } = await this.sb.storage.from('media').remove(items.map((i) => i.media_path));
    if (!error) await this.sb.rpc('mark_media_purged', { p_ids: items.map((i) => i.message_id) });
  }

  async cleanupMedia() {
    if (!navigator.onLine || !this.me) return;
    try {
      const { data } = await this.sb.rpc('media_cleanup_candidates');
      if (data?.length) await this.purgeMedia(data);
    } catch (e) { console.warn('cleanup', e); }
  }

  // ---------------------------------------------------------------- realtime
  subscribe() {
    const ch = this.sb.channel('db:' + this.me.id)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'messages' }, ({ new: row }) => this.onMessageInsert(row))
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'messages' }, ({ new: row }) => this.onMessageUpdate(row))
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'receipts' }, ({ new: r }) => { this.view?.onReceipt(r); this.onListReceipt(r); })
      .on('postgres_changes', { event: '*', schema: 'public', table: 'reactions' }, (p) => this.view?.onReaction(p.eventType, p.eventType === 'DELETE' ? p.old : p.new))
      .on('postgres_changes', { event: '*', schema: 'public', table: 'chat_members', filter: 'user_id=eq.' + this.me.id }, () => this.loadChats())
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'broadcasts' }, () => this.loadAnnouncements(true))
      .on('postgres_changes', { event: 'DELETE', schema: 'public', table: 'broadcasts' }, ({ old }) => this.removeAnnouncement(old?.id))
      .subscribe((status) => { if (status === 'SUBSCRIBED' && this.wasDown) { this.wasDown = false; this.loadChats(); this.view && this.openChat(this.view.chat.id, false); } if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') this.wasDown = true; });
    this.subs.push(ch);
    // chat_prefs / blocks come from the 2026-12-19 SQL. They are on their OWN
    // channel: if those tables are missing, Realtime refuses the whole channel,
    // and new messages must never depend on them.
    const ch2 = this.sb.channel('prefs:' + this.me.id)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'chat_prefs', filter: 'user_id=eq.' + this.me.id }, (p) => { this.prefs.apply(p.eventType === 'DELETE' ? p.old : p.new, p.eventType === 'DELETE'); this.renderChatList(); this.updateTitle(); })
      .on('postgres_changes', { event: '*', schema: 'public', table: 'blocks', filter: 'blocker=eq.' + this.me.id }, () => this.prefs.load().then(() => this.view?.refreshBlocked?.()))
      .subscribe();
    this.subs.push(ch2);
  }

  async onMessageInsert(row) {
    if (!this.chats.has(row.chat_id)) { await this.loadChats(); }
    const mine = row.sender_id === this.me.id;
    const d = await this.decrypt(row);
    const open = this.view?.chat.id === row.chat_id && !appHidden();
    const c = this.chats.get(row.chat_id);
    if (c && !mine && !open && !this.decCache.has(row.id + '|seen')) { c.unread = (c.unread || 0) + 1; this.decCache.set(row.id + '|seen', true); }
    if (c && !mine) c.lastTick = null;
    if (mine && c) c.lastTick = 'sent';
    this.bumpChat(row.chat_id, row, d.payload, d.err);
    if (this.view?.chat.id === row.chat_id) this.view.onInsert(row);
    else addCachedMsg(this.me.id, row.chat_id, { row, payload: d.payload, err: d.err, deleted: d.deleted });
    if (d.payload?.m?.p2p && !mine) this.p2p?.noteIncoming(row, d.payload);
    if (!mine) {
      this.deliveredSoon();
      if (open) this.markRead(row.chat_id);
      else if (!this.prefs.isMuted(row.chat_id) && !this.prefs.isBlocked(row.sender_id)) {
        const hidden = this.prefs.isHidden(row.chat_id);
        if (!hidden) this.blip();
        const name = hidden ? CONFIG.APP_NAME : c ? this.chatName(c) : t('New message');
        const sysLine = d.payload?.sys ? this.groupNoticeText(d.payload.sys, row.sender_id) : '';
        const body = hidden ? t('New message') : sysLine || (d.payload?.t ? (c?.is_group ? this.nameOf(row.sender_id) + ': ' : '') + d.payload.t.slice(0, 80) : mediaLabel(row.kind));
        this.notify(name, body, row.chat_id);
      }
    }
  }

  onListReceipt(r) {
    for (const c of this.chats.values()) {
      if (c.last?.id !== r.message_id || c.last.sender_id !== this.me.id) continue;
      (c.rc || (c.rc = new Map())).set(r.user_id, r);
      c.lastTick = this.tickOf(c);
      this.renderChatItem(c);
    }
  }
  tickOf(c) {
    const rs = [...(c.rc?.values() || [])];
    const n = Math.max(1, (c.member_count || 2) - 1);
    if (rs.length >= n && rs.every((r) => r.read_at)) return 'read';
    if (rs.length >= n && rs.every((r) => r.delivered_at)) return 'delivered';
    return 'sent';
  }
  deliveredSoon = debounce(() => this.sb.rpc('mark_delivered', { p_chat: null }), 300);

  async onMessageUpdate(row) {
    // Realtime UPDATE payloads can leave out large unchanged columns (TOAST),
    // e.g. when only media_purged / deleted_at changes. Merge instead of
    // replacing, so the ciphertext we already have is never lost.
    const c = this.chats.get(row.chat_id);
    if (c?.last?.id === row.id) { const merged = { ...c.last, ...row }; const d = await this.decrypt(merged); c.last = merged; c.lastPayload = d.payload; c.lastErr = d.err; this.renderChatItem(c); }
    this.view?.onUpdate(row);
  }

  startPresence() {
    const me = this.me.id;
    const ch = this.sb.channel('presence:' + me, chOpts({ presence: { key: me } }));
    const track = () => ch.track({ at: Date.now() }).catch(() => {});
    ch.subscribe((status) => { if (status === 'SUBSCRIBED' && !appHidden()) track(); });
    this.subs.push(ch);
    const seen = () => this.sb.from('profiles').update({ last_seen: new Date().toISOString() }).eq('id', me).then(() => {}, () => {});
    this.onVis = () => {
      if (appHidden()) { ch.untrack().catch(() => {}); seen(); if (this.prefs) this.prefs.unlocked = false; if (this.view?.chat && this.prefs?.isHidden(this.view.chat.id)) this.closeChat(); }
      else { this.sb.auth.startAutoRefresh?.(); this.freshenSession(); track(); seen(); this.flushOutbox(); if (this.view) this.markRead(this.view.chat.id); }
    };
    document.addEventListener('visibilitychange', this.onVis);
    this.offAppState = onAppState(() => this.onVis());
    this.intervals.push(setInterval(() => { if (!appHidden()) seen(); }, 120e3));
    // Stay signed in: refresh before the 1 h token runs out (also on tab focus, see onVis).
    this.intervals.push(setInterval(() => { if (!appHidden()) this.freshenSession(); }, 240e3));
    seen();
  }

  /** Refresh the session when the tab comes back (a phone that slept through
   *  the token refresh): getSession() renews an expired token, and one that
   *  expires within 6 min is renewed now. Network errors are ignored (the
   *  session stays; supabase-js retries), only "Sign out" ends it. */
  async freshenSession() {
    try {
      const { data: { session } } = await this.sb.auth.getSession();
      if (session && session.expires_at && session.expires_at * 1000 - Date.now() < 6 * 60e3) await this.sb.auth.refreshSession();
      const s2 = (await this.sb.auth.getSession()).data.session;
      if (s2) this.sb.realtime?.setAuth?.(s2.access_token);
    } catch (e) { /* offline: try again on the next focus / tick */ }
  }

  // ---------------------------------------------------------------- Vayro Official (broadcasts)
  async loadAnnouncements(live = false) {
    const { data, error } = await this.sb.rpc('my_announcements', { p_limit: 50 });
    if (error) { console.warn('announcements', error.message); this.noteError(error); return; }
    cachePut(this.me.id, 'announcements', data || []);
    const before = new Set(this.announcements.map((a) => a.id));
    this.announcements = data || [];
    const fresh = this.announcements.filter((a) => !before.has(a.id));
    if (this.view?.chat.id === OFFICIAL_ID) { this.view.render(); if (fresh.length) this.markAnnouncementsRead(); }
    else if (live && fresh.length) { this.blip(); this.notify(officialName(), fresh[0].title + ': ' + fresh[0].body.slice(0, 80), OFFICIAL_ID); }
    this.renderChatList(); this.updateTitle();
  }
  /** An admin deleted an announcement: drop it at once, then reload. */
  removeAnnouncement(id) {
    if (id != null) {
      const next = withoutAnnouncement(this.announcements, id);
      if (next.length !== this.announcements.length) {
        this.announcements = next;
        cachePut(this.me.id, 'announcements', next);
        if (this.view?.chat.id === OFFICIAL_ID) this.view.render();
        this.renderChatList(); this.updateTitle();
      }
    }
    this.loadAnnouncements();
  }
  officialUnread() { return this.announcements.filter((a) => !a.is_read).length; }
  async markAnnouncementsRead() {
    if (!this.officialUnread()) return;
    this.announcements.forEach((a) => { a.is_read = true; });
    this.renderChatList(); this.updateTitle();
    await this.sb.rpc('mark_announcements_read');
  }

  renderBlocked(reason) {
    root.replaceChildren(h('main', { class: 'auth' }, h('div', { class: 'auth-card glass blocked-card' },
      h('div', { class: 'shield-hero danger' }, icon('lock', 36)),
      h('h2', null, t('This account is blocked')),
      h('p', { class: 'muted' }, t('Your {app} account has been blocked by the {app} team, so you can’t send or receive messages right now.', { app: CONFIG.APP_NAME })),
      reason ? h('p', { class: 'blocked-reason' }, h('b', null, t('Reason:') + ' '), reason) : null,
      h('p', { class: 'small muted' }, t('If you think this is a mistake, write to the Grievance Officer: '), h('a', { href: 'mailto:' + CONFIG.GRIEVANCE_EMAIL }, CONFIG.GRIEVANCE_EMAIL), t('. You can still ask for your data to be deleted.')),
      h('p', { class: 'small muted', lang: 'gu' }, 'તમારું એકાઉન્ટ બ્લોક કરવામાં આવ્યું છે. ભૂલ લાગે તો ઉપરના ઈમેલ પર લખો.'),
      h('div', { class: 'row-end' },
        h('a', { class: 'btn ghost', href: 'privacy.html', target: '_blank', rel: 'noopener' }, t('Privacy policy')),
        h('button', { class: 'btn primary', onclick: async () => { await this.sb.auth.signOut().catch(() => {}); this.teardown(); this.renderAuth(); } }, t('Sign out'))))));
  }

  // ---------------------------------------------------------------- notifications & sounds
  async notify(title, body, tag) {
    if (!appHidden()) return;
    if (isNative) { nativeNotify(tag, title, body); return; }
    if (!('Notification' in window) || Notification.permission !== 'granted') return;
    try { const reg = await navigator.serviceWorker?.getRegistration(); reg?.showNotification(title, { body, tag, icon: 'icons/icon-192.png', badge: 'icons/favicon-32.png', data: { chat: tag } }); } catch {}
  }
  blip() {
    if (appHidden()) return;
    try {
      const ctx = this.actx || (this.actx = new (window.AudioContext || window.webkitAudioContext)());
      const o = ctx.createOscillator(), g = ctx.createGain(), t = ctx.currentTime;
      o.frequency.setValueAtTime(880, t); o.frequency.exponentialRampToValueAtTime(1320, t + 0.08);
      g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(0.08, t + 0.01); g.gain.exponentialRampToValueAtTime(0.0001, t + 0.18);
      o.connect(g).connect(ctx.destination); o.start(t); o.stop(t + 0.2);
    } catch {}
  }

  // ---------------------------------------------------------------- single shared audio player
  playAudio(owner) {
    this.stopAudio();
    const a = this.audio || (this.audio = new Audio());
    this.audioOwner = owner;
    a.src = owner.url;
    a.ontimeupdate = () => owner.onTime(a.currentTime, isFinite(a.duration) ? a.duration : 0);
    a.onplay = () => owner.onState(true);
    a.onpause = () => owner.onState(false);
    a.onended = () => { owner.onState(false); owner.onEnd(); this.audioOwner = null; };
    a.play().catch(() => toast(t('Tap again to play')));
  }
  toggleAudio() { const a = this.audio; if (!a) return; a.paused ? a.play() : a.pause(); }
  seekAudio(f) { const a = this.audio; if (a && isFinite(a.duration)) a.currentTime = Math.max(0, Math.min(1, f)) * a.duration; }
  stopAudio() {
    const a = this.audio; if (!a) return;
    a.pause(); const o = this.audioOwner; this.audioOwner = null;
    a.removeAttribute('src'); a.load();
    o?.onState(false); o?.onEnd();
  }

  // ---------------------------------------------------------------- AUTH SCREENS
  renderAuth() {
    const email = h('input', { class: 'field', type: 'email', autocomplete: 'email', placeholder: 'you@example.com', 'aria-label': t('Email'), required: true });
    const pass = h('input', { class: 'field', type: 'password', autocomplete: 'current-password', placeholder: t('Password (min 8 characters)'), 'aria-label': t('Password'), minlength: 8 });
    const agree = h('input', { type: 'checkbox' });
    const msg = h('p', { class: 'auth-msg', role: 'alert' });
    let mode = 'signin';
    const consent = consentBlock(agree);
    const setMode = (m) => {
      mode = m;
      tabs.querySelectorAll('button').forEach((b) => b.setAttribute('aria-selected', b.dataset.m === m));
      pass.hidden = m === 'code';
      pass.autocomplete = m === 'signup' ? 'new-password' : 'current-password';
      consent.hidden = m === 'signin';
      submit.textContent = m === 'signin' ? t('Sign in') : m === 'signup' ? t('Create account') : t('Email me a code');
      msg.textContent = '';
    };
    const tabs = h('div', { class: 'seg', role: 'tablist' },
      h('button', { type: 'button', dataset: { m: 'signin' }, onclick: () => setMode('signin') }, t('Sign in')),
      h('button', { type: 'button', dataset: { m: 'signup' }, onclick: () => setMode('signup') }, t('Create account')),
      h('button', { type: 'button', dataset: { m: 'code' }, onclick: () => setMode('code') }, t('Email code')));
    const submit = h('button', { class: 'btn primary wide', type: 'submit' }, t('Sign in'));
    const form = h('form', { class: 'auth-form', onsubmit: async (e) => {
      e.preventDefault(); msg.textContent = '';
      const em = email.value.trim().toLowerCase();
      if (!em) return;
      if (mode !== 'signin' && !agree.checked) { msg.textContent = t(t('Please read the privacy notice and tick “I agree” to continue.')); consent.classList.add('shake'); setTimeout(() => consent.classList.remove('shake'), 400); return; }
      if (mode !== 'signin') localStorage.setItem('hush.consent', JSON.stringify({ v: CONFIG.PRIVACY_VERSION, at: new Date().toISOString() }));
      submit.disabled = true;
      try {
        if (mode === 'signin') {
          const { error } = await this.sb.auth.signInWithPassword({ email: em, password: pass.value });
          if (error) throw error;
        } else if (mode === 'signup') {
          if (pass.value.length < 8) throw new Error(t('Use at least 8 characters for your password.'));
          const { data, error } = await this.sb.auth.signUp({ email: em, password: pass.value, options: { emailRedirectTo: location.origin + location.pathname } });
          if (error) throw error;
          if (!data.session) msg.textContent = t(t('Check your inbox and tap the confirmation link, then sign in here.'));
        } else {
          const { error } = await this.sb.auth.signInWithOtp({ email: em, options: { emailRedirectTo: location.origin + location.pathname, shouldCreateUser: true } });
          if (error) throw error;
          this.renderOtp(em);
        }
      } catch (err) { msg.textContent = err.message || String(err); haptic([10, 40, 10]); }
      finally { submit.disabled = false; }
    } }, email, pass, submit, msg);
    root.replaceChildren(h('main', { class: 'auth' },
      h('div', { class: 'auth-card glass' },
        h('div', { class: 'brand' }, h('div', { class: 'logo-orb' }), h('div', null, h('h1', null, CONFIG.APP_NAME), h('p', { class: 'muted' }, t('Private chat, beautifully simple.')))),
        h('ul', { class: 'perks' },
          h('li', null, icon('lock', 16), ' ' + t('End-to-end encrypted messages, media & calls')),
          h('li', null, icon('shield', 16), ' ' + t('No ads. No tracking. Media auto-deletes from the server'))),
        tabs, form, consent,
        h('p', { class: 'small muted center' }, h('a', { href: 'privacy.html' }, t('Privacy policy')), ' · ', h('button', { class: 'linkish', type: 'button', onclick: () => applyTheme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark') }, t('Light / dark'))))));
    setMode('signin');
  }

  renderOtp(em) {
    const code = h('input', { class: 'field otp', inputmode: 'numeric', autocomplete: 'one-time-code', maxlength: 10, placeholder: '••••••', 'aria-label': t('Code from email') });
    const msg = h('p', { class: 'auth-msg', role: 'alert' });
    root.replaceChildren(h('main', { class: 'auth' }, h('div', { class: 'auth-card glass' },
      h('h2', null, t('Check your email')),
      h('p', { class: 'muted' }, t('We sent a sign-in link and code to {email}. Tap the link, or type the code here.', { email: em })),
      h('form', { class: 'auth-form', onsubmit: async (e) => {
        e.preventDefault();
        const { error } = await this.sb.auth.verifyOtp({ email: em, token: code.value.trim(), type: 'email' });
        if (error) msg.textContent = error.message;
      } }, code, h('button', { class: 'btn primary wide', type: 'submit' }, t('Verify')), msg),
      h('button', { class: 'btn ghost wide', onclick: () => this.renderAuth() }, t('Back')))));
  }

  renderProfileSetup() {
    const p = this.profile;
    const needConsent = !p.consent_at;
    const pre = (() => { try { return JSON.parse(localStorage.getItem('hush.consent')); } catch { return null; } })();
    const agree = h('input', { type: 'checkbox', checked: !!pre });
    const uname = h('input', { class: 'field', placeholder: 'username', value: p.username || (this.me.email || '').split('@')[0].toLowerCase().replace(/[^a-z0-9_]/g, '').slice(0, 20), 'aria-label': t('Username'), autocapitalize: 'off', spellcheck: false });
    const dname = h('input', { class: 'field', placeholder: t('Your name'), value: p.display_name || '', maxlength: 40, 'aria-label': t('Display name') });
    const about = h('input', { class: 'field', placeholder: t('About (optional)'), value: p.about || t('Hey there! I’m on {app}', { app: CONFIG.APP_NAME }), maxlength: 140, 'aria-label': t('About') });
    const msg = h('p', { class: 'auth-msg', role: 'alert' });
    let avatarBlob = null;
    const av = h('div', { class: 'avatar-pick' }, avatar(dname.value || uname.value, this.avatarUrl(p), 96));
    const fileIn = h('input', { type: 'file', accept: 'image/*', hidden: true, onchange: async () => {
      const f = fileIn.files[0]; if (!f) return;
      const c = await compressImage(f, 320, 0.85); avatarBlob = c.blob;
      const url = URL.createObjectURL(avatarBlob);
      av.replaceChildren(h('div', { class: 'avatar', style: { width: '96px', height: '96px' } }, h('img', { src: url, alt: '' })));
    } });
    const save = h('button', { class: 'btn primary wide', type: 'submit' }, t('Continue'));
    root.replaceChildren(h('main', { class: 'auth' }, h('form', { class: 'auth-card glass', onsubmit: async (e) => {
      e.preventDefault(); msg.textContent = '';
      const u = uname.value.trim().toLowerCase();
      if (!/^[a-z0-9_]{3,20}$/.test(u)) { msg.textContent = t(t('Username: 3–20 characters, letters a–z, numbers or _')); return; }
      if (needConsent && !agree.checked) { msg.textContent = t(t('Please tick “I agree” to continue.')); return; }
      save.disabled = true;
      try {
        let avatar_path = p.avatar_path || null;
        if (avatarBlob) {
          avatar_path = `${this.me.id}/${uuid()}.jpg`;
          const { error } = await this.sb.storage.from('avatars').upload(avatar_path, avatarBlob, { contentType: 'image/jpeg', upsert: false });
          if (error) throw error;
          if (p.avatar_path) this.sb.storage.from('avatars').remove([p.avatar_path]);
        }
        const patch = { username: u, display_name: dname.value.trim() || u, about: about.value.trim(), avatar_path };
        if (needConsent) Object.assign(patch, { consent_version: CONFIG.PRIVACY_VERSION, consent_at: new Date().toISOString() });
        const { data, error } = await this.sb.from('profiles').update(patch).eq('id', this.me.id).select().single();
        if (error) throw error.code === '23505' ? new Error(t('That username is taken — try another.')) : error;
        this.profile = data; localStorage.removeItem('hush.consent');
        await this.enterApp();
      } catch (err) { msg.textContent = err.message || String(err); }
      finally { save.disabled = false; }
    } },
    h('h2', null, t('Set up your profile')),
    h('p', { class: 'muted' }, t('People can find you by your username or email.')),
    h('button', { type: 'button', class: 'avatar-btn', onclick: () => fileIn.click(), 'aria-label': t('Choose profile photo') }, av, h('span', { class: 'small muted' }, t('Add photo (optional)'))), fileIn,
    h('label', { class: 'lbl' }, t('Username'), uname), h('label', { class: 'lbl' }, t('Name'), dname), h('label', { class: 'lbl' }, t('About'), about),
    needConsent ? consentBlock(agree) : null, save, msg)));
  }

  // ---------------------------------------------------------------- SHELL
  // Desktop (> 768 px) keeps the two-pane layout with the old header.
  // Phones (≤ 768 px) get a WhatsApp-style header (⋯, camera pill, +, big
  // title, rounded search) and a floating liquid-glass tab bar.
  renderShell() {
    this.tab = this.tab || 'chats';
    this.filter = this.filter || 'all';
    this.showArchived = false;
    this.searchIn = h('input', { class: 'search', type: 'search', placeholder: t('Search'), 'aria-label': t('Search chats'), oninput: () => this.renderChatList() });
    this.listEl = h('div', { class: 'chat-list', role: 'list' });
    this.offlineEl = h('div', { class: 'offline-bar', hidden: true, role: 'status' }, h('span', { class: 'spinner tiny' }), h('span'));
    this.netLineEl = h('div', { class: 'net-line', hidden: true, role: 'status' }, h('span', { class: 'spinner tiny' }), h('span'));
    this.meAv = h('button', { class: 'me-btn', type: 'button', 'aria-label': t('Settings'), onclick: () => this.openSettings() }, avatar(this.myName(), this.avatarUrl(this.profile), 38));
    const wordmark = h('h1', { class: 'wordmark' }, h('span', { class: 'wm-logo', 'aria-hidden': 'true' }), CONFIG.APP_NAME);
    const themeBtn = iconBtn(document.documentElement.dataset.theme === 'light' ? 'moon' : 'sun', t('Light / dark'), (e) => { this.toggleTheme(); e.currentTarget.replaceChildren(icon(document.documentElement.dataset.theme === 'light' ? 'moon' : 'sun')); });
    const desktopHead = h('header', { class: 'list-head' }, this.meAv, wordmark, h('div', { class: 'grow' }),
      iconBtn('dots', t('More'), (e) => this.moreMenu(e.currentTarget)), themeBtn, iconBtn('settings', t('Settings'), () => this.openSettings()));
    this.mTitle = h('h1', { class: 'm-title' }, t('Chats'));
    const mHead = h('header', { class: 'm-head' },
      h('div', { class: 'm-top' },
        h('button', { class: 'm-round lg-glass', type: 'button', 'aria-label': t('More'), onclick: (e) => this.moreMenu(e.currentTarget) }, icon('dots', 22)),
        h('div', { class: 'grow' }),
        h('div', { class: 'm-pill lg-glass' },
          h('button', { type: 'button', 'aria-label': t('Camera'), onclick: () => this.cameraShot() }, icon('camera', 23))),
        h('button', { class: 'm-round m-plus', type: 'button', 'aria-label': t('New chat'), onclick: () => this.newChat() }, icon('plus', 24))),
      this.mTitle, this.netLineEl);
    this.bindTitleGesture(this.mTitle); this.bindTitleGesture(wordmark);
    this.searchWrap = h('div', { class: 'search-wrap' }, icon('search', 18), this.searchIn);
    this.chipsEl = h('div', { class: 'chips', role: 'tablist' });
    this.tabBody = h('div', { class: 'tab-body' });
    const listPane = h('aside', { class: 'pane-list glass' },
      desktopHead, mHead, this.searchWrap, this.chipsEl, this.offlineEl, this.listEl, this.tabBody,
      h('button', { class: 'fab', type: 'button', 'aria-label': t('New chat'), onclick: () => this.newChat() }, icon('plus', 26)));
    this.chatPane = h('main', { class: 'pane-chat' }, this.emptyState());
    this.tabbar = h('nav', { class: 'tabbar', 'aria-label': t('Sections') });
    this.shell = h('div', { class: 'shell', dataset: { tab: this.tab } }, listPane, this.chatPane, this.tabbar);
    root.replaceChildren(this.shell);
    this.bindListGestures();
    this.renderTabbar();
    if (this.tab !== 'chats') this.renderTabBody();
    if (!this.onPop) {
      this.onPop = () => { if (this.view && !history.state?.chat) this.closeChat(true); };
      addEventListener('popstate', this.onPop);
    }
  }

  toggleTheme() {
    const tm = applyTheme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark');
    localStorage.setItem(THEME_KEY, tm); haptic();
    return tm;
  }

  emptyState() {
    return h('div', { class: 'empty' }, h('div', { class: 'empty-orb' }, h('div', { class: 'logo-orb big' })),
      h('h2', null, t('Say hello')), h('p', { class: 'muted' }, t('Pick a chat, or start a new one with the + button.')),
      h('p', { class: 'small muted' }, icon('lock', 13), ' ', t('Your messages are end-to-end encrypted')));
  }

  /** Quiet network line under the title (and in the open chat's header), like WhatsApp. */
  netText() { return this.netState === 'offline' ? t('Waiting for network…') : this.netState === 'connecting' ? t('Connecting…') : ''; }
  setOffline() {
    const txt = this.netText();
    for (const el of [this.offlineEl, this.netLineEl]) if (el) { el.hidden = !txt; el.lastChild.textContent = txt; }
    document.body.classList.toggle('is-offline', this.netState === 'offline');
    this.view?.renderStatus?.();
  }

  // ---------------------------------------------------------------- tabs (mobile)
  showTab(tab) {
    if (tab === this.tab && tab === 'chats') { this.listEl.scrollTo({ top: 0, behavior: 'smooth' }); return; }
    const order = ['updates', 'calls', 'chats', 'you'];
    const dir = Math.sign(order.indexOf(tab) - order.indexOf(this.tab));
    this.tab = tab; this.shell.dataset.tab = tab;
    // Start the glass selector first: it runs on the compositor, so drawing the
    // new section below can't make it stutter.
    this.renderTabbar();
    // Section switch: the new content slides in from the side of its tab (like the app).
    if (dir && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
      const pane = this.shell.querySelector('.pane-list');
      pane?.style.setProperty('--tab-dir', String(dir));
      pane?.classList.remove('tab-enter'); void pane?.offsetWidth; pane?.classList.add('tab-enter');
    }
    this.mTitle.textContent = { chats: t('Chats'), updates: t('Updates'), calls: t('Calls'), you: t('You') }[tab];
    if (tab === 'calls') { localStorage.setItem('hush.callsSeen', String(Date.now())); }
    if (tab !== 'chats') this.renderTabBody();
    this.renderTabbar();
  }

  renderTabbar() {
    if (!this.tabbar) return;
    const unread = this.visibleChats().filter((c) => !this.prefs.isArchived(c.id) && !this.prefs.isMuted(c.id) && (c.unread || this.prefs.get(c.id).marked_unread)).length;
    const order = ['updates', 'calls', 'chats', 'you'];
    // BUG FIX (selector not sliding): the bar used to be rebuilt with
    // replaceChildren() on every title / badge update, which also detached and
    // re-inserted the glass pill mid-move. Now the pill and the four buttons are
    // made once and only updated in place, so a move is never interrupted.
    if (!this.tabPill) {
      this.tabPill = h('span', { class: 'tab-pill', 'aria-hidden': 'true' });
      this.tabEls = {};
      const mk = (id) => h('button', { class: 'tab', type: 'button', role: 'tab', dataset: { tab: id }, onclick: () => { haptic(4); this.showTab(id); } },
        h('span', { class: 'tab-ic' }), h('span', { class: 'tab-label' }));
      for (const id of order) this.tabEls[id] = mk(id);
      this.tabbar.setAttribute('role', 'tablist');
      this.tabbar.replaceChildren(this.tabPill, ...order.map((id) => this.tabEls[id]));
      this.bindTabDrag();
      addEventListener('resize', () => this.moveTabPill(true));
    }
    const badges = { updates: this.officialUnread() + (this.tab === 'updates' ? 0 : this.status?.unseenPeople() || 0), calls: this.missedCalls(), chats: unread, you: 0 };
    const labels = { updates: t('Updates'), calls: t('Calls'), chats: t('Chats'), you: t('You') };
    const avKey = this.myName() + '|' + (this.avatarUrl(this.profile) || '');
    for (const id of order) {
      const el = this.tabEls[id], on = this.tab === id;
      el.classList.toggle('active', on); el.setAttribute('aria-selected', String(on));
      const lab = el.querySelector('.tab-label'); if (lab.textContent !== labels[id]) lab.textContent = labels[id];
      const ic = el.querySelector('.tab-ic'), b = badges[id], bt = b ? (b > 99 ? '99+' : String(b)) : '';
      const key = (id === 'you' ? avKey : id) + '#' + bt;
      if (ic.dataset.k !== key) {
        ic.dataset.k = key;
        ic.replaceChildren(id === 'you' ? avatar(this.myName(), this.avatarUrl(this.profile), 27, 'tab-av') : icon({ updates: 'updates', calls: 'phone', chats: 'chat' }[id], 25), bt ? h('span', { class: 'tbadge' }, bt) : '');
      }
    }
    this.moveTabPill();
  }

  /** Liquid-glass selector (port of the app's glass_nav). It moves with a
   *  compositor animation on `transform` only (Web Animations API), so it stays
   *  smooth while the new section is being drawn: it stretches towards the new
   *  tab, bulges a little, overshoots and settles. */
  pillGeom() {
    const bar = this.tabbar, tabs = order4().map((id) => this.tabEls?.[id]);
    const a = tabs[0]; if (!a || !a.offsetWidth) return null;
    return { x0: a.offsetLeft, tw: a.offsetWidth + 2, w: a.offsetWidth, bar };
  }

  pillX(at) { const g = this.pillGeom(); return g ? g.x0 + at * g.tw : 0; }

  /** Where the pill is on screen right now, in tab units (also mid-animation). */
  pillNow() {
    const g = this.pillGeom(), pill = this.tabPill; if (!g || !pill) return null;
    const m = new DOMMatrixReadOnly(getComputedStyle(pill).transform);
    return (m.m41 - g.x0) / g.tw;
  }

  setPillAt(at, stretch = 1, bulge = 1) {
    const g = this.pillGeom(), pill = this.tabPill; if (!g || !pill) return;
    pill.style.width = g.w + 'px';
    pill.style.transform = `translate3d(${g.x0 + at * g.tw}px,0,0) scale(${stretch},${bulge})`;
    const over = Math.max(0, Math.min(3, Math.round(at)));
    order4().forEach((id, i) => this.tabEls[id].classList.toggle('under', i === over));
  }

  moveTabPill(instant = false) {
    const pill = this.tabPill; if (!pill || !this.pillGeom()) return;
    const to = Math.max(0, order4().indexOf(this.tab));
    if (this.pillDrag != null) return;
    if (this.pillTarget === to && !instant && this.pillAnim?.playState === 'running') return; // already going there
    const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
    const from = this.pillAnim?.playState === 'running' ? this.pillNow() : (this.pillAt ?? to);
    this.pillAnim?.cancel(); this.pillAnim = null;
    this.pillTarget = to; this.pillAt = to;
    this.setPillAt(to);
    if (instant || reduce || from == null || Math.abs(from - to) < 0.01) return;
    const g = this.pillGeom(), x = (at) => g.x0 + at * g.tw;
    const d = to - from, dist = Math.abs(d), dir = Math.sign(d);
    const sx = 1 + Math.min(0.55, 0.22 + dist * 0.14);         // stretch along the move
    const tr = (at, a, b = 1) => `translate3d(${x(at)}px,0,0) scale(${a},${b})`;
    this.pillAnim = pill.animate([
      { transform: tr(from, 1), offset: 0, easing: 'cubic-bezier(.3,0,.2,1)' },
      { transform: tr(from + d * 0.5, sx, 1.07), offset: 0.42, easing: 'cubic-bezier(.2,.6,.3,1)' },
      { transform: tr(to + dir * 0.06, 0.94, 1.02), offset: 0.78, easing: 'cubic-bezier(.4,0,.4,1)' },
      { transform: tr(to, 1, 1), offset: 1 },
    ], { duration: Math.min(620, 420 + dist * 60), fill: 'none' });
    this.pillAnim.onfinish = () => { this.pillAnim = null; };
  }

  /** Drag the selector with a finger; it snaps to the nearest tab (like the app). */
  bindTabDrag() {
    const bar = this.tabbar; let x0 = 0, at0 = 0, moved = false;
    const order = order4();
    bar.addEventListener('pointerdown', (e) => {
      x0 = e.clientX; moved = false; this.pillDragging = true;
      at0 = this.pillAnim?.playState === 'running' ? this.pillNow() : (this.pillAt ?? order.indexOf(this.tab));
    });
    bar.addEventListener('pointermove', (e) => {
      if (!this.pillDragging) return;
      const g = this.pillGeom(); if (!g) return;
      const dx = e.clientX - x0;
      if (!moved && Math.abs(dx) < 10) return;
      if (!moved) { this.pillAnim?.cancel(); this.pillAnim = null; }
      moved = true; this.pillDrag = Math.max(-0.15, Math.min(order.length - 0.85, at0 + dx / g.tw));
      this.setPillAt(this.pillDrag, 1.06, 1.08);
    });
    const end = () => {
      if (!this.pillDragging) return; this.pillDragging = false;
      if (!moved || this.pillDrag == null) { this.pillDrag = null; return; }
      const target = Math.max(0, Math.min(order.length - 1, Math.round(this.pillDrag)));
      this.pillAt = this.pillDrag; this.pillDrag = null; this.pillTarget = null; moved = false;
      this.pillDragSuppress = true; setTimeout(() => { this.pillDragSuppress = false; }, 60);
      haptic(4);
      if (order[target] === this.tab) this.moveTabPill(); else this.showTab(order[target]);
    };
    bar.addEventListener('pointerup', end); bar.addEventListener('pointercancel', end);
    bar.addEventListener('click', (e) => { if (this.pillDragSuppress) e.stopPropagation(); }, true);
  }

  renderTabBody() {
    const b = this.tabBody; if (!b) return;
    if (this.tab === 'updates') {
      const list = this.announcements;
      this.status?.load();
      b.replaceChildren(statusSection(this), h('div', { class: 'tab-sec' },
        h('h3', { class: 'sec-h' }, t('Announcements')),
        list.length ? list.map((a) => h('button', { class: 'upd-card' + (a.is_read ? '' : ' unread'), type: 'button', onclick: () => this.openChat(OFFICIAL_ID) },
          officialAvatar(44),
          h('div', { class: 'grow' }, h('div', { class: 'ci-top' }, h('b', { class: 'ci-name' }, officialName(), ' ', verifiedBadge(14)), h('time', { class: 'ci-time' }, fmtListTime(a.created_at))),
            h('div', { class: 'upd-title' }, a.title), h('div', { class: 'upd-body' }, a.body)))) :
          h('p', { class: 'muted pad center' }, t('No updates yet.'))));
      if (this.officialUnread()) this.markAnnouncementsRead();
    } else if (this.tab === 'calls') {
      const log = this.callLog();
      b.replaceChildren(h('div', { class: 'tab-sec' },
        h('h3', { class: 'sec-h' }, t('Recent')),
        log.length ? log.map((c) => {
          const missed = c.result === 'missed' || c.result === 'declined-in';
          return h('div', { class: 'call-row' },
            avatar(this.nameOf(c.peer), this.avatarUrl(this.profiles.get(c.peer)), 46),
            h('div', { class: 'grow' }, h('b', { class: missed ? 'missed' : '' }, this.nameOf(c.peer)),
              h('small', { class: 'muted block' }, icon(c.out ? 'callOut' : 'callIn', 13), ' ', c.out ? t('Outgoing') : missed ? t('Missed') : t('Incoming'), c.dur ? ' · ' + fmtDur(c.dur) : '', ' · ', fmtListTime(c.at))),
            iconBtn(c.video ? 'video' : 'phone', t('Call'), () => this.calls?.start(c.peer, !!c.video)));
        }) : h('p', { class: 'muted pad center' }, t('No calls yet. Start one from a chat.'))));
    } else if (this.tab === 'you') {
      b.replaceChildren(this.settingsContent(null));
    }
  }

  /** Status store changed: redraw the Updates tab (if shown) and the tab badge. */
  onStatusChange() {
    if (this.tab === 'updates' && this.tabBody && innerWidth <= 768) {
      const keep = this.tabBody.scrollTop;
      this.renderTabBody();
      this.tabBody.scrollTop = keep;
    }
    this.renderTabbar();
    // Status rings around photos in the chat list and the open chat's header.
    this.renderChatList();
    this.view?.refreshHeadAvatar?.();
  }

  callLog() { try { return JSON.parse(localStorage.getItem('hush.calls.' + this.me.id) || '[]'); } catch { return []; } }
  missedCalls() {
    const seen = +(localStorage.getItem('hush.callsSeen') || 0);
    return this.callLog().filter((c) => c.result === 'missed' && c.at > seen).length;
  }

  moreMenu(anchor) {
    const archivedN = this.visibleChats().filter((c) => this.prefs.isArchived(c.id)).length;
    popMenu([
      ['users', t('New group'), () => this.newGroup()],
      ['archive', archivedN ? t('Archived ({n})', { n: archivedN }) : t('Archived'), () => { this.showTab('chats'); this.showArchived = true; this.renderChatList(); }],
      ['star', t('Starred messages'), () => this.showStarred()],
      innerWidth > 768 && ['updates', t('Status'), () => openStatusSheet(this)],
      [document.documentElement.dataset.theme === 'light' ? 'moon' : 'sun', document.documentElement.dataset.theme === 'light' ? t('Dark mode') : t('Light mode'), () => this.toggleTheme()],
      ['settings', t('Settings'), () => this.openSettings()],
    ], { anchor });
  }

  /** Camera pill: take a photo, then pick the chat to send it to. */
  cameraShot() {
    const inp = h('input', { type: 'file', accept: 'image/*,video/*', capture: 'environment', hidden: true });
    inp.onchange = () => {
      const f = inp.files[0]; inp.remove(); if (!f) return;
      this.pickChat(t('Send to…'), async (cid) => { await this.openChat(cid); this.view?.previewFiles?.([f]); });
    };
    document.body.append(inp); inp.click();
  }

  pickChat(title, fn) {
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, title),
      h('div', { class: 'list pick' }, this.visibleChats().map((c) => h('button', { class: 'list-item', type: 'button', onclick: () => { s.close(); fn(c.id); } },
        c.is_group ? h('div', { class: 'avatar group-av', style: { width: '38px', height: '38px' } }, icon('users', 18)) : avatar(this.chatName(c), this.avatarUrl(this.profiles.get(c.peer_id)), 38),
        h('div', { class: 'grow' }, this.chatName(c)))))));
  }

  // ---------------------------------------------------------------- chat list
  async loadChats() {
    const { data, error } = await this.sb.rpc('my_chats');
    if (error) {
      console.warn(error);
      // Offline: keep showing the saved list; never an error screen.
      if (isNetworkError(error)) { this.goOffline(); return; }
      if (!this.chats.size) this.listEl?.replaceChildren(h('p', { class: 'muted pad' }, t('Could not load chats.')));
      return;
    }
    if (this.netState === 'offline') this.backOnline();
    const peers = data.filter((c) => c.peer_id && !this.profiles.has(c.peer_id)).map((c) => c.peer_id);
    if (peers.length) {
      const { data: ps } = await this.sb.from('profiles').select('id,username,display_name,about,avatar_path,current_key_id,last_seen').in('id', peers);
      for (const p of ps || []) this.profiles.set(p.id, p);
    }
    const senders = data.map((c) => c.last_msg?.sender_id).filter((u) => u && !this.profiles.has(u));
    if (senders.length) { const { data: ps } = await this.sb.from('profiles').select('id,username,display_name,avatar_path,current_key_id').in('id', [...new Set(senders)]); for (const p of ps || []) this.profiles.set(p.id, p); }
    await this.prefetchKeys(data.map((c) => c.last_msg?.sender_kid));
    // read ticks for my own last messages
    const mineIds = data.filter((c) => c.last_msg && c.last_msg.sender_id === this.me.id && !c.last_msg.deleted_at).map((c) => c.last_msg.id);
    const rcs = mineIds.length ? await this.inChunks('receipts', 'message_id', mineIds).catch(() => []) : [];
    const next = new Map();
    for (const c of data) {
      const prev = this.chats.get(c.chat_id);
      const chat = { id: c.chat_id, is_group: c.is_group, title: c.title, last_message_at: c.last_message_at, unread: c.unread, peer_id: c.peer_id, member_count: c.member_count, last: c.last_msg, el: prev?.el };
      if (c.last_msg) {
        const d = await this.decrypt(c.last_msg); chat.lastPayload = d.payload; chat.lastErr = d.err;
        if (c.last_msg.sender_id === this.me.id) { chat.rc = new Map(rcs.filter((r) => r.message_id === c.last_msg.id).map((r) => [r.user_id, r])); chat.lastTick = this.tickOf(chat); }
      }
      if (this.view?.chat.id === chat.id) { chat.unread = 0; Object.assign(this.view.chat, { member_count: chat.member_count, title: chat.title }); }
      next.set(chat.id, chat);
    }
    this.chats = next;
    this.renderChatList();
    this.updateTitle();
    this.saveChatsSoon();
  }

  bumpChat(chatId, row, payload, err) {
    const c = this.chats.get(chatId); if (!c) return;
    c.last = row; c.lastPayload = payload; c.lastErr = err; c.last_message_at = row.created_at;
    if (row.sender_id === this.me.id) c.rc = new Map();
    this.renderChatList();
    this.updateTitle();
    this.saveChatsSoon();
  }

  updateTitle() {
    const n = this.visibleChats().filter((c) => !this.prefs?.isMuted(c.id)).reduce((s, c) => s + (c.unread || 0), 0) + this.officialUnread();
    document.title = n ? `(${n}) ${CONFIG.APP_NAME}` : CONFIG.APP_NAME;
    navigator.setAppBadge?.(n).catch?.(() => {});
    this.renderTabbar();
  }

  /** Chats shown in the normal list (not hidden, not deleted-for-me). */
  visibleChats() {
    const P = this.prefs;
    return [...this.chats.values()].filter((c) => !P || (!P.isHidden(c.id) && !P.isDeleted(c)));
  }

  renderChatList() {
    if (!this.listEl) return;
    const P = this.prefs;
    const q = (this.searchIn?.value || '').trim().toLowerCase();
    const all = this.visibleChats();
    const archived = all.filter((c) => P.isArchived(c.id));
    const match = (c) => this.chatName(c).toLowerCase().includes(q) || (this.profiles.get(c.peer_id)?.username || '').includes(q) || (c.lastPayload?.t || '').toLowerCase().includes(q);
    let list = q ? all.filter(match) : this.showArchived ? archived : all.filter((c) => !P.isArchived(c.id));
    if (this.filter === 'unread') list = list.filter((c) => c.unread || P.get(c.id).marked_unread);
    else if (this.filter === 'groups') list = list.filter((c) => c.is_group);
    else if (this.filter === 'favourites') list = list.filter((c) => this.isFavourite(c.id));
    const pin = (c) => P.get(c.id).pinned_at;
    list.sort((a, b) => (pin(b) ? 1 : 0) - (pin(a) ? 1 : 0) || (pin(a) && pin(b) ? new Date(pin(b)) - new Date(pin(a)) : 0) || new Date(b.last_message_at) - new Date(a.last_message_at));
    this.renderChips();
    const showOfficial = !this.showArchived && this.filter !== 'groups' && this.announcements.length && (!q || officialName().toLowerCase().includes(q)) && (this.filter !== 'unread' || this.officialUnread());
    const banner = this.showArchived ? null : this.bannerNode();
    const head = [];
    if (banner) head.push(banner);
    const reqN = this.contacts?.incoming.length || 0;
    if (!this.showArchived && !q && reqN) head.push(h('button', { class: 'arch-row req-row', type: 'button', onclick: () => this.showRequests() }, icon('userPlus', 20), h('span', { class: 'grow' }, t('Requests')), h('span', { class: 'badge-count' }, String(reqN))));
    if (this.showArchived) head.push(h('button', { class: 'arch-row back', type: 'button', onclick: () => { this.showArchived = false; this.renderChatList(); } }, icon('back', 20), h('b', null, t('Archived'))));
    else if (!q && archived.length && this.filter === 'all') {
      const un = archived.filter((c) => c.unread).length;
      head.push(h('button', { class: 'arch-row', type: 'button', onclick: () => { this.showArchived = true; this.renderChatList(); } }, icon('archive', 20), h('span', { class: 'grow' }, t('Archived')), un ? h('small', { class: 'muted' }, String(un)) : null));
    }
    if (!list.length && !showOfficial) {
      this.listEl.replaceChildren(...head, h('div', { class: 'list-empty' }, q || this.filter !== 'all' || this.showArchived ? h('p', { class: 'muted' }, t('No chats match.')) : [
        h('div', { class: 'empty-orb small' }, icon('users', 30)), h('p', null, t('No chats yet')),
        h('button', { class: 'btn primary', onclick: () => this.newChat() }, icon('plus', 18), ' ', t('Start a chat'))]));
      return;
    }
    const nodes = list.map((c) => this.chatItem(c));
    if (showOfficial) {
      const last = this.announcements[0];
      const i = nodes.findIndex((_, k) => !pin(list[k]) && new Date(list[k].last_message_at) < new Date(last.created_at));
      nodes.splice(i < 0 ? nodes.length : i, 0, this.officialItem());
    }
    this.listEl.replaceChildren(...head, ...nodes);
  }

  renderChips() {
    if (!this.chipsEl) return;
    const chip = (id, label) => h('button', { class: 'chip-btn' + (this.filter === id ? ' on' : ''), type: 'button', role: 'tab', 'aria-selected': String(this.filter === id), onclick: () => { this.filter = id; this.renderChatList(); } }, label);
    this.chipsEl.replaceChildren(chip('all', t('All')), chip('unread', t('Unread')), chip('favourites', t('Favourites')), chip('groups', t('Groups')));
  }

  // Favourites (WhatsApp chip, 1.0.12): kept on this device, same format as the app.
  favourites() {
    if (!this._fav) { try { this._fav = new Set(JSON.parse(localStorage.getItem('vayro.fav.' + this.me.id) || '[]').filter((x) => typeof x === 'string')); } catch { this._fav = new Set(); } }
    return this._fav;
  }
  isFavourite(id) { return this.favourites().has(id); }
  toggleFavourite(c) {
    const f = this.favourites(); const added = !f.delete(c.id); if (added) f.add(c.id);
    localStorage.setItem('vayro.fav.' + this.me.id, JSON.stringify([...f].sort()));
    toast(added ? t('Added to Favourites') : t('Removed from Favourites'));
    this.renderChatList();
  }

  bannerNode() {
    const a = this.announcements.find((x) => !x.is_read);
    if (!a || this.view?.chat.id === OFFICIAL_ID || sessionStorage.getItem('hush.bannerOff') === a.id) return null;
    return officialBanner(a, { onOpen: () => this.openChat(OFFICIAL_ID), onDismiss: () => { sessionStorage.setItem('hush.bannerOff', a.id); this.renderChatList(); } });
  }

  officialItem() {
    const last = this.announcements[0], unread = this.officialUnread();
    return h('button', { class: 'chat-item official-item' + (this.view?.chat.id === OFFICIAL_ID ? ' active' : '') + (unread ? ' has-unread' : ''), type: 'button', role: 'listitem', onclick: () => this.openChat(OFFICIAL_ID) },
      officialAvatar(50),
      h('div', { class: 'ci-body' },
        h('div', { class: 'ci-top' }, h('span', { class: 'ci-name' }, officialName(), ' ', verifiedBadge(15)), h('time', { class: 'ci-time' }, fmtListTime(last.created_at))),
        h('div', { class: 'ci-bottom' }, h('span', { class: 'ci-preview' }, last.title + ': ' + last.body),
          unread ? h('span', { class: 'badge-count', 'aria-label': unread + ' unread' }, unread) : null)));
  }

  renderChatItem(c) { const old = c.el; const n = this.chatItem(c); if (old?.isConnected) old.replaceWith(n); }

  chatPreview(c) {
    const last = c.last;
    const cleared = this.prefs?.clearedAt(c.id);
    if (!last || (cleared && new Date(last.created_at) <= new Date(cleared))) return '';
    let preview;
    if (last.deleted_at) preview = '🚫 ' + t('This message was deleted');
    else if (c.lastErr) preview = '🔒 ' + t('Encrypted message');
    else if (c.lastPayload?.sys && this.groupNoticeText(c.lastPayload.sys, last.sender_id)) return this.groupNoticeText(c.lastPayload.sys, last.sender_id);
    else preview = (c.lastPayload?.t || (c.lastPayload?.m?.name && last.kind === 'doc' ? '📄 ' + c.lastPayload.m.name : mediaLabel(last.kind)));
    if (c.is_group && last.sender_id) preview = `${last.sender_id === this.me.id ? t('You') : this.nameOf(last.sender_id).split(' ')[0]}: ${preview}`;
    return preview;
  }

  chatItem(c) {
    const name = this.chatName(c);
    const last = c.last;
    const pf = this.prefs?.get(c.id) || {};
    const muted = this.prefs?.isMuted(c.id);
    const preview = this.chatPreview(c);
    const mineLast = preview && last && last.sender_id === this.me.id && !last.deleted_at;
    const tick = mineLast ? (c.lastTick === 'read' ? icon('checks', 15, 'ci-tick read') : c.lastTick === 'delivered' ? icon('checks', 15, 'ci-tick') : icon('check', 14, 'ci-tick')) : null;
    const unread = c.unread || pf.marked_unread;
    const el = h('button', { class: 'chat-item' + (this.view?.chat.id === c.id ? ' active' : '') + (unread ? ' has-unread' : '') + (muted ? ' muted-chat' : ''), type: 'button', role: 'listitem', dataset: { chat: c.id }, onclick: () => this.openChat(c.id) },
      c.is_group ? h('div', { class: 'avatar group-av' }, icon('users', 22))
        // Their photo, with the status ring; tapping it opens the status (else the chat).
        : h('span', { class: 'ci-av', onclick: (e) => { if (openStatusOf(this, c.peer_id)) e.stopPropagation(); } }, ringAvatar(this, c.peer_id, name, 50)),
      h('div', { class: 'ci-body' },
        h('div', { class: 'ci-top' }, h('span', { class: 'ci-name' }, name), h('time', { class: 'ci-time' + (unread && !muted ? ' unread' : '') }, last ? fmtListTime(last.created_at) : '')),
        h('div', { class: 'ci-bottom' },
          tick,
          h('span', { class: 'ci-preview' }, preview || (last ? '' : t('No messages yet'))),
          muted ? icon('bellOff', 15, 'ci-flag') : null,
          pf.pinned_at ? icon('pin', 15, 'ci-flag') : null,
          c.unread ? h('span', { class: 'badge-count', 'aria-label': t('{n} unread', { n: c.unread }) }, c.unread > 99 ? '99+' : c.unread) : pf.marked_unread ? h('span', { class: 'badge-count dot', 'aria-label': t('Marked unread') }) : null)));
    c.el = el;
    return el;
  }

  // ---------------------------------------------------------------- list gestures, chat actions
  bindListGestures() {
    onLongPress(this.listEl, '.chat-item[data-chat]', (el, x, y) => { const c = this.chats.get(el.dataset.chat); if (c) this.chatActions(c, el, x, y); });
    // Secret way into hidden chats: pull the list down from the top, then press
    // and hold the "Chats" title (desktop: scroll up at the top, then hold the logo).
    let y0 = null;
    this.listEl.addEventListener('touchstart', (e) => { y0 = this.listEl.scrollTop <= 0 ? e.touches[0].clientY : null; }, { passive: true });
    this.listEl.addEventListener('touchmove', (e) => {
      if (y0 == null) return;
      const dy = e.touches[0].clientY - y0;
      if (dy > 0) this.listEl.style.transform = `translateY(${Math.min(60, dy * 0.35)}px)`;
      if (dy > 90) this.hiddenArmed = Date.now() + 8000;
    }, { passive: true });
    const end = () => { y0 = null; this.listEl.style.transform = ''; };
    this.listEl.addEventListener('touchend', end); this.listEl.addEventListener('touchcancel', end);
    let acc = 0;
    this.listEl.addEventListener('wheel', (e) => {
      if (this.listEl.scrollTop > 0 || e.deltaY >= 0) { acc = 0; return; }
      acc += -e.deltaY; if (acc > 300) { this.hiddenArmed = Date.now() + 8000; acc = 0; }
    }, { passive: true });
  }

  bindTitleGesture(el) {
    let tm = null;
    el.addEventListener('pointerdown', () => { tm = setTimeout(() => { tm = null; if (Date.now() < (this.hiddenArmed || 0)) { this.hiddenArmed = 0; haptic([8, 30, 8]); this.unlockHidden(); } }, 650); });
    const stop = () => { clearTimeout(tm); tm = null; };
    el.addEventListener('pointerup', stop); el.addEventListener('pointerleave', stop); el.addEventListener('pointercancel', stop);
    el.addEventListener('contextmenu', (e) => e.preventDefault());
  }

  chatActions(c, anchor, x, y) {
    const P = this.prefs, pf = P.get(c.id);
    const hidden = P.isHidden(c.id);
    const unread = c.unread || pf.marked_unread;
    const blocked = !c.is_group && P.isBlocked(c.peer_id);
    popMenu([
      ['pin', pf.pinned_at ? t('Unpin') : t('Pin'), () => this.togglePin(c)],
      ['heart', this.isFavourite(c.id) ? t('Remove from Favourites') : t('Add to Favourites'), () => this.toggleFavourite(c)],
      ['bellOff', P.isMuted(c.id) ? t('Unmute') : t('Mute'), () => this.muteChat(c)],
      ['unread', unread ? t('Mark as read') : t('Mark as unread'), () => this.toggleUnread(c)],
      ['archive', pf.archived ? t('Unarchive') : t('Archive'), () => this.setPref(c, { archived: !pf.archived }, pf.archived ? t('Chat unarchived') : t('Chat archived'))],
      ['eyeOff', hidden ? t('Unhide chat') : t('Hide chat'), () => (hidden ? this.setPref(c, { hidden: false }, t('Chat is visible again')) : this.hideChat(c))],
      !c.is_group && ['user', t('View profile'), () => this.openProfile(c.peer_id, c.id)],
      c.is_group && ['users', t('Group info'), async () => { await this.openChat(c.id); this.view?.showMembers(); }],
      !c.is_group && ['ban', blocked ? t('Unblock') : t('Block'), () => this.toggleBlock(c.peer_id)],
      ['x', t('Clear chat'), () => this.clearChat(c), 'danger'],
      ['trash', t('Delete chat'), () => this.deleteChat(c), 'danger'],
    ], { anchor, x, y, header: h('div', { class: 'menu-head' }, this.chatName(c)) });
  }

  async setPref(c, patch, msg) {
    await this.prefs.set(c.id, patch);
    this.renderChatList(); this.updateTitle();
    if (msg) toast(msg);
  }
  async togglePin(c) {
    const pf = this.prefs.get(c.id);
    if (!pf.pinned_at && [...this.prefs.map.values()].filter((v) => v.pinned_at).length >= 3) return toast(t('You can only pin up to 3 chats'));
    await this.setPref(c, { pinned_at: pf.pinned_at ? null : new Date().toISOString() });
  }
  muteChat(c) {
    if (this.prefs.isMuted(c.id)) return this.setPref(c, { muted_until: null }, t('Notifications on'));
    const until = (ms) => new Date(Date.now() + ms).toISOString();
    popMenu([
      ['clock', t('8 hours'), () => this.setPref(c, { muted_until: until(8 * 3600e3) }, t('Muted'))],
      ['clock', t('1 week'), () => this.setPref(c, { muted_until: until(7 * 864e5) }, t('Muted'))],
      ['bellOff', t('Always'), () => this.setPref(c, { muted_until: '9999-12-31T00:00:00Z' }, t('Muted'))],
    ], { header: h('div', { class: 'menu-head' }, t('Mute notifications for…')) });
  }
  async toggleUnread(c) {
    if (c.unread || this.prefs.get(c.id).marked_unread) { c.unread = 0; await this.setPref(c, { marked_unread: false }); this.sb.rpc('mark_read', { p_chat: c.id }); }
    else await this.setPref(c, { marked_unread: true });
  }
  async clearChat(c) {
    const ok = await confirmDialog({ title: t('Clear this chat?'), text: t('Messages are removed from this chat on your devices. Other people still have them.'), ok: t('Clear chat'), danger: true });
    if (!ok) return;
    await this.setPref(c, { cleared_at: new Date().toISOString() }, t('Chat cleared'));
    if (this.view?.chat.id === c.id) this.openChat(c.id, false);
  }
  async deleteChat(c) {
    const ok = await confirmDialog({ title: t('Delete this chat?'), text: t('The chat and its messages are removed from your list. It comes back if a new message arrives.'), ok: t('Delete chat'), danger: true });
    if (!ok) return;
    const now = new Date().toISOString();
    if (this.view?.chat.id === c.id) this.closeChat();
    await this.setPref(c, { deleted_at: now, cleared_at: now, pinned_at: null, archived: false, marked_unread: false }, t('Chat deleted'));
  }
  async toggleBlock(uid) {
    const was = this.prefs.isBlocked(uid);
    if (!was) {
      const ok = await confirmDialog({ title: t('Block {name}?', { name: this.nameOf(uid) }), text: t('Blocked contacts cannot call you or send you messages, and you cannot message them.'), ok: t('Block'), danger: true });
      if (!ok) return false;
    }
    const r = await this.prefs.block(uid, !was);
    toast(!was ? t('{name} is blocked', { name: this.nameOf(uid) }) : t('{name} is unblocked', { name: this.nameOf(uid) }));
    if (r?.local) toast(t('Blocking works on this device only until the database update is installed'), 4500);
    this.view?.refreshBlocked?.();
    this.renderChatList();
    return true;
  }
  async report(uid, chatId) {
    const reason = await confirmDialog({ title: t('Report {name}?', { name: this.nameOf(uid) }), text: t('The Vayro team gets the name and your reason. Your messages stay encrypted and are not sent.'), ok: t('Report'), danger: true, input: { placeholder: t('Reason (optional)'), label: t('Reason') } });
    if (reason === false) return;
    const { error } = await this.sb.from('reports').insert({ reporter: this.me.id, reported: uid, chat_id: chatId || null, reason: String(reason || '').slice(0, 1000) });
    if (error) { location.href = `mailto:${CONFIG.GRIEVANCE_EMAIL}?subject=${encodeURIComponent('Report @' + (this.profiles.get(uid)?.username || uid))}&body=${encodeURIComponent(String(reason || ''))}`; return; }
    toast(t('Thanks — report sent'));
    if (!this.prefs.isBlocked(uid)) this.toggleBlock(uid);
  }

  // ---------------------------------------------------------------- hidden chats
  async hideChat(c) {
    if (!this.prefs.lock) { const ok = await this.setupLock(true); if (!ok) return; }
    await this.setPref(c, { hidden: true, pinned_at: null });
    if (this.view?.chat.id === c.id) this.closeChat();
    toast(t('Chat hidden. To open hidden chats: pull the chat list down, then press and hold the “Chats” title.'), 6000);
  }

  /** Create or change the hidden-chats PIN / password. Resolves true when saved. */
  setupLock(first = false) {
    return new Promise((resolve) => {
      let kind = this.prefs.lock?.kind || 'pin', done = false;
      // Changing an existing lock always needs the current PIN / password,
      // even when hidden chats are unlocked in this session.
      const hasOld = !!this.prefs.lock;
      const oldPin = this.prefs.lock?.kind !== 'password';
      const old = hasOld ? h('input', { class: 'field', type: 'password', autocomplete: 'current-password', inputmode: oldPin ? 'numeric' : 'text', placeholder: oldPin ? t('Current PIN') : t('Current password') }) : null;
      const a = h('input', { class: 'field', type: 'password', autocomplete: 'new-password' });
      const b = h('input', { class: 'field', type: 'password', autocomplete: 'new-password' });
      const msg = h('p', { class: 'auth-msg', role: 'alert' });
      const seg = h('div', { class: 'seg small' });
      const setKind = (k) => {
        kind = k;
        seg.replaceChildren(...[['pin', t('PIN')], ['password', t('Password')]].map(([id, label]) => h('button', { type: 'button', 'aria-selected': String(id === kind), onclick: () => setKind(id) }, label)));
        a.inputMode = b.inputMode = k === 'pin' ? 'numeric' : 'text';
        a.placeholder = k === 'pin' ? t('New PIN (4–8 digits)') : t('New password (at least 6 characters)');
        b.placeholder = t('Repeat it');
      };
      setKind(kind);
      const save = h('button', { class: 'btn primary', type: 'button', onclick: async () => {
        const v = a.value;
        if (kind === 'pin' ? !/^\d{4,8}$/.test(v) : v.length < 6) { msg.textContent = kind === 'pin' ? t('Use 4 to 8 digits.') : t('Use at least 6 characters.'); return; }
        if (v !== b.value) { msg.textContent = t('The two entries do not match.'); return; }
        if (hasOld) {
          if (!old.value) { msg.textContent = t('Enter your current PIN or password first.'); return; }
          if (Date.now() < (this.lockWait || 0)) { msg.textContent = t('Too many tries. Wait a moment.'); return; }
          save.disabled = true;
          if (!(await this.prefs.check(old.value))) {
            save.disabled = false; old.value = '';
            this.badTries = (this.badTries || 0) + 1;
            if (this.badTries >= 5) { this.lockWait = Date.now() + 30000; this.badTries = 0; }
            msg.textContent = t('The current PIN or password is wrong.'); return;
          }
          this.badTries = 0;
        }
        save.disabled = true;
        await this.prefs.setSecret(v, kind);
        this.prefs.unlocked = true; done = true; s.close(); toast(t('Hidden chats lock saved')); resolve(true);
      } }, t('Save'));
      const s = sheet(h('div', { class: 'dialog' }, h('div', { class: 'shield-hero' }, icon('lock', 34)),
        h('h3', null, first ? t('Lock your hidden chats') : t('Change hidden chats lock')),
        h('p', { class: 'muted' }, t('Hidden chats disappear from your chat list. You will need this PIN or password to open them on any device.')),
        old, seg, a, b, msg, h('div', { class: 'row-end' }, h('button', { class: 'btn ghost', type: 'button', onclick: () => s.close() }, t('Cancel')), save)),
      { onClose: () => { if (!done) resolve(false); } });
    });
  }

  /** Ask for the hidden-chats PIN / password. `always`: ask even when they
   *  were unlocked a moment ago (opening one hidden chat asks every time,
   *  from the list, a notification or search; like the app). */
  unlockHidden(then, always = false) {
    if (!this.prefs.lock) { return then ? then() : this.openHidden(); }
    if (this.prefs.unlocked && !always) { return then ? then() : this.openHidden(); }
    const pin = this.prefs.lock.kind === 'pin';
    const inp = h('input', { class: 'field otp', type: 'password', inputmode: pin ? 'numeric' : 'text', autocomplete: 'off', placeholder: pin ? '••••' : t('Password'), 'aria-label': pin ? t('PIN') : t('Password') });
    const msg = h('p', { class: 'auth-msg', role: 'alert' });
    const go = async () => {
      if (Date.now() < (this.lockWait || 0)) { msg.textContent = t('Too many tries. Wait a moment.'); return; }
      if (await this.prefs.check(inp.value)) { this.prefs.unlocked = true; this.badTries = 0; s.close(); then ? then() : this.openHidden(); return; }
      this.badTries = (this.badTries || 0) + 1;
      if (this.badTries >= 5) { this.lockWait = Date.now() + 30000; this.badTries = 0; }
      inp.value = ''; inp.classList.add('shake'); haptic([10, 40, 10]); setTimeout(() => inp.classList.remove('shake'), 400);
      msg.textContent = t('Wrong PIN or password');
    };
    inp.addEventListener('keydown', (e) => { if (e.key === 'Enter') go(); });
    const s = sheet(h('div', { class: 'dialog' }, h('div', { class: 'shield-hero' }, icon('lock', 34)), h('h3', null, t('Hidden chats')),
      inp, msg, h('div', { class: 'row-end' }, h('button', { class: 'btn ghost', type: 'button', onclick: () => s.close() }, t('Cancel')), h('button', { class: 'btn primary', type: 'button', onclick: go }, t('Unlock')))));
  }

  openHidden() {
    const list = [...this.chats.values()].filter((c) => this.prefs.isHidden(c.id)).sort((a, b) => new Date(b.last_message_at) - new Date(a.last_message_at));
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, icon('eyeOff', 18), ' ', t('Hidden chats')),
      list.length ? h('div', { class: 'list' }, list.map((c) => h('div', { class: 'list-item' },
        h('button', { class: 'grow hid-open', type: 'button', onclick: () => { s.close(); this.openChat(c.id, true, true); } },
          c.is_group ? h('div', { class: 'avatar group-av', style: { width: '42px', height: '42px' } }, icon('users', 20)) : avatar(this.chatName(c), this.avatarUrl(this.profiles.get(c.peer_id)), 42),
          h('div', { class: 'grow' }, h('b', null, this.chatName(c)), h('small', { class: 'muted block ellip' }, this.chatPreview(c))),
          c.unread ? h('span', { class: 'badge-count' }, c.unread) : null),
        iconBtn('eye', t('Unhide chat'), async () => { await this.setPref(c, { hidden: false }, t('Chat is visible again')); s.close(); this.openHidden(); })))) :
        h('p', { class: 'muted' }, t('No hidden chats. Press and hold a chat in the list and choose “Hide chat”.')),
      h('div', { class: 'row-end' }, h('button', { class: 'btn ghost', type: 'button', onclick: () => { s.close(); this.setupLock(); } }, t('Change PIN / password')))));
  }

  openFromNotification(chat) {
    const id = String(chat || '').replace(/^call:/, '');
    if (!id) return;
    if (id === OFFICIAL_ID) return this.openChat(OFFICIAL_ID);
    if (this.prefs.isHidden(id)) return this.unlockHidden(() => this.openChat(id, true, true), true);
    if (this.chats.has(id)) this.openChat(id);
  }

  // ---------------------------------------------------------------- profiles
  async openProfile(uid, chatId) {
    if (uid === this.me.id) return this.openSettings();
    const { data: fresh } = await this.sb.from('profiles').select('id,username,display_name,about,avatar_path,current_key_id,last_seen').eq('id', uid).maybeSingle();
    if (fresh) this.profiles.set(uid, { ...this.profiles.get(uid), ...fresh });
    else await this.contacts?.loadPeople([uid]); // not in a chat with me (search / requests): RLS hides the row
    await this.contacts?.loadTypes([uid]);
    const p = this.profiles.get(uid) || { id: uid };
    const c = chatId ? this.chats.get(chatId) : [...this.chats.values()].find((x) => !x.is_group && x.peer_id === uid);
    const name = this.nameOf(uid);
    const blocked = this.prefs.isBlocked(uid);
    const online = this.view?.chat?.peer_id === uid && this.view.peerOnline;
    const grid = h('div', { class: 'media-grid' }, h('p', { class: 'muted small' }, t('Loading…')));
    const act = (ic, label, fn) => h('button', { class: 'prof-act', type: 'button', onclick: () => { s.close(); fn(); } }, icon(ic, 22), h('span', null, label));
    const big = avatar(name, this.avatarUrl(p), 112, 'prof-av');
    if (p.avatar_path) big.addEventListener('click', () => sheet(h('div', { class: 'lightbox-inner' }, h('img', { src: this.avatarUrl(p), alt: name })), { cls: 'lightbox' }));
    const s = sheet(h('div', { class: 'profile' },
      big,
      h('h2', null, name),
      h('p', { class: 'muted' }, '@' + (p.username || '')),
      h('p', { class: 'small muted' }, online ? t('online') : fmtLastSeen(p.last_seen)),
      h('div', { class: 'prof-acts' },
        c ? act('chat', t('Message'), () => this.openChat(c.id)) : null,
        !c && !blocked ? (this.contacts?.sentTo(uid) ? act('clock', t('Request sent'), () => {}) : act('chat', t('Message'), () => this.messageOrRequest(uid))) : null,
        !blocked ? act('phone', t('Voice'), () => this.calls?.start(uid, false)) : null,
        !blocked ? act('video', t('Video'), () => this.calls?.start(uid, true)) : null),
      h('div', { class: 'prof-card' }, h('small', { class: 'muted' }, t('About')), this.contacts?.hidden(p) ? h('div', { class: 'muted' }, icon('lock', 14), ' ', t('This account is private')) : h('div', null, p.about || '—')),
      c ? h('div', { class: 'prof-card' }, h('small', { class: 'muted' }, t('Media, links and docs')), grid) : null,
      h('div', { class: 'menu-items big' },
        c ? h('button', { type: 'button', onclick: () => { s.close(); if (this.view?.chat.id === c.id) this.view.showEncryption(); else this.openChat(c.id).then(() => this.view?.showEncryption()); } }, icon('shield', 18), h('span', null, t('Encryption & safety number'))) : null,
        c ? h('button', { type: 'button', onclick: () => { s.close(); this.muteChat(c); } }, icon(this.prefs.isMuted(c.id) ? 'bell' : 'bellOff', 18), h('span', null, this.prefs.isMuted(c.id) ? t('Unmute') : t('Mute'))) : null,
        c ? h('button', { type: 'button', class: 'danger', onclick: () => { s.close(); this.clearChat(c); } }, icon('x', 18), h('span', null, t('Clear chat'))) : null,
        h('button', { type: 'button', class: 'danger', onclick: () => { s.close(); this.toggleBlock(uid); } }, icon('ban', 18), h('span', null, blocked ? t('Unblock {name}', { name }) : t('Block {name}', { name }))),
        h('button', { type: 'button', class: 'danger', onclick: () => { s.close(); this.report(uid, c?.id); } }, icon('flag', 18), h('span', null, t('Report {name}', { name }))))), { cls: 'profile-sheet' });
    if (c) this.loadSharedMedia(c, grid, s);
  }

  async loadSharedMedia(c, grid, s) {
    let q = this.sb.from('messages').select('*').eq('chat_id', c.id).in('kind', ['image', 'video', 'doc', 'audio']).is('deleted_at', null);
    const cleared = this.prefs.clearedAt(c.id); if (cleared) q = q.gt('created_at', cleared);
    const { data, error } = await q.order('created_at', { ascending: false }).limit(60);
    if (error || !data?.length) { grid.replaceChildren(h('p', { class: 'muted small' }, t('No media yet'))); return; }
    const tiles = [];
    for (const row of data) {
      const d = await this.decrypt(row);
      const m = d.payload?.m; if (!m) continue;
      const msg = { row, payload: d.payload };
      if (row.kind === 'image' || row.kind === 'video') {
        tiles.push(h('button', { class: 'mg-tile', type: 'button', style: { backgroundImage: m.th ? `url("${m.th}")` : '' }, 'aria-label': mediaLabel(row.kind), onclick: async () => {
          try {
            const { fetchMedia } = await import('./media.js'); const blob = await fetchMedia(this, msg); const url = URL.createObjectURL(blob);
            sheet(row.kind === 'image' ? h('div', { class: 'lightbox-inner' }, h('img', { src: url, alt: '' })) : h('div', { class: 'lightbox-inner' }, h('video', { src: url, controls: true, playsinline: true, style: { width: '100%' } })), { cls: 'lightbox', onClose: () => setTimeout(() => URL.revokeObjectURL(url), 1000) });
          } catch { toast(t('This media is no longer available')); }
        } }, row.kind === 'video' ? icon('play', 18) : null));
      } else {
        tiles.push(h('button', { class: 'mg-doc', type: 'button', onclick: async () => {
          if (m.p2p) { const rec = this.p2p?.recs.get(m.p2p.id); if (rec?.status === 'done' && rec.role === 'recv') this.p2p.saveFile(rec); else toast(t('Open the chat to see this transfer')); return; }
          try { const { fetchMedia } = await import('./media.js'); downloadBlob(await fetchMedia(this, msg), m.name || 'file'); } catch { toast(t('This file is no longer available')); }
        } }, icon(row.kind === 'audio' ? 'music' : 'file', 18), h('span', { class: 'ellip' }, m.name || mediaLabel(row.kind)), h('small', { class: 'muted' }, fmtSize(m.size))));
      }
    }
    grid.replaceChildren(...(tiles.length ? tiles : [h('p', { class: 'muted small' }, t('No media yet'))]));
  }

  async openChat(chatId, push = true, granted = false) {
    if (chatId === OFFICIAL_ID) return this.openOfficial(push);
    const c = this.chats.get(chatId); if (!c) return;
    // A hidden chat asks for the PIN every time it opens (granted = just unlocked for it).
    if (this.view?.chat.id === chatId && this.prefs.unlocked) granted = true; // already open: a refresh, not a new open
    if (this.prefs.isHidden(chatId) && this.prefs.lock && !(granted && this.prefs.unlocked)) return this.unlockHidden(() => this.openChat(chatId, push, true), true);
    if (this.prefs.get(chatId).marked_unread) this.prefs.set(chatId, { marked_unread: false });
    this.view?.destroy();
    this.stopAudio();
    this.view = new ChatView(this, c);
    this.shell.classList.add('chat-open');
    sessionStorage.setItem('hush.open', chatId);
    if (push && !history.state?.chat) history.pushState({ chat: chatId }, '');
    this.renderChatList();
    try { await this.members(chatId); } catch {}
    await this.view.mount(this.chatPane);
    c.unread = 0; this.renderChatItem(c); this.updateTitle();
  }

  async openOfficial(push = true) {
    if (!this.announcements.length) await this.loadAnnouncements();
    this.view?.destroy();
    this.stopAudio();
    this.view = new OfficialView(this);
    this.shell.classList.add('chat-open');
    sessionStorage.setItem('hush.open', OFFICIAL_ID);
    if (push && !history.state?.chat) history.pushState({ chat: OFFICIAL_ID }, '');
    await this.view.mount(this.chatPane);
    this.renderChatList();
  }

  closeChat(fromPop = false) {
    this.view?.destroy(); this.view = null;
    this.shell.classList.remove('chat-open');
    sessionStorage.removeItem('hush.open');
    this.chatPane.replaceChildren(this.emptyState());
    this.renderChatList();
    if (!fromPop && history.state?.chat) history.back();
  }

  // ---------------------------------------------------------------- NEW CHAT / GROUP
  newChat() {
    const q = h('input', { class: 'field', type: 'search', placeholder: t('Username or exact email'), 'aria-label': t('Find people'), autocapitalize: 'off' });
    const results = h('div', { class: 'list' });
    const run = debounce(async () => {
      const v = q.value.trim();
      if (v.length < 3) { results.replaceChildren(h('p', { class: 'muted small pad' }, t('Type at least 3 letters of a username, or a full email address.'))); return; }
      const { data, error } = await this.sb.rpc('find_users', { q: v });
      if (error) return results.replaceChildren(h('p', { class: 'muted pad' }, error.message));
      await this.contacts?.loadPeople(data.map((u) => u.id));
      results.replaceChildren(...(data.length ? data.map((u) => ({ ...u, ...this.profiles.get(u.id) })).map((u) => h('button', { class: 'list-item', type: 'button', onclick: async (e) => {
        this.profiles.set(u.id, { ...this.profiles.get(u.id), ...u });
        // Private accounts: ask first ("Request sent"); public ones open at once.
        let reach = 'accepted';
        try { reach = this.contacts ? await this.contacts.request(u.id) : 'accepted'; } catch (err) { return toast(err.message || String(err)); }
        if (reach !== 'accepted') {
          toast(reach === 'blocked' ? t('You can’t message this person') : t('Request sent'));
          const tag = e.currentTarget?.querySelector('.req-tag'); if (tag && reach === 'pending') tag.replaceChildren(h('span', { class: 'chip' }, t('Requested')));
          return;
        }
        const res = await this.startChatWith(u.id);
        if (!res) return;
        s.close(); await this.loadChats(); this.openChat(res);
      } }, avatar(u.display_name || u.username, this.avatarUrl(u), 42), h('div', { class: 'grow' }, h('b', null, u.display_name || u.username), h('small', { class: 'muted block' }, '@' + u.username + (u.about && !this.contacts?.hidden(u) ? ' · ' + u.about : ''))), h('small', { class: 'muted req-tag' }, this.contacts?.sentTo(u.id) ? h('span', { class: 'chip' }, t('Requested')) : this.contacts?.hidden(u) ? h('span', { class: 'chip-btn on' }, t('Send request')) : icon('chat', 18)))) : [h('p', { class: 'muted pad' }, t('Nobody found. Ask them to join and set a username.'))]));
    }, 300);
    q.addEventListener('input', run);
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, t('New chat')), q,
      h('button', { class: 'list-item accent', type: 'button', onclick: () => { s.close(); this.newGroup(); } }, h('div', { class: 'avatar group-av' }, icon('users', 22)), h('div', { class: 'grow' }, h('b', null, t('New group')), h('small', { class: 'muted block' }, t('With people you already chat with')))),
      results));
    run();
  }

  async messageOrRequest(uid) {
    let reach = 'accepted';
    try { reach = this.contacts ? await this.contacts.request(uid) : 'accepted'; } catch (err) { return toast(err.message || String(err)); }
    if (reach === 'blocked') return toast(t('You can’t message this person'));
    if (reach === 'pending') return toast(t('Request sent'));
    const cid = await this.startChatWith(uid);
    if (!cid) return;
    await this.loadChats(); this.openChat(cid);
  }

  /** Opens / creates the 1:1 chat; a private account gets a request instead (toast). */
  async startChatWith(uid) {
    if (!this.contacts) {
      const { data, error } = await this.sb.rpc('start_direct_chat', { other: uid });
      if (error) { toast(error.message); return null; }
      return data;
    }
    try {
      const r = await this.contacts.startChat(uid);
      if (r.reach) { toast(r.reach === 'blocked' ? t('You can’t message this person') : t('Request sent')); return null; }
      return r.cid;
    } catch (err) { toast(err.message || String(err)); return null; }
  }

  pickAccountPrivacy(anchor, close) {
    const cur = this.profile?.account_type === 'private';
    const set = async (on) => {
      if (on === cur) return;
      try { await this.contacts.setPrivate(on, t); toast(on ? t('Your account is now private') : t('Your account is now public')); close?.(); this.renderTabBody(); }
      catch (err) { toast(err.message || String(err)); }
    };
    popMenu([
      [!cur ? 'check' : 'globe', t('Public'), () => set(false)],
      [cur ? 'check' : 'lock', t('Private'), () => set(true)],
    ], { anchor, header: h('p', { class: 'muted small pad' }, cur ? t('Private: new people send a request first. Your photo, About and status stay hidden until you accept.') : t('Public: anyone who finds your username can message you.')) });
  }

  showRequests() {
    const body = h('div', { class: 'list' });
    const draw = () => {
      const inc = this.contacts?.incoming || [], out = this.contacts?.sent || [];
      body.replaceChildren(
        !inc.length && !out.length ? h('p', { class: 'muted pad center' }, t('No requests. When someone asks to message your private account, it shows here.')) : null,
        inc.length ? h('h4', { class: 'set-h' }, t('Wants to message you')) : null,
        ...inc.map((r) => {
          const p = this.profiles.get(r.from_user) || { id: r.from_user };
          const busy = h('span');
          const answer = async (ok) => {
            busy.replaceChildren(h('span', { class: 'spinner tiny' }));
            try {
              const cid = await this.contacts.answer(r, ok);
              toast(ok ? t('Request accepted') : t('Request declined'));
              if (cid) { s.close(); await this.loadChats(); this.openChat(cid); } else draw();
            } catch (err) { toast(err.message || String(err)); draw(); }
          };
          return h('div', { class: 'list-item req-item' }, avatar(this.nameOf(r.from_user), this.avatarUrl(p), 44),
            h('div', { class: 'grow' }, h('b', null, this.nameOf(r.from_user)), p.username ? h('small', { class: 'muted block' }, '@' + p.username) : null),
            busy,
            h('button', { class: 'btn ghost danger', type: 'button', onclick: () => answer(false) }, t('Decline')),
            h('button', { class: 'btn primary', type: 'button', onclick: () => answer(true) }, t('Accept')));
        }),
        out.length ? h('h4', { class: 'set-h' }, t('Sent')) : null,
        ...out.map((r) => h('div', { class: 'list-item' }, avatar(this.nameOf(r.to_user), this.avatarUrl(this.profiles.get(r.to_user)), 44),
          h('div', { class: 'grow' }, h('b', null, this.nameOf(r.to_user))), h('small', { class: 'muted' }, t('Request sent')))));
    };
    draw();
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, t('Requests')), body));
  }

  newGroup() {
    const contacts = [...this.chats.values()].filter((c) => !c.is_group && c.peer_id).map((c) => c.peer_id);
    const picked = new Set();
    const title = h('input', { class: 'field', placeholder: t('Group name'), maxlength: 60, 'aria-label': t('Group name') });
    const go = h('button', { class: 'btn primary', onclick: async () => {
      if (!title.value.trim()) return toast(t('Give the group a name'));
      if (!picked.size) return toast(t('Pick at least one person'));
      const { data: cid, error } = await this.sb.rpc('create_group', { p_title: title.value.trim(), p_members: [...picked] });
      if (error) return toast(error.message);
      s.close(); await this.loadChats(); this.openChat(cid);
    } }, t('Create group'));
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, t('New group')), title,
      contacts.length ? h('div', { class: 'list pick' }, contacts.map((uid) => {
        const cb = h('input', { type: 'checkbox', 'aria-label': this.nameOf(uid), onchange: () => cb.checked ? picked.add(uid) : picked.delete(uid) });
        return h('label', { class: 'list-item' }, avatar(this.nameOf(uid), this.avatarUrl(this.profiles.get(uid)), 38), h('div', { class: 'grow' }, this.nameOf(uid)), cb);
      })) : h('p', { class: 'muted' }, t('Start a 1:1 chat first — groups can include people you already chat with.')),
      h('div', { class: 'row-end' }, go)));
  }

  // ---------------------------------------------------------------- group admins (WhatsApp rules)
  // Server side: supabase/migrations/2026-12-22-groups-status.sql. Same rules
  // as app_flutter/lib/data/group_rules.dart: the creator is the first admin
  // and can't be removed or dismissed; admins add, remove, make / dismiss
  // admins; anyone can leave. Notices travel as normal encrypted 'text'
  // messages {t: fallback, sys: {a, u}} so older clients show the fallback.

  /** Line shown for a group notice (port of GroupSys.line), '' when unknown. */
  groupNoticeText(sys, sender) {
    if (!sys || typeof sys.a !== 'string') return '';
    const nm = (id) => (id === this.me?.id ? t('You') : this.nameOf(id));
    const a = nm(sender), b = typeof sys.u === 'string' ? nm(sys.u) : '';
    switch (sys.a) {
      case 'added': return t('{a} added {b}', { a, b });
      case 'removed': return t('{a} removed {b}', { a, b });
      case 'left': return t('{a} left', { a });
      case 'admin': return t('{a} made {b} an admin', { a, b });
      case 'unadmin': return t('{a} dismissed {b} as admin', { a, b });
      default: return '';
    }
  }

  /** {creator, admins: Set, isAdmin} from the server, or null before the SQL update. */
  async groupMeta(chatId) {
    const { data, error } = await this.sb.rpc('vayro_group_meta', { p_chat: chatId });
    if (error || !data || typeof data !== 'object') { if (error) console.warn('group meta', error.message); return null; }
    return { creator: data.creator || null, admins: new Set((data.admins || []).map(String)), isAdmin: data.is_admin === true };
  }

  async sendGroupNotice(chatId, a, u, fallback) {
    this.memberCache.delete(chatId);
    await this.send(chatId, 'text', { t: fallback, sys: u ? { a, u } : { a } });
  }

  groupErr(e) {
    const s = e?.message || String(e);
    if (/only group admins/.test(s)) return t('Only group admins can do that');
    if (/creator/.test(s)) return t('The group creator can’t be removed or dismissed');
    if (/PGRST202|Could not find the function/.test(s + (e?.code || ''))) return t('This needs a server update (the owner runs the Supabase SQL).');
    return s;
  }

  /** Each returns an error to show, or null. */
  async groupAdd(chatId, ids) {
    const { error } = await this.sb.rpc('vayro_group_add', { p_chat: chatId, p_users: ids });
    if (error) return this.groupErr(error);
    for (const id of ids) await this.sendGroupNotice(chatId, 'added', id, t('{a} added {b}', { a: this.myName(), b: this.nameOf(id) }));
    await this.loadChats();
    return null;
  }
  async groupRemove(chatId, uid) {
    // Tell the group first, while the removed person can still read it.
    await this.sendGroupNotice(chatId, 'removed', uid, t('{a} removed {b}', { a: this.myName(), b: this.nameOf(uid) }));
    const { error } = await this.sb.rpc('vayro_group_remove', { p_chat: chatId, p_user: uid });
    this.memberCache.delete(chatId);
    if (error) return this.groupErr(error);
    await this.loadChats();
    return null;
  }
  async groupSetAdmin(chatId, uid, admin) {
    const { error } = await this.sb.rpc('vayro_group_set_admin', { p_chat: chatId, p_user: uid, p_admin: admin });
    if (error) return this.groupErr(error);
    const b = this.nameOf(uid), a = this.myName();
    await this.sendGroupNotice(chatId, admin ? 'admin' : 'unadmin', uid, admin ? t('{a} made {b} an admin', { a, b }) : t('{a} dismissed {b} as admin', { a, b }));
    return null;
  }
  async groupLeave(chatId) {
    await this.sendGroupNotice(chatId, 'left', null, t('{a} left', { a: this.myName() }));
    const { error } = await this.sb.rpc('vayro_group_leave', { p_chat: chatId });
    if (error) return this.groupErr(error);
    this.memberCache.delete(chatId);
    if (this.view?.chat.id === chatId) this.closeChat();
    this.chats.delete(chatId);
    this.renderChatList(); this.updateTitle();
    this.loadChats();
    return null;
  }

  // ---------------------------------------------------------------- SETTINGS
  async openSettings() {
    if (innerWidth <= 768 && this.shell && !this.view) { this.showTab('you'); return; }
    const s = sheet(h('div'), {});
    s.panel.lastChild.replaceWith(this.settingsContent(() => s.close()));
  }

  /** Settings as a node: in a sheet (desktop) or inside the "You" tab (phones). */
  settingsContent(closeFn) {
    const close = () => closeFn?.();
    const p = this.profile;
    const wrap = h('div', { class: 'settings' });
    const item = (ic, label, fn, extra = null, cls = '') => h('button', { class: 'set-item ' + cls, type: 'button', onclick: fn }, icon(ic, 20), h('span', null, label), extra);
    const notifBtn = pushConfigured || isNative ? this.pushSettingItem() : ('Notification' in window) ? item('bell', t('Notifications'), async () => {
      const r = await Notification.requestPermission(); toast(r === 'granted' ? t('Notifications on (while the app is open)') : t('Notifications blocked in browser settings'));
    }, h('small', null, Notification.permission === 'granted' ? t('On') : t('Off'))) : null;
    const langName = LANGS.find((l) => l.code === getLang())?.name || 'English';
    const usedEl = h('small', null, '…');
    S.mediaUsage().then((u) => { usedEl.textContent = fmtSize(u); }).catch(() => {});
    const fpEl = h('small', { class: 'mono' }, '…');
    E2E.keyFingerprint(this.myJwk).then((fp) => { fpEl.textContent = fp; }).catch(() => {});
    const blockedN = this.prefs.blocked.size;
    wrap.append(
      h('button', { class: 'set-profile', type: 'button', onclick: () => { close(); this.renderProfileEdit(); } }, avatar(this.myName(), this.avatarUrl(p), 72),
        h('div', null, h('h3', null, p.display_name || p.username), h('p', { class: 'muted' }, '@' + p.username), h('p', { class: 'small' }, p.about || ''))),
      item('user', t('Edit profile'), () => { close(); this.renderProfileEdit(); }),
      this.me.email ? item('key', t('Change password'), () => this.changePassword()) : null,
      item(this.contacts?.ready && p.account_type === 'private' ? 'lock' : 'globe', t('Account privacy'), (e) => { if (this.contacts?.ready) this.pickAccountPrivacy(e.currentTarget, close); else toast(t('Available after the next server update.')); },
        h('small', null, this.contacts?.ready ? (p.account_type === 'private' ? t('Private') : t('Public')) : t('Public'))),
      item('star', t('Starred messages'), () => { close(); this.showStarred(); }),
      item('users', t('New group'), () => { close(); this.newGroup(); }),
      item('archive', t('Archived chats'), () => { close(); this.showTab('chats'); this.showArchived = true; this.renderChatList(); }),
      h('h4', { class: 'set-h' }, t('Privacy')),
      item('eyeOff', t('Hidden chats'), () => { close(); this.setupLock(!this.prefs.lock); }, h('small', null, this.prefs.lock ? (this.prefs.lock.kind === 'pin' ? t('PIN set — change') : t('Password set — change')) : t('Set PIN'))),
      item('ban', t('Blocked contacts'), () => { close(); this.showBlocked(); }, h('small', null, String(blockedN))),
      h('h4', { class: 'set-h' }, t('Notifications')),
      notifBtn,
      h('h4', { class: 'set-h' }, t('Appearance')),
      item(document.documentElement.dataset.theme === 'light' ? 'sun' : 'moon', t('Theme'), (e) => this.pickTheme(e.currentTarget), h('small', null, this.themeLabel())),
      item('globe', t('Language'), () => this.pickLanguage(), h('small', null, langName)),
      h('h4', { class: 'set-h' }, t('Storage & security')),
      h('div', { class: 'set-item static' }, icon('shield', 20), h('span', null, t('This device’s key')), fpEl),
      item('image', t('Clear media cache'), async () => { await S.mediaClear(); usedEl.textContent = fmtSize(0); toast(t('Local media cache cleared')); }, usedEl),
      this.isAdmin ? h('a', { class: 'set-item', href: 'admin.html' }, icon('shield', 20), h('span', null, t('Admin panel')), h('small', null, t('Admins only'))) : null,
      h('h4', { class: 'set-h' }, t('Your data')),
      item('download', t('Download my data'), () => this.exportData()),
      h('a', { class: 'set-item', href: 'privacy.html', target: '_blank', rel: 'noopener' }, icon('lock', 20), h('span', null, t('Privacy policy & grievance'))),
      item('trash', t('Delete my account and all data'), () => { close(); this.deleteAccount(); }, null, 'danger'),
      item('logout', t('Sign out'), () => { close(); this.signOut(); }),
      h('h4', { class: 'set-h' }, t('More')),
      item('heart', t('Invite a friend'), () => this.inviteFriend()),
      item('download', t('Get the Android app'), () => window.open('download.html', '_blank', 'noopener')),
      this.ygSection(),
      h('p', { class: 'small muted center' }, `${CONFIG.APP_NAME} · ${t('no ads, no trackers')} · ${t('Grievance')}: ${CONFIG.GRIEVANCE_EMAIL}`));
    return wrap;
  }

  themeLabel() {
    const saved = localStorage.getItem(THEME_KEY);
    return !saved ? t('Automatic') : saved === 'light' ? t('Light') : t('Dark');
  }

  /** Automatic (follow the device) / Light / Dark, like the app. */
  pickTheme(anchor) {
    const set = (v) => {
      if (v === 'auto') { localStorage.removeItem(THEME_KEY); applyTheme(); }
      else localStorage.setItem(THEME_KEY, applyTheme(v));
      haptic();
      const small = anchor?.querySelector('small'); if (small) small.textContent = this.themeLabel();
    };
    const cur = localStorage.getItem(THEME_KEY) || 'auto';
    popMenu([
      [cur === 'auto' ? 'check' : 'auto', t('Automatic'), () => set('auto')],
      [cur === 'light' ? 'check' : 'sun', t('Light'), () => set('light')],
      [cur === 'dark' ? 'check' : 'moon', t('Dark'), () => set('dark')],
    ], { anchor, header: h('div', { class: 'menu-head' }, t('Theme')) });
  }

  /** Change the account password. The current one is checked with a separate,
   *  throw-away sign-in (this session is not touched), then updateUser. */
  changePassword() {
    const cur = h('input', { class: 'field', type: 'password', autocomplete: 'current-password', placeholder: t('Current password') });
    const a = h('input', { class: 'field', type: 'password', autocomplete: 'new-password', placeholder: t('New password (at least 8 characters)') });
    const b = h('input', { class: 'field', type: 'password', autocomplete: 'new-password', placeholder: t('Repeat it') });
    const msg = h('p', { class: 'auth-msg', role: 'alert' });
    const save = h('button', { class: 'btn primary', type: 'button', onclick: async () => {
      msg.textContent = '';
      if (!cur.value) { msg.textContent = t('Enter your current password.'); return; }
      if (a.value.length < 8) { msg.textContent = t('Use at least 8 characters for your password.'); return; }
      if (a.value !== b.value) { msg.textContent = t('The two entries do not match.'); return; }
      if (a.value === cur.value) { msg.textContent = t('The new password must be different from the current one.'); return; }
      save.disabled = true;
      try {
        const { createClient } = await import(CONFIG.SUPABASE_JS_URL);
        const check = createClient(CONFIG.SUPABASE_URL, CONFIG.SUPABASE_ANON_KEY, { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false, storageKey: 'vayro-password-check' } });
        const { error: e1 } = await check.auth.signInWithPassword({ email: this.me.email, password: cur.value });
        check.auth.signOut({ scope: 'local' }).catch(() => {});
        if (e1) { msg.textContent = /invalid|credential/i.test(e1.message) ? t('The current password is wrong.') : e1.message; return; }
        const { error: e2 } = await this.sb.auth.updateUser({ password: a.value });
        if (e2) { msg.textContent = /reauthentication/i.test(e2.message) ? t('The server asks for an email confirmation before changing the password. Turn off “Secure password change” in Supabase → Authentication, or change it on the website.') : e2.message; return; }
        s.close(); toast(t('Password changed'));
      } catch (e) { msg.textContent = isNetworkError(e) ? t('No connection. Try again.') : (e.message || String(e)); }
      finally { save.disabled = false; }
    } }, t('Save'));
    const s = sheet(h('div', { class: 'dialog' }, h('div', { class: 'shield-hero' }, icon('key', 34)), h('h3', null, t('Change password')),
      cur, a, b, msg, h('div', { class: 'row-end' }, h('button', { class: 'btn ghost', type: 'button', onclick: () => s.close() }, t('Cancel')), save)));
    cur.focus();
  }

  async inviteFriend() {
    const url = new URL('download.html', location.href).href;
    const text = t('Let’s chat on {app}: private, end-to-end encrypted chat. Get it here: {url}', { app: CONFIG.APP_NAME, url });
    try {
      if (navigator.share) { await navigator.share({ title: CONFIG.APP_NAME, text }); return; }
      await navigator.clipboard.writeText(text); toast(t('Copied'));
    } catch (e) { if (e?.name !== 'AbortError') toast(text, 6000); }
  }

  /** "Also from YG": the same list as the app's You tab (table yg_apps, managed in admin.html). */
  ygSection() {
    const box = h('div', { class: 'yg', hidden: true });
    const icons = { pdf: 'file', print: 'file', scan: 'camera', web: 'globe', tools: 'settings', chat: 'chat', photo: 'image', video: 'video', music: 'music', shop: 'apps', money: 'apps' };
    this.sb.from('yg_apps').select('name,url,icon,logo_url,sort').eq('enabled', true).order('sort').order('created_at').then(({ data, error }) => {
      const list = (error ? [] : data || []).filter((a) => a.name && /^https?:\/\//.test(a.url || ''));
      if (!list.length) return;
      box.replaceChildren(h('h4', { class: 'set-h' }, t('Also from {name}', { name: 'YG' })),
        h('div', { class: 'yg-row' }, list.map((a) => h('a', { class: 'yg-app', href: a.url, target: '_blank', rel: 'noopener' },
          h('span', { class: 'yg-ic' }, a.logo_url && /^https:\/\//.test(a.logo_url) ? h('img', { src: a.logo_url, alt: '', loading: 'lazy', onerror: (e) => e.currentTarget.replaceWith(icon(icons[a.icon] || 'apps', 24)) }) : icon(icons[a.icon] || 'apps', 24)),
          h('span', { class: 'yg-name' }, a.name)))));
      box.hidden = false;
    }, () => {});
    return box;
  }

  pickLanguage() {
    const cur = getLang();
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, t('Language')),
      h('div', { class: 'list' }, LANGS.map((l) => h('button', { class: 'list-item' + (l.code === cur ? ' accent' : ''), type: 'button', onclick: () => { s.close(); if (l.code !== cur) setLang(l.code); } },
        icon(l.code === cur ? 'check' : 'globe', 20), h('div', { class: 'grow' }, l.name))))));
  }

  showBlocked() {
    const ids = [...this.prefs.blocked];
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, t('Blocked contacts')),
      ids.length ? h('div', { class: 'list' }, ids.map((uid) => h('div', { class: 'list-item' }, avatar(this.nameOf(uid), this.avatarUrl(this.profiles.get(uid)), 38),
        h('div', { class: 'grow' }, this.nameOf(uid)),
        h('button', { class: 'btn sm ghost', type: 'button', onclick: async () => { s.close(); await this.toggleBlock(uid); this.showBlocked(); } }, t('Unblock'))))) :
        h('p', { class: 'muted' }, t('Nobody is blocked.'))));
    ids.forEach((u) => { if (!this.profiles.has(u)) this.profileOf(u); });
  }

  async autoNativePush() {
    try {
      if (localStorage.getItem('hush.pushOff')) return;
      const info = await nativeInfo();
      if (!info?.firebase) return;
      await enablePush(this.sb);
    } catch (e) { console.warn('native push', e); }
  }

  pushSettingItem() {
    const label = { on: t('On'), off: t('Off'), blocked: t('Blocked in browser'), unsupported: t('Not supported here') };
    const st = h('small', null, label[pushState()] || t('Off'));
    const sw = h('span', { class: 'switch' + (pushState() === 'on' ? ' on' : ''), role: 'switch', 'aria-checked': String(pushState() === 'on') });
    const item = h('button', { class: 'set-item push-item', type: 'button', onclick: async () => {
      item.disabled = true;
      try {
        if (pushState() === 'on') { await disablePush(this.sb); toast(t('Push notifications off for this device')); }
        else { await enablePush(this.sb); toast(t('Push notifications on — you will be notified even when Vayro is closed')); }
      } catch (e) { toast(e.message || String(e), 4500); }
      finally {
        item.disabled = false; st.textContent = label[pushState()] || t('Off');
        sw.classList.toggle('on', pushState() === 'on'); sw.setAttribute('aria-checked', String(pushState() === 'on'));
      }
    } }, icon('info', 20), h('span', null, t('Push notifications'), h('small', { class: 'block muted' }, t('Shows who wrote, never the message'))), st, sw);
    if (!pushAvailable()) item.disabled = pushState() === 'unsupported';
    return item;
  }

  renderProfileEdit() {
    const was = this.profile;
    this.view?.destroy(); this.view = null;
    this.renderProfileSetup();
    const back = h('button', { class: 'btn ghost wide', type: 'button', onclick: () => { this.profile = was; this.renderShell(); this.loadChats(); } }, t('Cancel'));
    root.querySelector('form')?.append(back);
    root.querySelector('h2').textContent = t('Edit profile');
    this.enterApp = this.enterAppAfterEdit;
  }
  async enterAppAfterEdit() {
    delete this.enterApp; // restore prototype method
    this.profiles.set(this.me.id, this.profile);
    this.renderShell(); await this.loadChats(); toast(t('Profile saved'));
  }

  async showStarred(chatId) {
    const all = (await S.flagsAll()).filter((f) => f.star && (!chatId || f.chatId === chatId)).sort((a, b) => (b.at || '').localeCompare(a.at || ''));
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, t('Starred messages')),
      all.length ? h('div', { class: 'list' }, all.map((f) => h('button', { class: 'list-item', type: 'button', onclick: () => { s.close(); this.openChat(f.chatId); } },
        icon('star', 18, 'star-ic'), h('div', { class: 'grow' }, h('b', null, this.nameOf(f.sender)), h('small', { class: 'muted block' }, f.snippet)), h('small', { class: 'muted' }, fmtListTime(f.at))))) :
        h('p', { class: 'muted' }, t('Long-press any message and tap Star to keep it here. Stars stay on this device only.'))));
  }

  async exportData() {
    toast(t('Preparing your data…'));
    try {
      const { data: prof } = await this.sb.from('profiles').select('*').eq('id', this.me.id).single();
      const { data: keys } = await this.sb.from('device_keys').select('id,public_key,created_at').eq('user_id', this.me.id);
      const { data: chats } = await this.sb.rpc('my_chats');
      const sent = [];
      let from = 0;
      for (;;) {
        const { data } = await this.sb.from('messages').select('*').eq('sender_id', this.me.id).order('created_at', { ascending: true }).range(from, from + 499);
        if (!data?.length) break;
        for (const r of data) {
          const d = await this.decrypt(r);
          sent.push({ id: r.id, chat_id: r.chat_id, kind: r.kind, created_at: r.created_at, edited_at: r.edited_at, deleted_at: r.deleted_at,
            text: d.deleted ? null : d.payload ? (d.payload.t || '') : '[encrypted for an older device — not readable here]',
            file: d.payload?.m ? { name: d.payload.m.name, size: d.payload.m.size, type: d.payload.m.mime } : undefined });
        }
        if (data.length < 500) break; from += 500;
      }
      const { data: reacts } = await this.sb.from('reactions').select('message_id,emoji,created_at').eq('user_id', this.me.id);
      const out = {
        exported_at: new Date().toISOString(), app: CONFIG.APP_NAME,
        note: 'Your personal data held by this service. Message text is decrypted on your device for this export; the server only stores ciphertext.',
        account: { id: this.me.id, email: this.me.email, created_at: this.me.created_at },
        profile: prof, device_public_keys: keys,
        chats: (chats || []).map((c) => ({ chat_id: c.chat_id, is_group: c.is_group, title: c.title, with: c.peer_id ? this.nameOf(c.peer_id) : undefined, members: c.member_count, last_message_at: c.last_message_at })),
        messages_sent: sent, reactions: reacts,
        on_this_device: { starred: (await S.flagsAll()).filter((f) => f.star) },
      };
      downloadBlob(new Blob([JSON.stringify(out, null, 2)], { type: 'application/json' }), `hush-my-data-${new Date().toISOString().slice(0, 10)}.json`);
    } catch (e) { toast(t('Export failed: {e}', { e: e.message || e })); }
  }

  async deleteAccount() {
    const ok = await confirmDialog({ title: t('Delete account and all data?'),
      text: t('This permanently deletes your profile, your keys, every message you sent, your reactions and all files you uploaded. It cannot be undone. Type DELETE to confirm. · આ પાછું લાવી શકાશે નહીં.'),
      ok: t('Delete forever'), danger: true, input: { placeholder: 'DELETE', match: 'DELETE', label: 'Type DELETE' } });
    if (!ok) return;
    toast(t('Deleting…'), 8000);
    try {
      const { data: files, error } = await this.sb.rpc('my_media_paths');
      if (error) throw error;
      for (const bucket of ['media', 'avatars']) {
        const paths = files.filter((f) => f.bucket_id === bucket).map((f) => f.media_path);
        for (let i = 0; i < paths.length; i += 100) {
          const { error: e } = await this.sb.storage.from(bucket).remove(paths.slice(i, i + 100));
          if (e) throw e;
        }
      }
      const { error: e2 } = await this.sb.rpc('delete_my_account');
      if (e2) throw e2;
      await S.wipeAll();
      Object.keys(localStorage).filter((k) => k.startsWith('hush.')).forEach((k) => localStorage.removeItem(k));
      await this.sb.auth.signOut().catch(() => {});
      root.replaceChildren(h('main', { class: 'auth' }, h('div', { class: 'auth-card glass center' }, h('h2', null, t('Your account was deleted')), h('p', { class: 'muted' }, t('All your data has been removed. Thank you for using {app}.', { app: CONFIG.APP_NAME })), h('button', { class: 'btn primary', onclick: () => location.reload() }, t('Done')))));
    } catch (e) { toast(t('Delete failed: {e}', { e: e.message || e }), 6000); }
  }

  signOut() {
    const go = async (wipe) => {
      sh.close();
      await forgetPush(this.sb).catch(() => {});
      this.teardown();
      await this.sb.auth.signOut().catch(() => {});
      if (wipe) { await S.wipeAll(); Object.keys(localStorage).filter((k) => k.startsWith('hush.')).forEach((k) => localStorage.removeItem(k)); }
      this.renderAuth();
    };
    const sh = sheet(h('div', { class: 'dialog' }, h('h3', null, t('Sign out?')),
      h('p', { class: 'muted' }, t('Keep: your encryption key stays on this device so your chats are readable when you sign back in. Wipe: removes the key and cached media — use this on a shared device (old messages will no longer be readable anywhere except a device that still has its key).')),
      h('div', { class: 'row-end wrap' },
        h('button', { class: 'btn ghost', onclick: () => sh.close() }, t('Cancel')),
        h('button', { class: 'btn danger', onclick: () => go(true) }, t('Sign out & wipe')),
        h('button', { class: 'btn primary', onclick: () => go(false) }, t('Sign out')))));
  }
}

// ------------------------------------------------------------------ boot
function renderNotConfigured() {
  root.replaceChildren(h('main', { class: 'auth' }, h('div', { class: 'auth-card glass' },
    h('div', { class: 'brand' }, h('div', { class: 'logo-orb' }), h('h1', null, CONFIG.APP_NAME)),
    h('h2', null, 'Almost there'),
    h('p', null, 'Open ', h('code', null, 'config.js'), ' and paste your Supabase Project URL and anon (publishable) key. See README.md, step 4.'),
    h('p', { class: 'muted small' }, 'This screen shows because config.js still has the placeholder values.'))));
}

if ('serviceWorker' in navigator && location.protocol !== 'file:') {
  // New website version: the new sw.js takes over (skipWaiting + claim) and we
  // offer a reload, like the app's "Update available". Only when an older
  // service worker was already running (not on the very first visit).
  const hadController = !!navigator.serviceWorker.controller;
  let updateShown = false;
  navigator.serviceWorker.addEventListener?.('controllerchange', () => {
    if (!hadController || updateShown) return;
    updateShown = true;
    showWebUpdateBar();
  });
  navigator.serviceWorker.register('sw.js').then((reg) => {
    // Look for a new version when the tab comes back and every 30 minutes.
    const check = () => reg.update().catch(() => {});
    document.addEventListener('visibilitychange', () => { if (!document.hidden) check(); });
    setInterval(check, 30 * 60 * 1000);
  }).catch((e) => console.warn('SW', e));
  navigator.serviceWorker.addEventListener?.('message', (e) => {
    const app = window.hushApp; if (!app?.me) return;
    if (e.data?.openChat) app.openChat(e.data.openChat);
    if (e.data?.pushRefresh) refreshPush(app.sb);
  });
}
function showWebUpdateBar() {
  if (document.querySelector('.update-bar')) return;
  const bar = h('div', { class: 'update-bar glass', role: 'status', 'aria-live': 'polite' },
    h('span', null, t('New version available')),
    h('button', { class: 'btn primary small', type: 'button', onclick: () => location.reload() }, t('Reload')),
    h('button', { class: 'icon-btn', type: 'button', 'aria-label': t('Close'), title: t('Close'), onclick: () => bar.remove() }, icon('x', 18)));
  document.body.append(bar);
}
if (!window.isSecureContext && location.hostname !== 'localhost') {
  document.body.prepend(h('div', { class: 'insecure' }, 'Open this site over HTTPS — install, camera, microphone and encryption need a secure connection.'));
}

(async () => {
  if (!configured) return renderNotConfigured();
  try {
    const sb = await getClient();
    const app = window.hushApp = new App(sb);
    await app.boot();
  } catch (e) {
    console.error(e);
    root.replaceChildren(h('div', { class: 'center-card glass' }, h('h2', null, 'Could not load'), h('p', { class: 'muted' }, 'Check your internet connection. ' + (e.message || '')), h('button', { class: 'btn primary', onclick: () => location.reload() }, 'Retry')));
  }
})();
