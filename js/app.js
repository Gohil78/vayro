// Vayro — app shell: auth, consent, profile, chat list, settings, sending,
// device keys, realtime subscriptions, offline outbox, storage hygiene.
import { CONFIG } from '../config.js';
import { getClient, configured, chOpts, isNetworkError, isAuthError } from './supa.js';
import { h, $, icon, iconBtn, toast, haptic, sheet, confirmDialog, fmtListTime, fmtFull, fmtSize, avatar, uuid, debounce, downloadBlob } from './util.js';
import * as E2E from './crypto.js';
import { t, LANGS, getLang, setLang } from './i18n.js';
import * as S from './store.js';
import { uploadEncrypted, compressImage } from './media.js';
import { ChatView, mediaLabel } from './chatview.js';
import { CallManager } from './calls.js';
import { pushConfigured, pushAvailable, pushState, enablePush, disablePush, refreshPush, forgetPush } from './push.js';
import { OfficialView, OFFICIAL_ID, officialName, officialAvatar, officialBanner, verifiedBadge } from './official.js';

const root = document.getElementById('app');

// ------------------------------------------------------------------ theme
const THEME_KEY = 'hush.theme';
function applyTheme(t) {
  const mode = t || localStorage.getItem(THEME_KEY) || (matchMedia('(prefers-color-scheme: light)').matches ? 'light' : 'dark');
  document.documentElement.dataset.theme = mode;
  document.querySelector('meta[name=theme-color]')?.setAttribute('content', mode === 'light' ? '#faf8f3' : '#000000');
  return mode;
}
applyTheme();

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
      root.replaceChildren(h('div', { class: 'splash' }, h('div', { class: 'logo-orb' }), h('p', { class: 'muted' }, 'Unlocking your chats…')));
      const { data: prof, error } = await this.sb.from('profiles').select('*').eq('id', this.me.id).maybeSingle();
      if (error) throw error;
      this.profile = prof || { id: this.me.id };
      const { data: st } = await this.sb.rpc('my_account_status');
      const status = Array.isArray(st) ? st[0] : st;
      this.isAdmin = !!status?.is_admin;
      if (status?.blocked) { this.renderBlocked(status.reason); return; }
      if (!this.profile.username || !this.profile.consent_at) { this.renderProfileSetup(); return; }
      await this.enterApp();
    } catch (e) {
      console.error(e);
      root.replaceChildren(h('div', { class: 'center-card glass' }, h('h2', null, 'Could not connect'), h('p', { class: 'muted' }, String(e.message || e)),
        h('button', { class: 'btn primary', onclick: () => location.reload() }, 'Retry')));
    } finally { this.starting = false; }
  }

  async enterApp() {
    this.profiles.set(this.me.id, this.profile);
    await this.ensureDeviceKey();
    this.renderShell();
    this.calls = new CallManager(this);
    this.calls.init();
    this.subscribe();
    this.startPresence();
    await this.loadChats();
    this.sb.rpc('mark_delivered', { p_chat: null });
    this.flushOutbox();
    this.loadAnnouncements();
    refreshPush(this.sb);
    setTimeout(() => this.cleanupMedia(), 6000);
    this.intervals.push(setInterval(() => this.cleanupMedia(), 10 * 60e3));
    this.onOnline = () => { this.setOffline(false); this.flushOutbox(); this.loadChats(); };
    this.onOffline = () => this.setOffline(true);
    addEventListener('online', this.onOnline); addEventListener('offline', this.onOffline);
    this.setOffline(!navigator.onLine);
    const want = new URLSearchParams(location.search).get('chat') || sessionStorage.getItem('hush.open');
    const fromLink = new URLSearchParams(location.search).get('chat');
    if (fromLink) history.replaceState(history.state, '', location.pathname);   // opened from a notification
    if (want === OFFICIAL_ID && (fromLink || innerWidth >= 900)) this.openChat(OFFICIAL_ID, !!fromLink);
    else if (want && this.chats.has(want) && (fromLink || innerWidth >= 900)) this.openChat(want, !!fromLink);
  }

  teardown() {
    this.view?.destroy(); this.view = null;
    this.calls?.destroy(); this.calls = null;
    for (const ch of this.subs) this.sb.removeChannel(ch);
    this.subs = [];
    this.intervals.forEach(clearInterval); this.intervals = [];
    removeEventListener('online', this.onOnline); removeEventListener('offline', this.onOffline);
    document.removeEventListener('visibilitychange', this.onVis);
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
    this.kid = k.kid; this.priv = k.priv; this.myJwk = k.jwk;
    this.pubs.set(k.kid, { pub: k.pub, jwk: k.jwk, uid: this.me.id });
  }
  later(fn, ms) { setTimeout(fn, ms); }

  newDeviceNotice() {
    const s = sheet(h('div', { class: 'dialog' }, h('div', { class: 'shield-hero' }, icon('lock', 36)),
      h('h3', null, 'New device, new keys'),
      h('p', null, 'You signed in on a new device (or cleared this browser). For your security, a fresh encryption key was created here.'),
      h('p', { class: 'muted' }, 'Messages sent before now were locked to your old device, so they can’t be read here — just like WhatsApp without a backup. New messages work normally. Your contacts will see that your security code changed.'),
      h('div', { class: 'row-end' }, h('button', { class: 'btn primary', onclick: () => s.close() }, 'Got it'))));
  }
  replacedNotice(k) {
    const s = sheet(h('div', { class: 'dialog' }, h('div', { class: 'shield-hero' }, icon('shield', 36)),
      h('h3', null, 'Your account is active on another device'),
      h('p', { class: 'muted' }, `${CONFIG.APP_NAME} works on one device at a time. New messages are being encrypted for your other device, so this one can’t read them.`),
      h('div', { class: 'row-end' },
        h('button', { class: 'btn ghost', onclick: () => { s.close(); this.signOut(); } }, 'Sign out here'),
        h('button', { class: 'btn primary', onclick: async () => { await this.sb.from('profiles').update({ current_key_id: k.kid }).eq('id', this.me.id); this.profile.current_key_id = k.kid; s.close(); toast('This device is now active'); } }, 'Use this device'))));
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
  nameOf(uid) { if (uid === this.me?.id) return 'You'; const p = this.profiles.get(uid); return p?.display_name || (p?.username ? '@' + p.username : 'Someone'); }
  myName() { return this.profile?.display_name || this.profile?.username || 'Someone'; }
  hueOf(uid) { let x = 0; for (const c of uid || '') x = (x * 33 + c.charCodeAt(0)) >>> 0; return x % 360; }
  avatarUrl(p) { return p?.avatar_path ? this.sb.storage.from('avatars').getPublicUrl(p.avatar_path).data.publicUrl : null; }
  chatName(c) { return c.is_group ? (c.title || 'Group') : this.nameOf(c.peer_id); }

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
      if (missing.length) toast(`${missing.map((m) => this.nameOf(m.uid)).join(', ')} hasn't set up ${CONFIG.APP_NAME} on a device yet and won't be able to read this.`, 4500);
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
    } catch (err) {
      console.warn('send failed', err);
      if (!item?.row) { view()?.removeLocal(id); toast('Could not encrypt the message: ' + (err.message || err)); }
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
      if (soft) view()?.markQueued(item.id);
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
    if (!navigator.onLine || this.flushing) return;
    this.flushing = true;
    try {
      const items = await S.outboxAll();
      for (const it of items.sort((a, b) => a.at.localeCompare(b.at))) {
        if (!navigator.onLine) break;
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
      if (error || !data) { toast(/2 minutes|window/.test(error?.message || '') || !data ? 'The 2-minute edit window has passed' : 'Edit failed: ' + error.message); return null; }
      this.decCache.set(data.id + '|' + (data.edited_at || ''), { payload });
      haptic(8);
      return data;
    } catch (err) { toast('Edit failed'); return null; }
  }

  async forward(m) {
    const list = [...this.chats.values()];
    const picked = new Set();
    const go = h('button', { class: 'btn primary', disabled: true, onclick: async () => {
      s.close();
      let blob = null;
      if (m.payload.m) {
        try { const { fetchMedia } = await import('./media.js'); blob = await fetchMedia(this, m); }
        catch { return toast('This media is no longer available to forward'); }
      }
      const payload = { t: m.payload.t || '', fw: true, m: m.payload.m ? { ...m.payload.m, k: undefined, iv: undefined } : undefined };
      for (const cid of picked) await this.send(cid, m.row.kind, payload, { blob });
      toast(`Forwarded to ${picked.size} chat${picked.size > 1 ? 's' : ''}`);
    } }, icon('forward', 18), ' Forward');
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, 'Forward to…'),
      h('div', { class: 'list pick' }, list.map((c) => {
        const cb = h('input', { type: 'checkbox', 'aria-label': this.chatName(c), onchange: () => { cb.checked ? picked.add(c.id) : picked.delete(c.id); go.disabled = !picked.size; } });
        return h('label', { class: 'list-item' }, avatar(this.chatName(c), c.is_group ? null : this.avatarUrl(this.profiles.get(c.peer_id)), 38), h('div', { class: 'grow' }, this.chatName(c)), cb);
      })), h('div', { class: 'row-end' }, go)));
  }

  // ---------------------------------------------------------------- receipts & media hygiene
  markRead = debounce(async (chatId) => {
    if (document.hidden || this.view?.chat.id !== chatId) return;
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
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'receipts' }, ({ new: r }) => this.view?.onReceipt(r))
      .on('postgres_changes', { event: '*', schema: 'public', table: 'reactions' }, (p) => this.view?.onReaction(p.eventType, p.eventType === 'DELETE' ? p.old : p.new))
      .on('postgres_changes', { event: '*', schema: 'public', table: 'chat_members', filter: 'user_id=eq.' + this.me.id }, () => this.loadChats())
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'broadcasts' }, () => this.loadAnnouncements(true))
      .subscribe((status) => { if (status === 'SUBSCRIBED' && this.wasDown) { this.wasDown = false; this.loadChats(); this.view && this.openChat(this.view.chat.id, false); } if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') this.wasDown = true; });
    this.subs.push(ch);
  }

  async onMessageInsert(row) {
    if (!this.chats.has(row.chat_id)) { await this.loadChats(); }
    const mine = row.sender_id === this.me.id;
    const d = await this.decrypt(row);
    const open = this.view?.chat.id === row.chat_id && !document.hidden;
    const c = this.chats.get(row.chat_id);
    if (c && !mine && !open && !this.decCache.has(row.id + '|seen')) { c.unread = (c.unread || 0) + 1; this.decCache.set(row.id + '|seen', true); }
    this.bumpChat(row.chat_id, row, d.payload, d.err);
    if (this.view?.chat.id === row.chat_id) this.view.onInsert(row);
    if (!mine) {
      this.deliveredSoon();
      if (open) this.markRead(row.chat_id);
      else {
        this.blip();
        const name = c ? this.chatName(c) : 'New message';
        this.notify(name, d.payload?.t ? (c?.is_group ? this.nameOf(row.sender_id) + ': ' : '') + d.payload.t.slice(0, 80) : mediaLabel(row.kind), row.chat_id);
      }
    }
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
    ch.subscribe((status) => { if (status === 'SUBSCRIBED' && !document.hidden) track(); });
    this.subs.push(ch);
    const seen = () => this.sb.from('profiles').update({ last_seen: new Date().toISOString() }).eq('id', me).then(() => {}, () => {});
    this.onVis = () => {
      if (document.hidden) { ch.untrack().catch(() => {}); seen(); }
      else { this.sb.auth.startAutoRefresh?.(); track(); seen(); this.flushOutbox(); if (this.view) this.markRead(this.view.chat.id); }
    };
    document.addEventListener('visibilitychange', this.onVis);
    this.intervals.push(setInterval(() => { if (!document.hidden) seen(); }, 120e3));
    seen();
  }

  // ---------------------------------------------------------------- Vayro Official (broadcasts)
  async loadAnnouncements(live = false) {
    const { data, error } = await this.sb.rpc('my_announcements', { p_limit: 50 });
    if (error) { console.warn('announcements', error.message); return; }
    const before = new Set(this.announcements.map((a) => a.id));
    this.announcements = data || [];
    const fresh = this.announcements.filter((a) => !before.has(a.id));
    if (this.view?.chat.id === OFFICIAL_ID) { this.view.render(); if (fresh.length) this.markAnnouncementsRead(); }
    else if (live && fresh.length) { this.blip(); this.notify(officialName(), fresh[0].title + ': ' + fresh[0].body.slice(0, 80), OFFICIAL_ID); }
    this.renderChatList(); this.updateTitle();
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
      h('h2', null, 'This account is blocked'),
      h('p', { class: 'muted' }, `Your ${CONFIG.APP_NAME} account has been blocked by the ${CONFIG.APP_NAME} team, so you can't send or receive messages right now.`),
      reason ? h('p', { class: 'blocked-reason' }, h('b', null, 'Reason: '), reason) : null,
      h('p', { class: 'small muted' }, 'If you think this is a mistake, write to the Grievance Officer: ', h('a', { href: 'mailto:' + CONFIG.GRIEVANCE_EMAIL }, CONFIG.GRIEVANCE_EMAIL), '. You can still ask for your data to be deleted.'),
      h('p', { class: 'small muted', lang: 'gu' }, 'તમારું એકાઉન્ટ બ્લોક કરવામાં આવ્યું છે. ભૂલ લાગે તો ઉપરના ઈમેલ પર લખો.'),
      h('div', { class: 'row-end' },
        h('a', { class: 'btn ghost', href: 'privacy.html', target: '_blank', rel: 'noopener' }, 'Privacy policy'),
        h('button', { class: 'btn primary', onclick: async () => { await this.sb.auth.signOut().catch(() => {}); this.teardown(); this.renderAuth(); } }, 'Sign out')))));
  }

  // ---------------------------------------------------------------- notifications & sounds
  async notify(title, body, tag) {
    if (!document.hidden || !('Notification' in window) || Notification.permission !== 'granted') return;
    try { const reg = await navigator.serviceWorker?.getRegistration(); reg?.showNotification(title, { body, tag, icon: 'icons/icon-192.png', badge: 'icons/icon-192.png', data: { chat: tag } }); } catch {}
  }
  blip() {
    if (document.hidden) return;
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
    a.play().catch(() => toast('Tap again to play'));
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
    const email = h('input', { class: 'field', type: 'email', autocomplete: 'email', placeholder: 'you@example.com', 'aria-label': 'Email', required: true });
    const pass = h('input', { class: 'field', type: 'password', autocomplete: 'current-password', placeholder: 'Password (min 8 characters)', 'aria-label': 'Password', minlength: 8 });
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
      submit.textContent = m === 'signin' ? 'Sign in' : m === 'signup' ? 'Create account' : 'Email me a code';
      msg.textContent = '';
    };
    const tabs = h('div', { class: 'seg', role: 'tablist' },
      h('button', { type: 'button', dataset: { m: 'signin' }, onclick: () => setMode('signin') }, 'Sign in'),
      h('button', { type: 'button', dataset: { m: 'signup' }, onclick: () => setMode('signup') }, 'Create account'),
      h('button', { type: 'button', dataset: { m: 'code' }, onclick: () => setMode('code') }, 'Email code'));
    const submit = h('button', { class: 'btn primary wide', type: 'submit' }, 'Sign in');
    const form = h('form', { class: 'auth-form', onsubmit: async (e) => {
      e.preventDefault(); msg.textContent = '';
      const em = email.value.trim().toLowerCase();
      if (!em) return;
      if (mode !== 'signin' && !agree.checked) { msg.textContent = 'Please read the privacy notice and tick “I agree” to continue.'; consent.classList.add('shake'); setTimeout(() => consent.classList.remove('shake'), 400); return; }
      if (mode !== 'signin') localStorage.setItem('hush.consent', JSON.stringify({ v: CONFIG.PRIVACY_VERSION, at: new Date().toISOString() }));
      submit.disabled = true;
      try {
        if (mode === 'signin') {
          const { error } = await this.sb.auth.signInWithPassword({ email: em, password: pass.value });
          if (error) throw error;
        } else if (mode === 'signup') {
          if (pass.value.length < 8) throw new Error('Use at least 8 characters for your password.');
          const { data, error } = await this.sb.auth.signUp({ email: em, password: pass.value, options: { emailRedirectTo: location.origin + location.pathname } });
          if (error) throw error;
          if (!data.session) msg.textContent = 'Check your inbox and tap the confirmation link, then sign in here.';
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
        h('div', { class: 'brand' }, h('div', { class: 'logo-orb' }), h('div', null, h('h1', null, CONFIG.APP_NAME), h('p', { class: 'muted' }, 'Private chat, beautifully simple.'))),
        h('ul', { class: 'perks' },
          h('li', null, icon('lock', 16), ' End-to-end encrypted messages, media & calls'),
          h('li', null, icon('shield', 16), ' No ads. No tracking. Media auto-deletes from the server')),
        tabs, form, consent,
        h('p', { class: 'small muted center' }, h('a', { href: 'privacy.html' }, 'Privacy policy'), ' · ', h('button', { class: 'linkish', type: 'button', onclick: () => applyTheme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark') }, 'Light / dark')))));
    setMode('signin');
  }

  renderOtp(em) {
    const code = h('input', { class: 'field otp', inputmode: 'numeric', autocomplete: 'one-time-code', maxlength: 10, placeholder: '••••••', 'aria-label': 'Code from email' });
    const msg = h('p', { class: 'auth-msg', role: 'alert' });
    root.replaceChildren(h('main', { class: 'auth' }, h('div', { class: 'auth-card glass' },
      h('h2', null, 'Check your email'),
      h('p', { class: 'muted' }, `We sent a sign-in link and code to ${em}. Tap the link, or type the code here.`),
      h('form', { class: 'auth-form', onsubmit: async (e) => {
        e.preventDefault();
        const { error } = await this.sb.auth.verifyOtp({ email: em, token: code.value.trim(), type: 'email' });
        if (error) msg.textContent = error.message;
      } }, code, h('button', { class: 'btn primary wide', type: 'submit' }, 'Verify'), msg),
      h('button', { class: 'btn ghost wide', onclick: () => this.renderAuth() }, 'Back'))));
  }

  renderProfileSetup() {
    const p = this.profile;
    const needConsent = !p.consent_at;
    const pre = (() => { try { return JSON.parse(localStorage.getItem('hush.consent')); } catch { return null; } })();
    const agree = h('input', { type: 'checkbox', checked: !!pre });
    const uname = h('input', { class: 'field', placeholder: 'username', value: p.username || (this.me.email || '').split('@')[0].toLowerCase().replace(/[^a-z0-9_]/g, '').slice(0, 20), 'aria-label': 'Username', autocapitalize: 'off', spellcheck: false });
    const dname = h('input', { class: 'field', placeholder: 'Your name', value: p.display_name || '', maxlength: 40, 'aria-label': 'Display name' });
    const about = h('input', { class: 'field', placeholder: 'About (optional)', value: p.about || 'Hey there! I’m on ' + CONFIG.APP_NAME, maxlength: 140, 'aria-label': 'About' });
    const msg = h('p', { class: 'auth-msg', role: 'alert' });
    let avatarBlob = null;
    const av = h('div', { class: 'avatar-pick' }, avatar(dname.value || uname.value, this.avatarUrl(p), 96));
    const fileIn = h('input', { type: 'file', accept: 'image/*', hidden: true, onchange: async () => {
      const f = fileIn.files[0]; if (!f) return;
      const c = await compressImage(f, 320, 0.85); avatarBlob = c.blob;
      const url = URL.createObjectURL(avatarBlob);
      av.replaceChildren(h('div', { class: 'avatar', style: { width: '96px', height: '96px' } }, h('img', { src: url, alt: '' })));
    } });
    const save = h('button', { class: 'btn primary wide', type: 'submit' }, 'Continue');
    root.replaceChildren(h('main', { class: 'auth' }, h('form', { class: 'auth-card glass', onsubmit: async (e) => {
      e.preventDefault(); msg.textContent = '';
      const u = uname.value.trim().toLowerCase();
      if (!/^[a-z0-9_]{3,20}$/.test(u)) { msg.textContent = 'Username: 3–20 characters, letters a–z, numbers or _'; return; }
      if (needConsent && !agree.checked) { msg.textContent = 'Please tick “I agree” to continue.'; return; }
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
        if (error) throw error.code === '23505' ? new Error('That username is taken — try another.') : error;
        this.profile = data; localStorage.removeItem('hush.consent');
        await this.enterApp();
      } catch (err) { msg.textContent = err.message || String(err); }
      finally { save.disabled = false; }
    } },
    h('h2', null, 'Set up your profile'),
    h('p', { class: 'muted' }, 'People can find you by your username or email.'),
    h('button', { type: 'button', class: 'avatar-btn', onclick: () => fileIn.click(), 'aria-label': 'Choose profile photo' }, av, h('span', { class: 'small muted' }, 'Add photo (optional)')), fileIn,
    h('label', { class: 'lbl' }, 'Username', uname), h('label', { class: 'lbl' }, 'Name', dname), h('label', { class: 'lbl' }, 'About', about),
    needConsent ? consentBlock(agree) : null, save, msg)));
  }

  // ---------------------------------------------------------------- SHELL
  renderShell() {
    this.searchIn = h('input', { class: 'search', type: 'search', placeholder: 'Search chats', 'aria-label': 'Search chats', oninput: () => this.renderChatList() });
    this.listEl = h('div', { class: 'chat-list', role: 'list' });
    this.offlineEl = h('div', { class: 'offline-bar', hidden: true }, icon('wifiOff', 16), ' Offline — messages will send when you reconnect');
    this.meAv = h('button', { class: 'me-btn', type: 'button', 'aria-label': 'Settings', onclick: () => this.openSettings() }, avatar(this.myName(), this.avatarUrl(this.profile), 38));
    const listPane = h('aside', { class: 'pane-list glass' },
      h('header', { class: 'list-head' }, this.meAv, h('h1', { class: 'wordmark' }, CONFIG.APP_NAME), h('div', { class: 'grow' }),
        iconBtn(document.documentElement.dataset.theme === 'light' ? 'moon' : 'sun', 'Toggle theme', (e) => {
          const t = applyTheme(document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark'); localStorage.setItem(THEME_KEY, t);
          e.currentTarget.replaceChildren(icon(t === 'light' ? 'moon' : 'sun')); haptic();
        }),
        iconBtn('settings', 'Settings', () => this.openSettings())),
      h('div', { class: 'search-wrap' }, icon('search', 18), this.searchIn),
      this.offlineEl, this.listEl,
      h('button', { class: 'fab', type: 'button', 'aria-label': 'New chat', onclick: () => this.newChat() }, icon('plus', 26)));
    this.chatPane = h('main', { class: 'pane-chat' }, this.emptyState());
    this.shell = h('div', { class: 'shell' }, listPane, this.chatPane);
    root.replaceChildren(this.shell);
    if (!this.onPop) {
      this.onPop = () => { if (this.view && !history.state?.chat) this.closeChat(true); };
      addEventListener('popstate', this.onPop);
    }
  }

  emptyState() {
    return h('div', { class: 'empty' }, h('div', { class: 'empty-orb' }, icon('chat', 46)),
      h('h2', null, 'Say hello'), h('p', { class: 'muted' }, 'Pick a chat, or start a new one with the + button.'),
      h('p', { class: 'small muted' }, icon('lock', 13), ' Your messages are end-to-end encrypted'));
  }

  setOffline(off) { if (this.offlineEl) this.offlineEl.hidden = !off; document.body.classList.toggle('is-offline', !!off); }

  async loadChats() {
    const { data, error } = await this.sb.rpc('my_chats');
    if (error) { console.warn(error); if (!this.chats.size) this.listEl?.replaceChildren(h('p', { class: 'muted pad' }, 'Could not load chats.')); return; }
    const peers = data.filter((c) => c.peer_id && !this.profiles.has(c.peer_id)).map((c) => c.peer_id);
    if (peers.length) {
      const { data: ps } = await this.sb.from('profiles').select('id,username,display_name,about,avatar_path,current_key_id,last_seen').in('id', peers);
      for (const p of ps || []) this.profiles.set(p.id, p);
    }
    const senders = data.map((c) => c.last_msg?.sender_id).filter((u) => u && !this.profiles.has(u));
    if (senders.length) { const { data: ps } = await this.sb.from('profiles').select('id,username,display_name,avatar_path,current_key_id').in('id', [...new Set(senders)]); for (const p of ps || []) this.profiles.set(p.id, p); }
    await this.prefetchKeys(data.map((c) => c.last_msg?.sender_kid));
    const next = new Map();
    for (const c of data) {
      const prev = this.chats.get(c.chat_id);
      const chat = { id: c.chat_id, is_group: c.is_group, title: c.title, last_message_at: c.last_message_at, unread: c.unread, peer_id: c.peer_id, member_count: c.member_count, last: c.last_msg, el: prev?.el };
      if (c.last_msg) { const d = await this.decrypt(c.last_msg); chat.lastPayload = d.payload; chat.lastErr = d.err; }
      if (this.view?.chat.id === chat.id) { chat.unread = 0; Object.assign(this.view.chat, { member_count: chat.member_count, title: chat.title }); }
      next.set(chat.id, chat);
    }
    this.chats = next;
    this.renderChatList();
    this.updateTitle();
  }

  bumpChat(chatId, row, payload, err) {
    const c = this.chats.get(chatId); if (!c) return;
    c.last = row; c.lastPayload = payload; c.lastErr = err; c.last_message_at = row.created_at;
    this.renderChatList();
    this.updateTitle();
  }

  updateTitle() {
    const n = [...this.chats.values()].reduce((s, c) => s + (c.unread || 0), 0) + this.officialUnread();
    document.title = n ? `(${n}) ${CONFIG.APP_NAME}` : CONFIG.APP_NAME;
    navigator.setAppBadge?.(n).catch?.(() => {});
  }

  renderChatList() {
    if (!this.listEl) return;
    const q = (this.searchIn?.value || '').trim().toLowerCase();
    const list = [...this.chats.values()].sort((a, b) => new Date(b.last_message_at) - new Date(a.last_message_at))
      .filter((c) => !q || this.chatName(c).toLowerCase().includes(q) || (this.profiles.get(c.peer_id)?.username || '').includes(q));
    const offMatch = this.announcements.length && (!q || officialName().toLowerCase().includes(q));
    const banner = this.bannerNode();
    if (!list.length && !offMatch) {
      this.listEl.replaceChildren(...(banner ? [banner] : []), h('div', { class: 'list-empty' }, q ? h('p', { class: 'muted' }, 'No chats match.') : [
        h('div', { class: 'empty-orb small' }, icon('users', 30)), h('p', null, 'No chats yet'),
        h('button', { class: 'btn primary', onclick: () => this.newChat() }, icon('plus', 18), ' Start a chat')]));
      return;
    }
    const nodes = list.map((c) => this.chatItem(c));
    if (offMatch) {
      const last = this.announcements[0];
      const i = nodes.findIndex((_, k) => new Date(list[k].last_message_at) < new Date(last.created_at));
      nodes.splice(i < 0 ? nodes.length : i, 0, this.officialItem());
    }
    if (banner) nodes.unshift(banner);
    this.listEl.replaceChildren(...nodes);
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

  chatItem(c) {
    const name = this.chatName(c);
    const last = c.last;
    let preview = 'No messages yet';
    if (last) {
      if (last.deleted_at) preview = '🚫 This message was deleted';
      else if (c.lastErr) preview = '🔒 Encrypted message';
      else preview = (c.lastPayload?.t || mediaLabel(last.kind));
      if (c.is_group && last.sender_id) preview = `${last.sender_id === this.me.id ? 'You' : this.nameOf(last.sender_id).split(' ')[0]}: ${preview}`;
    }
    const mineLast = last && last.sender_id === this.me.id && !last.deleted_at;
    const el = h('button', { class: 'chat-item' + (this.view?.chat.id === c.id ? ' active' : '') + (c.unread ? ' has-unread' : ''), type: 'button', role: 'listitem', onclick: () => this.openChat(c.id) },
      c.is_group ? h('div', { class: 'avatar group-av' }, icon('users', 22)) : avatar(name, this.avatarUrl(this.profiles.get(c.peer_id)), 50),
      h('div', { class: 'ci-body' },
        h('div', { class: 'ci-top' }, h('span', { class: 'ci-name' }, name), h('time', { class: 'ci-time' }, last ? fmtListTime(last.created_at) : '')),
        h('div', { class: 'ci-bottom' },
          mineLast ? icon('check', 14, 'ci-tick') : null,
          h('span', { class: 'ci-preview' }, preview),
          c.unread ? h('span', { class: 'badge-count', 'aria-label': c.unread + ' unread' }, c.unread > 99 ? '99+' : c.unread) : null)));
    c.el = el;
    return el;
  }

  async openChat(chatId, push = true) {
    if (chatId === OFFICIAL_ID) return this.openOfficial(push);
    const c = this.chats.get(chatId); if (!c) return;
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
    const q = h('input', { class: 'field', type: 'search', placeholder: 'Username or exact email', 'aria-label': 'Find people', autocapitalize: 'off' });
    const results = h('div', { class: 'list' });
    const run = debounce(async () => {
      const v = q.value.trim();
      if (v.length < 3) { results.replaceChildren(h('p', { class: 'muted small pad' }, 'Type at least 3 letters of a username, or a full email address.')); return; }
      const { data, error } = await this.sb.rpc('find_users', { q: v });
      if (error) return results.replaceChildren(h('p', { class: 'muted pad' }, error.message));
      results.replaceChildren(...(data.length ? data.map((u) => h('button', { class: 'list-item', type: 'button', onclick: async () => {
        const { data: cid, error: e2 } = await this.sb.rpc('start_direct_chat', { other: u.id });
        if (e2) return toast(e2.message);
        this.profiles.set(u.id, { ...this.profiles.get(u.id), ...u });
        s.close(); await this.loadChats(); this.openChat(cid);
      } }, avatar(u.display_name || u.username, this.avatarUrl(u), 42), h('div', { class: 'grow' }, h('b', null, u.display_name || u.username), h('small', { class: 'muted block' }, '@' + u.username + (u.about ? ' · ' + u.about : ''))))) : [h('p', { class: 'muted pad' }, 'Nobody found. Ask them to join and set a username.')]));
    }, 300);
    q.addEventListener('input', run);
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, 'New chat'), q,
      h('button', { class: 'list-item accent', type: 'button', onclick: () => { s.close(); this.newGroup(); } }, h('div', { class: 'avatar group-av' }, icon('users', 22)), h('div', { class: 'grow' }, h('b', null, 'New group'), h('small', { class: 'muted block' }, 'With people you already chat with'))),
      results));
    run();
  }

  newGroup() {
    const contacts = [...this.chats.values()].filter((c) => !c.is_group && c.peer_id).map((c) => c.peer_id);
    const picked = new Set();
    const title = h('input', { class: 'field', placeholder: 'Group name', maxlength: 60, 'aria-label': 'Group name' });
    const go = h('button', { class: 'btn primary', onclick: async () => {
      if (!title.value.trim()) return toast('Give the group a name');
      if (!picked.size) return toast('Pick at least one person');
      const { data: cid, error } = await this.sb.rpc('create_group', { p_title: title.value.trim(), p_members: [...picked] });
      if (error) return toast(error.message);
      s.close(); await this.loadChats(); this.openChat(cid);
    } }, 'Create group');
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, 'New group'), title,
      contacts.length ? h('div', { class: 'list pick' }, contacts.map((uid) => {
        const cb = h('input', { type: 'checkbox', 'aria-label': this.nameOf(uid), onchange: () => cb.checked ? picked.add(uid) : picked.delete(uid) });
        return h('label', { class: 'list-item' }, avatar(this.nameOf(uid), this.avatarUrl(this.profiles.get(uid)), 38), h('div', { class: 'grow' }, this.nameOf(uid)), cb);
      })) : h('p', { class: 'muted' }, 'Start a 1:1 chat first — groups can include people you already chat with.'),
      h('div', { class: 'row-end' }, go)));
  }

  // ---------------------------------------------------------------- SETTINGS
  async openSettings() {
    const p = this.profile;
    const used = await S.mediaUsage().catch(() => 0);
    const fp = await E2E.keyFingerprint(this.myJwk);
    const notifBtn = pushConfigured ? this.pushSettingItem() : ('Notification' in window) ? h('button', { class: 'set-item', type: 'button', onclick: async () => {
      const r = await Notification.requestPermission(); toast(r === 'granted' ? 'Notifications on (while the app is open)' : 'Notifications blocked in browser settings');
    } }, icon('info', 20), h('span', null, 'Notifications'), h('small', null, Notification.permission === 'granted' ? 'On' : 'Off')) : null;
    const adminLink = this.isAdmin ? h('a', { class: 'set-item', href: 'admin.html' }, icon('shield', 20), h('span', null, 'Admin panel'), h('small', null, 'Admins only')) : null;
    const s = sheet(h('div', { class: 'settings' },
      h('div', { class: 'set-profile' }, avatar(this.myName(), this.avatarUrl(p), 72),
        h('div', null, h('h3', null, p.display_name || p.username), h('p', { class: 'muted' }, '@' + p.username), h('p', { class: 'small' }, p.about || ''))),
      h('button', { class: 'set-item', type: 'button', onclick: () => { s.close(); this.renderProfileEdit(); } }, icon('user', 20), h('span', null, 'Edit profile')),
      h('button', { class: 'set-item', type: 'button', onclick: () => { s.close(); this.showStarred(); } }, icon('star', 20), h('span', null, 'Starred messages')),
      notifBtn,
      adminLink,
      h('div', { class: 'set-item static' }, icon('shield', 20), h('span', null, 'This device’s key'), h('small', { class: 'mono' }, fp)),
      h('button', { class: 'set-item', type: 'button', onclick: async () => { await S.mediaClear(); toast('Local media cache cleared'); s.close(); } }, icon('image', 20), h('span', null, 'Clear media cache'), h('small', null, fmtSize(used))),
      h('h4', { class: 'set-h' }, 'Your data · તમારો ડેટા'),
      h('button', { class: 'set-item', type: 'button', onclick: () => this.exportData() }, icon('download', 20), h('span', null, 'Download my data')),
      h('a', { class: 'set-item', href: 'privacy.html', target: '_blank', rel: 'noopener' }, icon('lock', 20), h('span', null, 'Privacy policy & grievance')),
      h('button', { class: 'set-item danger', type: 'button', onclick: () => { s.close(); this.deleteAccount(); } }, icon('trash', 20), h('span', null, 'Delete my account and all data')),
      h('button', { class: 'set-item', type: 'button', onclick: () => { s.close(); this.signOut(); } }, icon('logout', 20), h('span', null, 'Sign out')),
      h('p', { class: 'small muted center' }, `${CONFIG.APP_NAME} · no ads, no trackers · Grievance: ${CONFIG.GRIEVANCE_EMAIL}`)));
  }

  pushSettingItem() {
    const label = { on: 'On', off: 'Off', blocked: 'Blocked in browser', unsupported: 'Not supported here' };
    const st = h('small', null, label[pushState()] || 'Off');
    const sw = h('span', { class: 'switch' + (pushState() === 'on' ? ' on' : ''), role: 'switch', 'aria-checked': String(pushState() === 'on') });
    const item = h('button', { class: 'set-item push-item', type: 'button', onclick: async () => {
      item.disabled = true;
      try {
        if (pushState() === 'on') { await disablePush(this.sb); toast('Push notifications off for this device'); }
        else { await enablePush(this.sb); toast('Push notifications on — you will be notified even when Vayro is closed'); }
      } catch (e) { toast(e.message || String(e), 4500); }
      finally {
        item.disabled = false; st.textContent = label[pushState()] || 'Off';
        sw.classList.toggle('on', pushState() === 'on'); sw.setAttribute('aria-checked', String(pushState() === 'on'));
      }
    } }, icon('info', 20), h('span', null, 'Push notifications', h('small', { class: 'block muted' }, 'Shows who wrote, never the message')), st, sw);
    if (!pushAvailable()) item.disabled = pushState() === 'unsupported';
    return item;
  }

  renderProfileEdit() {
    const was = this.profile;
    this.view?.destroy(); this.view = null;
    this.renderProfileSetup();
    const back = h('button', { class: 'btn ghost wide', type: 'button', onclick: () => { this.profile = was; this.renderShell(); this.loadChats(); } }, 'Cancel');
    root.querySelector('form')?.append(back);
    root.querySelector('h2').textContent = 'Edit profile';
    this.enterApp = this.enterAppAfterEdit;
  }
  async enterAppAfterEdit() {
    delete this.enterApp; // restore prototype method
    this.profiles.set(this.me.id, this.profile);
    this.renderShell(); await this.loadChats(); toast('Profile saved');
  }

  async showStarred(chatId) {
    const all = (await S.flagsAll()).filter((f) => f.star && (!chatId || f.chatId === chatId)).sort((a, b) => (b.at || '').localeCompare(a.at || ''));
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, 'Starred messages'),
      all.length ? h('div', { class: 'list' }, all.map((f) => h('button', { class: 'list-item', type: 'button', onclick: () => { s.close(); this.openChat(f.chatId); } },
        icon('star', 18, 'star-ic'), h('div', { class: 'grow' }, h('b', null, this.nameOf(f.sender)), h('small', { class: 'muted block' }, f.snippet)), h('small', { class: 'muted' }, fmtListTime(f.at))))) :
        h('p', { class: 'muted' }, 'Long-press any message and tap Star to keep it here. Stars stay on this device only.')));
  }

  async exportData() {
    toast('Preparing your data…');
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
    } catch (e) { toast('Export failed: ' + (e.message || e)); }
  }

  async deleteAccount() {
    const ok = await confirmDialog({ title: 'Delete account and all data?',
      text: 'This permanently deletes your profile, your keys, every message you sent, your reactions and all files you uploaded. It cannot be undone. Type DELETE to confirm. · આ પાછું લાવી શકાશે નહીં.',
      ok: 'Delete forever', danger: true, input: { placeholder: 'DELETE', match: 'DELETE', label: 'Type DELETE' } });
    if (!ok) return;
    toast('Deleting…', 8000);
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
      root.replaceChildren(h('main', { class: 'auth' }, h('div', { class: 'auth-card glass center' }, h('h2', null, 'Your account was deleted'), h('p', { class: 'muted' }, 'All your data has been removed. Thank you for using ' + CONFIG.APP_NAME + '.'), h('button', { class: 'btn primary', onclick: () => location.reload() }, 'Done'))));
    } catch (e) { toast('Delete failed: ' + (e.message || e), 6000); }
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
    const sh = sheet(h('div', { class: 'dialog' }, h('h3', null, 'Sign out?'),
      h('p', { class: 'muted' }, 'Keep: your encryption key stays on this device so your chats are readable when you sign back in. Wipe: removes the key and cached media — use this on a shared device (old messages will no longer be readable anywhere except a device that still has its key).'),
      h('div', { class: 'row-end wrap' },
        h('button', { class: 'btn ghost', onclick: () => sh.close() }, 'Cancel'),
        h('button', { class: 'btn danger', onclick: () => go(true) }, 'Sign out & wipe'),
        h('button', { class: 'btn primary', onclick: () => go(false) }, 'Sign out'))));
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
  navigator.serviceWorker.register('sw.js').catch((e) => console.warn('SW', e));
  navigator.serviceWorker.addEventListener?.('message', (e) => {
    const app = window.hushApp; if (!app?.me) return;
    if (e.data?.openChat) app.openChat(e.data.openChat);
    if (e.data?.pushRefresh) refreshPush(app.sb);
  });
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
