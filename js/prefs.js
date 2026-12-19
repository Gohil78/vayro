// Per-user chat settings (pin, mute, archive, hide, mark unread, clear,
// delete), blocked contacts and the hidden-chats lock. Synced through the
// Supabase tables from supabase/migrations/2026-12-19-features.sql and cached
// on the device, so the app keeps working (device-only) until that SQL runs.
import { kvSet } from './store.js';
import { toB64, fromB64 } from './crypto.js';
import { nativeNotifyPrefs } from './native.js';

const FIELDS = ['pinned_at', 'muted_until', 'archived', 'hidden', 'marked_unread', 'cleared_at', 'deleted_at'];
const missing = (e) => e && (/does not exist|schema cache|PGRST20[45]|42P01/i.test(`${e.code} ${e.message}`));

export class Prefs {
  constructor(app) {
    this.app = app;
    this.map = new Map();        // chatId → prefs
    this.blocked = new Set();    // user ids I blocked
    this.lock = null;            // hidden chats lock {kind,salt,iter,hash}
    this.server = true;          // false until the migration is applied
    this.unlocked = false;       // hidden chats opened in this session
  }
  get sb() { return this.app.sb; }
  get key() { return 'hush.prefs.' + this.app.me.id; }

  loadLocal() {
    try {
      const j = JSON.parse(localStorage.getItem(this.key) || '{}');
      this.map = new Map(Object.entries(j.chats || {}));
      this.blocked = new Set(j.blocked || []);
      this.lock = j.lock || null;
    } catch {}
  }
  saveLocal() {
    try { localStorage.setItem(this.key, JSON.stringify({ chats: Object.fromEntries(this.map), blocked: [...this.blocked], lock: this.lock })); } catch {}
    this.syncNotify();
  }

  async load() {
    this.loadLocal();
    const [p, b, l] = await Promise.all([
      this.sb.from('chat_prefs').select('*'),
      this.sb.from('blocks').select('blocked'),
      this.sb.from('profile_private').select('hidden_lock').maybeSingle(),
    ]);
    if (p.error) { if (missing(p.error)) this.server = false; console.warn('chat_prefs', p.error.message); }
    else {
      const next = new Map();
      for (const r of p.data) next.set(r.chat_id, Object.fromEntries(FIELDS.map((f) => [f, r[f]])));
      // keep device-only prefs made before the migration ran
      for (const [id, v] of this.map) if (!next.has(id) && v._local) { next.set(id, v); this.push(id, v); }
      this.map = next;
    }
    if (!b.error) this.blocked = new Set(b.data.map((r) => r.blocked));
    if (!l.error && l.data?.hidden_lock) this.lock = l.data.hidden_lock;
    else if (!l.error && !l.data && this.lock && this.server) this.saveLock(this.lock);
    this.saveLocal();
  }

  /** Realtime row from another device. */
  apply(row, deleted) {
    if (deleted) this.map.delete(row.chat_id);
    else this.map.set(row.chat_id, Object.fromEntries(FIELDS.map((f) => [f, row[f]])));
    this.saveLocal();
  }

  get(chatId) { return this.map.get(chatId) || {}; }

  async set(chatId, patch) {
    const next = { ...this.get(chatId), ...patch };
    this.map.set(chatId, next);
    this.saveLocal();
    await this.push(chatId, next);
    return next;
  }
  async push(chatId, v) {
    if (!this.server) { v._local = true; return; }
    const row = { user_id: this.app.me.id, chat_id: chatId, updated_at: new Date().toISOString() };
    for (const f of FIELDS) row[f] = v[f] ?? (f === 'archived' || f === 'hidden' || f === 'marked_unread' ? false : null);
    const { error } = await this.sb.from('chat_prefs').upsert(row);
    if (error) { console.warn('chat_prefs save', error.message); if (missing(error)) { this.server = false; v._local = true; } }
  }

  isMuted(chatId) { const m = this.get(chatId).muted_until; return !!m && new Date(m) > new Date(); }
  isHidden(chatId) { return !!this.get(chatId).hidden; }
  isArchived(chatId) { return !!this.get(chatId).archived; }
  /** A deleted chat comes back when a newer message arrives (like WhatsApp). */
  isDeleted(chat) { const d = this.get(chat.id).deleted_at; return !!d && (!chat.last_message_at || new Date(chat.last_message_at) <= new Date(d)); }
  clearedAt(chatId) { return this.get(chatId).cleared_at || null; }

  // ---- blocks
  isBlocked(uid) { return this.blocked.has(uid); }
  async block(uid, on) {
    if (on) this.blocked.add(uid); else this.blocked.delete(uid);
    this.saveLocal();
    if (!this.server) return { local: true };
    const t = this.sb.from('blocks');
    const { error } = on ? await t.upsert({ blocker: this.app.me.id, blocked: uid }) : await t.delete().eq('blocker', this.app.me.id).eq('blocked', uid);
    if (error) console.warn('block', error.message);
    return { error };
  }

  // ---- hidden chats lock (PBKDF2-SHA256, 210k iterations, random 16-byte salt)
  async hash(secret, salt, iter) {
    const base = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), 'PBKDF2', false, ['deriveBits']);
    const bits = await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations: iter }, base, 256);
    return toB64(bits);
  }
  async setSecret(secret, kind) {
    const salt = crypto.getRandomValues(new Uint8Array(16));
    const iter = 210000;
    const lock = { v: 1, kind, salt: toB64(salt), iter, hash: await this.hash(secret, salt, iter) };
    this.lock = lock; this.saveLocal();
    await this.saveLock(lock);
  }
  async saveLock(lock) {
    if (!this.server) return;
    const { error } = await this.sb.from('profile_private').upsert({ user_id: this.app.me.id, hidden_lock: lock, updated_at: new Date().toISOString() });
    if (error) console.warn('hidden lock save', error.message);
  }
  async check(secret) {
    if (!this.lock) return false;
    const h = await this.hash(secret, fromB64(this.lock.salt), this.lock.iter);
    return h === this.lock.hash;
  }

  /** Muted / hidden chat ids for the service worker and the Android push service. */
  syncNotify() {
    const now = new Date();
    const muted = [], hidden = [];
    for (const [id, v] of this.map) {
      if (v.muted_until && new Date(v.muted_until) > now) muted.push(id);
      if (v.hidden) hidden.push(id);
    }
    kvSet('notifyPrefs', { muted, hidden, at: Date.now() }).catch(() => {});
    nativeNotifyPrefs(muted, hidden);
  }
}
