// Status (Updates tab), like WhatsApp: text (with a background colour), photo
// or video posts that last 24 hours, seen by the poster's contacts (people
// with a one-to-one chat with them). Port of app_flutter/lib/data/status_store.dart
// and app_flutter/lib/ui/status_screens.dart: same tables, same format, so a
// status posted in the app opens on the website and the other way round.
//
// Server: supabase/migrations/2026-12-22-groups-status.sql (tables `statuses`,
// `status_views`, private bucket `status`, files at status/<uid>/<id>.bin).
// End-to-end encrypted with the message scheme: the payload
//   {t: text, bg: '#rrggbb'}                       (text)
//   {t: caption, m: {k, iv, mime, w, h, th, size}}  (photo / video)
// is encrypted with E2E.encryptMessage(chatId 'status:<owner>', msgId = status id),
// the content key wrapped for every contact's current device key + my own.
// Until the SQL is run the section shows a short note and nothing else.
import { t } from './i18n.js';
import { h, icon, iconBtn, toast, haptic, sheet, confirmDialog, fmtListTime, fmtDay, fmtTime, avatar, uuid, debounce } from './util.js';
import * as E2E from './crypto.js';
import * as S from './store.js';
import { uploadEncrypted, compressImage, videoInfo, kindOf } from './media.js';
import { cacheGet, cachePut, strip } from './offline.js';

/** Background colours for text statuses (same list as the app). */
export const STATUS_COLORS = ['#128C7E', '#25D366', '#34B7F1', '#7E57C2', '#EC407A', '#FF7043', '#5C6BC0', '#26A69A', '#8D6E63', '#455A64'];
const MAX_STATUS_BYTES = 50 * 1024 * 1024;
const SHOW_MS = 6000;
const SERVER_MSG = 'Status needs a server update (the owner runs the Supabase SQL).';

function isMissing(e) {
  const s = `${e?.code || ''} ${e?.message || e || ''}`.toLowerCase();
  return s.includes('42p01') || s.includes('pgrst205') || s.includes('pgrst202') || s.includes('bucket not found') ||
    ((s.includes('statuses') || s.includes('status_views')) && (s.includes('does not exist') || s.includes('could not find')));
}

class StatusItem {
  constructor(row) { this.row = row; this.payload = null; this.err = null; this.seen = false; this.views = new Map(); }
  get id() { return this.row.id; }
  get userId() { return this.row.user_id; }
  get kind() { return this.row.kind || 'text'; }
  get createdAt() { return this.row.created_at; }
  get text() { return this.payload?.t || ''; }
  get bg() { return this.payload?.bg || STATUS_COLORS[0]; }
  get media() { return this.payload?.m || null; }
  /** Row shape the message decryptor understands. */
  get cryptoRow() { return { ...this.row, chat_id: 'status:' + this.row.user_id }; }
}

export class StatusStore {
  constructor(app) {
    this.app = app;
    this.available = true;   // false until the server has the statuses table
    this.loaded = false;
    this.loading = false;
    this.mine = [];
    this.others = new Map(); // uid → [StatusItem] (oldest first)
    this.loadedAt = 0;
    this.listeners = new Set();
    this.reload = debounce(() => this.load(true), 400);
    this.uploads = [];       // photo / video statuses uploading in the background
  }

  // ---------------------------------------------------------------- background uploads
  /** Posts a picked photo / video in the background and returns at once;
   *  My status shows a progress ring + percent, a failure stays for Retry. */
  postInBackground(file, caption = '') {
    const u = { id: uuid(), kind: kindOf(file), file, caption, progress: 0, state: 'running', error: null };
    this.uploads.push(u);
    this.changed();
    this.runUpload(u);
    return u;
  }

  async runUpload(u) {
    const prog = (p) => { u.progress = p; this.paintUploads(); };
    let err;
    try {
      if (u.file.size > MAX_STATUS_BYTES) err = t('Status files can be up to 50 MB');
      else if (u.kind === 'image') {
        const c = await compressImage(u.file);
        err = await this.postMedia('image', c.blob, { mime: c.blob.type || u.file.type || 'image/jpeg', ...(c.w ? { w: c.w } : {}), ...(c.h ? { h: c.h } : {}), ...(c.th ? { th: c.th } : {}) }, u.caption, prog);
      } else {
        const v = await videoInfo(u.file);
        err = await this.postMedia('video', u.file, { mime: u.file.type || 'video/mp4', ...(v.w ? { w: v.w } : {}), ...(v.h ? { h: v.h } : {}), ...(v.th ? { th: v.th } : {}), ...(v.dur ? { dur: v.dur } : {}) }, u.caption, prog);
      }
    } catch (e) { err = String(e.message || e); }
    if (!this.uploads.includes(u)) return; // discarded meanwhile
    if (err) { u.state = 'failed'; u.error = err; } else this.uploads = this.uploads.filter((x) => x !== u);
    this.changed();
  }

  uploadSummary() { return uploadSummary(this.uploads); }

  retryUploads() {
    for (const u of this.uploads) if (u.state === 'failed') { u.state = 'running'; u.progress = 0; u.error = null; this.runUpload(u); }
    this.changed();
  }

  discardFailedUploads() { this.uploads = this.uploads.filter((u) => u.state !== 'failed'); this.changed(); }

  /** Progress ticks repaint only the ring and the percent (no list re-render). */
  paintUploads() {
    const s = this.uploadSummary();
    for (const el of document.querySelectorAll('[data-st-up]')) el.style.setProperty('--p', String(s.progress));
    for (const el of document.querySelectorAll('.st-up-pct')) el.textContent = t('Sending… {p}', { p: percentText(s.progress) });
  }

  onChange(fn) { this.listeners.add(fn); return () => this.listeners.delete(fn); }
  changed() { for (const fn of this.listeners) { try { fn(); } catch (e) { console.warn(e); } } this.app.onStatusChange?.(); }

  /** People with statuses: unseen first (newest first), then seen ones. */
  groups() {
    const list = [...this.others.entries()].filter(([, items]) => items.length).map(([uid, items]) => ({
      uid, items, allSeen: items.every((s) => s.seen), latest: items[items.length - 1].createdAt,
      start: Math.max(0, items.findIndex((s) => !s.seen)),
    }));
    list.sort((a, b) => (a.allSeen === b.allSeen ? 0 : a.allSeen ? 1 : -1) || new Date(b.latest) - new Date(a.latest));
    return list;
  }
  unseenPeople() { return this.groups().filter((g) => !g.allSeen).length; }

  /** Statuses saved last time (expired ones dropped): shown at once, and offline. */
  async loadCached() {
    const app = this.app;
    if (!app.me || this.loaded) return;
    const j = await cacheGet(app.me.id, 'statuses');
    if (!j || this.loaded) return;
    const now = Date.now();
    const live = (r) => r?.id && (!r.expires_at || new Date(r.expires_at).getTime() > now);
    const unpack = (x) => { if (!live(x?.r)) return null; const it = new StatusItem(x.r); it.payload = x.p ?? null; it.err = x.e ?? null; it.seen = !!x.s; it.views = new Map(Object.entries(x.v || {})); return it; };
    this.mine = (j.mine || []).map(unpack).filter(Boolean);
    const o = new Map();
    for (const [uid, l] of Object.entries(j.others || {})) { const items = l.map(unpack).filter(Boolean); if (items.length) o.set(uid, items); }
    this.others = o;
    if (j.available === false) this.available = false;
    this.changed();
  }

  save() {
    const app = this.app;
    if (!app.me) return;
    const pack = (s) => ({ r: strip(s.row), p: s.payload, e: s.err, s: s.seen, v: Object.fromEntries(s.views) });
    cachePut(app.me.id, 'statuses', {
      available: this.available,
      mine: this.mine.map(pack),
      others: Object.fromEntries([...this.others.entries()].map(([uid, l]) => [uid, l.map(pack)])),
    });
  }

  /** Back online: rejoin realtime and allow a fresh load. */
  reset() {
    if (this.ch) { try { this.app.sb.removeChannel(this.ch); } catch {} this.app.subs = this.app.subs.filter((c) => c !== this.ch); }
    this.ch = null; this.loading = false; this.loadedAt = 0; this.uploads = [];
  }

  async load(force = false) {
    const app = this.app;
    if (!app.me || !app.priv || this.loading) return;
    if (!force && Date.now() - this.loadedAt < 20e3) return;
    this.loading = true;
    try {
      const { data, error } = await app.sb.from('statuses').select('*').gt('expires_at', new Date().toISOString()).order('created_at', { ascending: true }).limit(500);
      if (error) throw error;
      this.available = true;
      const items = [];
      for (const r of data || []) {
        if (r.user_id !== app.me.id && app.prefs?.isBlocked(r.user_id)) continue;
        const it = new StatusItem(r);
        const d = await app.decrypt(it.cryptoRow);
        it.payload = d.payload || null; it.err = d.err || null;
        items.push(it);
      }
      const ids = items.map((s) => s.id);
      const views = ids.length ? await app.inChunks('status_views', 'status_id', ids) : [];
      const byId = new Map(items.map((s) => [s.id, s]));
      for (const v of views) {
        const s = byId.get(v.status_id); if (!s) continue;
        if (v.viewer === app.me.id) s.seen = true;
        if (s.userId === app.me.id && v.viewer !== app.me.id) s.views.set(v.viewer, v.viewed_at);
      }
      this.mine = items.filter((s) => s.userId === app.me.id);
      const o = new Map();
      for (const s of items) if (s.userId !== app.me.id) { if (!o.has(s.userId)) o.set(s.userId, []); o.get(s.userId).push(s); }
      this.others = o;
      await this.ensureProfiles([...o.keys(), ...this.mine.flatMap((s) => [...s.views.keys()])]);
      this.loaded = true; this.loadedAt = Date.now();
      this.subscribe();
      this.cleanupMine();
      this.save();
    } catch (e) {
      if (isMissing(e)) { this.available = false; this.loaded = true; this.save(); } else { console.warn('status load', e); app.noteError?.(e); }
    } finally {
      this.loading = false;
      this.loadedAt = Date.now();   // also after a failure, so a redraw never re-fires the load in a loop
      this.changed();
    }
  }

  async ensureProfiles(ids) {
    const need = [...new Set(ids)].filter((id) => id && !this.app.profiles.has(id));
    for (let i = 0; i < need.length; i += 100) {
      const { data } = await this.app.sb.from('profiles').select('id,username,display_name,about,avatar_path,current_key_id,last_seen').in('id', need.slice(i, i + 100));
      for (const p of data || []) this.app.profiles.set(p.id, { ...this.app.profiles.get(p.id), ...p });
    }
  }

  subscribe() {
    if (this.ch) return;
    // Own channel: if the tables are missing Realtime refuses it, and nothing else depends on it.
    this.ch = this.app.sb.channel('status:' + this.app.me.id)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'statuses' }, () => this.reload())
      .on('postgres_changes', { event: 'DELETE', schema: 'public', table: 'statuses' }, () => this.reload())
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'status_views' }, () => this.reload())
      .subscribe();
    this.app.subs.push(this.ch);
  }

  /** My own expired statuses: delete the file, then the row. */
  async cleanupMine() {
    try {
      const sb = this.app.sb;
      const { data } = await sb.from('statuses').select('id,media_path').eq('user_id', this.app.me.id).lt('expires_at', new Date().toISOString());
      if (!data?.length) return;
      const paths = data.map((r) => r.media_path).filter(Boolean);
      if (paths.length) await sb.storage.from('status').remove(paths);
      await sb.from('statuses').delete().in('id', data.map((r) => r.id));
    } catch {}
  }

  /** Everyone I have a 1:1 chat with (fresh device keys) + me: the audience of my status. */
  async audience() {
    const app = this.app, me = app.me.id;
    const peers = [...app.chats.values()].filter((c) => !c.is_group && c.peer_id).map((c) => c.peer_id);
    const ids = [...new Set([me, ...peers])].filter((id) => id === me || !app.prefs?.isBlocked(id));
    for (let i = 0; i < ids.length; i += 100) {
      const { data } = await app.sb.from('profiles').select('id,username,display_name,about,avatar_path,current_key_id,last_seen').in('id', ids.slice(i, i + 100));
      for (const p of data || []) app.profiles.set(p.id, { ...app.profiles.get(p.id), ...p });
    }
    await app.prefetchKeys(ids.map((id) => app.profiles.get(id)?.current_key_id));
    return ids.map((uid) => {
      const kid = app.profiles.get(uid)?.current_key_id;
      const k = kid && app.pubs.get(kid);
      return { uid, kid: k ? kid : null, pub: k?.pub };
    });
  }

  /** Returns an error to show, or null. */
  async post(kind, payload, { id = uuid(), mediaPath = null } = {}) {
    const app = this.app;
    try {
      const recipients = app.recipientsFor(await this.audience());
      const e = await E2E.encryptMessage({ chatId: 'status:' + app.me.id, msgId: id, payload, senderPriv: app.priv, senderKid: app.kid, recipients });
      const { data, error } = await app.sb.from('statuses')
        .insert({ id, kind, ciphertext: e.ciphertext, iv: e.iv, keys: e.keys, sender_kid: app.kid, media_path: mediaPath }).select().single();
      if (error) throw error;
      const it = new StatusItem(data); it.payload = payload;
      app.decCache.set(id + '|', { payload });
      this.mine = [...this.mine, it];
      this.changed();
      return null;
    } catch (e) {
      if (isMissing(e)) { this.available = false; this.changed(); return t(SERVER_MSG); }
      return t('Could not post the status: {e}', { e: e.message || e });
    }
  }

  postText(text, bg) { return this.post('text', { t: text.trim(), bg }); }

  /** Photo / video ('image' | 'video'); meta = {mime, w, h, th, dur}. */
  async postMedia(kind, blob, meta, caption = '', onProgress) {
    const app = this.app, id = uuid(), path = `${app.me.id}/${id}.bin`;
    try {
      const enc = await E2E.encryptBlob(blob);
      await uploadEncrypted(app.sb, path, enc.data, onProgress, 'status');
      const err = await this.post(kind, { t: caption, m: { ...meta, k: enc.key, iv: enc.iv, size: blob.size } }, { id, mediaPath: path });
      if (err) { app.sb.storage.from('status').remove([path]).catch(() => {}); return err; }
      S.mediaPut('status-' + id, blob).catch(() => {});
      return null;
    } catch (e) {
      if (isMissing(e)) { this.available = false; this.changed(); return t(SERVER_MSG); }
      return e.network ? t('No connection. Try again.') : String(e.message || e);
    }
  }

  async markSeen(s) {
    if (s.seen || s.userId === this.app.me.id) return;
    s.seen = true;
    this.changed();
    const { error } = await this.app.sb.from('status_views').upsert({ status_id: s.id, viewer: this.app.me.id }, { onConflict: 'status_id,viewer', ignoreDuplicates: true });
    if (error) console.warn('status seen', error.message);
  }

  /** Decrypted photo / video (cached on this device). */
  async fileOf(s) {
    const key = 'status-' + s.id;
    const have = await S.mediaGet(key).catch(() => null);
    if (have) return have;
    const m = s.media;
    if (!m || !s.row.media_path) throw new Error('nomedia');
    const { data, error } = await this.app.sb.storage.from('status').download(s.row.media_path);
    if (error || !data) throw new Error(error?.message || 'download failed');
    const blob = await E2E.decryptBlob(await data.arrayBuffer(), m.k, m.iv, m.mime || (s.kind === 'video' ? 'video/mp4' : 'image/jpeg'));
    S.mediaPut(key, blob).catch(() => {});
    return blob;
  }

  async remove(s) {
    try {
      const sb = this.app.sb;
      if (s.row.media_path) await sb.storage.from('status').remove([s.row.media_path]);
      const { error } = await sb.from('statuses').delete().eq('id', s.id);
      if (error) throw error;
      this.mine = this.mine.filter((x) => x.id !== s.id);
      this.changed();
      return null;
    } catch (e) { return t('Could not delete: {e}', { e: e.message || e }); }
  }
}

// ------------------------------------------------------------------ UI

/** Ring around an avatar: one arc per status, green = not seen, grey = seen. */
/** Overall progress (0..1) of the running uploads and how many failed. */
export function uploadSummary(list) {
  const run = list.filter((u) => u.state === 'running'), failed = list.filter((u) => u.state === 'failed').length;
  const progress = run.length ? run.reduce((a, u) => a + Math.min(1, Math.max(0, u.progress || 0)), 0) / run.length : 0;
  return { progress, running: run.length, failed };
}
export const percentText = (p) => Math.floor(Math.min(1, Math.max(0, p)) * 100) + '%';

/** My photo inside a green progress ring (red with ! when it failed). */
function upRing(child, s, size = 52) {
  const failed = !s.running && s.failed > 0;
  const el = h('span', { class: 'st-ring st-up' + (failed ? ' failed' : ''), dataset: { stUp: '1' }, style: { width: size + 'px', height: size + 'px' } },
    child, failed ? h('span', { class: 'st-plus st-bang' }, '!') : null);
  el.style.setProperty('--p', String(failed ? 1 : s.progress));
  return el;
}

function ring(seen, child, size = 52) {
  const n = seen.length, r = size / 2 - 1.6, c = size / 2;
  const gap = n > 1 ? 0.12 : 0, sweep = (2 * Math.PI - gap * n) / n;
  let paths = '';
  for (let i = 0; i < n; i++) {
    const a0 = -Math.PI / 2 + i * (sweep + gap) + gap / 2, a1 = a0 + sweep;
    const color = seen[i] ? 'var(--st-seen)' : '#25D366';
    if (n === 1) { paths += `<circle cx="${c}" cy="${c}" r="${r}" fill="none" stroke="${color}" stroke-width="2.4"/>`; break; }
    const x0 = c + r * Math.cos(a0), y0 = c + r * Math.sin(a0), x1 = c + r * Math.cos(a1), y1 = c + r * Math.sin(a1);
    paths += `<path d="M${x0.toFixed(2)} ${y0.toFixed(2)} A${r} ${r} 0 ${sweep > Math.PI ? 1 : 0} 1 ${x1.toFixed(2)} ${y1.toFixed(2)}" fill="none" stroke="${color}" stroke-width="2.4" stroke-linecap="round"/>`;
  }
  const wrap = h('span', { class: 'st-ring', style: { width: size + 'px', height: size + 'px' } });
  wrap.innerHTML = `<svg width="${size}" height="${size}" viewBox="0 0 ${size} ${size}" aria-hidden="true">${paths}</svg>`;
  wrap.append(child);
  return wrap;
}

/** Active (not expired) statuses of one contact I can see, or null. */
export function activeStatus(app, uid) {
  const now = Date.now();
  const items = (app.status?.others.get(uid) || []).filter((s) => !s.row.expires_at || new Date(s.row.expires_at).getTime() > now);
  return items.length ? { items, start: Math.max(0, items.findIndex((s) => !s.seen)) } : null;
}

/** A contact's photo with the WhatsApp status ring (green = not seen, grey =
 *  seen) while they have a status; the photo shrinks inside the ring so the
 *  whole thing stays `size` wide. Same as RingAvatar in the app. */
export function ringAvatar(app, uid, name, size = 50) {
  const g = activeStatus(app, uid);
  const av = avatar(name, app.avatarUrl(app.profiles.get(uid)), g ? size - 8 : size);
  return g ? ring(g.items.map((s) => s.seen), av, size) : av;
}

/** Tap on a contact's photo: open their status and return true, else false. */
export function openStatusOf(app, uid) {
  const g = activeStatus(app, uid);
  if (!g) return false;
  openViewer(app, g.items, g.start);
  return true;
}

/** The "Status" part of the Updates tab (also used in the desktop Status sheet). */
export function statusSection(app) {
  const st = app.status;
  if (!st) return h('div');
  if (!st.available) return h('div', { class: 'tab-sec st-sec' }, h('p', { class: 'muted small st-note' }, t('Status will appear here after the next server update.')));
  const me = app.profile || {}, mine = st.mine, groups = st.groups();
  const recent = groups.filter((g) => !g.allSeen), viewed = groups.filter((g) => g.allSeen);
  const myAv = avatar(app.myName(), app.avatarUrl(me), 44);
  const up = st.uploadSummary();
  const failedOnly = !up.running && up.failed > 0;
  const onMine = () => {
    if (failedOnly) {
      const err = st.uploads.find((u) => u.state === 'failed')?.error;
      const s = sheet(h('div', { class: 'dialog' }, h('h3', null, t('Status not sent. Tap to retry.')), err ? h('p', { class: 'muted' }, err) : null,
        h('div', { class: 'row-end' },
          h('button', { class: 'btn ghost', onclick: () => { s.close(); st.discardFailedUploads(); } }, t('Discard')),
          h('button', { class: 'btn primary', onclick: () => { s.close(); st.retryUploads(); } }, t('Retry')))));
      return;
    }
    if (mine.length) openViewer(app, mine, 0); else addStatus(app);
  };
  const mineSub = up.running ? h('small', { class: 'muted block st-up-pct' }, t('Sending… {p}', { p: percentText(up.progress) }))
    : failedOnly ? h('small', { class: 'block st-up-err' }, t('Status not sent. Tap to retry.'))
      : h('small', { class: 'muted block' }, mine.length ? fmtListTime(mine[mine.length - 1].createdAt) : t('Tap to add status update'));
  const row = (g) => h('button', { class: 'st-row', type: 'button', onclick: () => openViewer(app, g.items, g.start) },
    ring(g.items.map((s) => s.seen), avatar(app.nameOf(g.uid), app.avatarUrl(app.profiles.get(g.uid)), 44)),
    h('div', { class: 'grow' }, h('b', null, app.nameOf(g.uid)), h('small', { class: 'muted block' }, fmtListTime(g.latest))));
  return h('div', { class: 'tab-sec st-sec' },
    h('h3', { class: 'sec-h' }, t('Status')),
    h('div', { class: 'st-row st-mine' },
      h('button', { class: 'st-mine-main', type: 'button', onclick: onMine },
        up.running || up.failed ? upRing(myAv, up) : mine.length ? ring(mine.map(() => true), myAv) : h('span', { class: 'st-ring st-add' }, myAv, h('span', { class: 'st-plus' }, icon('plus', 14))),
        h('div', { class: 'grow' }, h('b', null, t('My status')), mineSub)),
      iconBtn('camera', t('Photo or video'), () => addStatus(app, 'media')),
      iconBtn('edit', t('Text'), () => addStatus(app, 'text'))),
    recent.length ? h('h4', { class: 'st-h' }, t('Recent updates')) : null,
    recent.map(row),
    viewed.length ? h('h4', { class: 'st-h' }, t('Viewed updates')) : null,
    viewed.map(row),
    !groups.length && st.loaded ? h('p', { class: 'muted small st-note' }, t('Status updates from your contacts show here for 24 hours.')) : null);
}

/** Desktop: the Updates tab is a phone layout, so Status opens in a sheet. */
export function openStatusSheet(app) {
  const box = h('div', { class: 'st-sheet' });
  const draw = () => box.replaceChildren(statusSection(app));
  const off = app.status.onChange(draw);
  draw();
  sheet(box, { onClose: off });
  app.status.load(true);
}

/** New status: text (with a colour) or a photo / video. */
export function addStatus(app, kind) {
  if (!kind) {
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, t('My status')),
      h('div', { class: 'menu-items big' },
        h('button', { type: 'button', onclick: () => { s.close(); textEditor(app); } }, icon('edit', 18), h('span', null, t('Text'))),
        h('button', { type: 'button', onclick: () => { s.close(); pickMedia(app); } }, icon('image', 18), h('span', null, t('Photo or video'))),
        h('button', { type: 'button', onclick: () => { s.close(); pickMedia(app, 'environment'); } }, icon('camera', 18), h('span', null, t('Camera'))))));
    return;
  }
  if (kind === 'text') textEditor(app); else pickMedia(app);
}

function overlay(cls) {
  const el = h('div', { class: 'st-over ' + cls, role: 'dialog', 'aria-modal': 'true' });
  const onKey = (e) => { if (e.key === 'Escape') close(); };
  const close = () => { document.removeEventListener('keydown', onKey); el.classList.add('closing'); setTimeout(() => el.remove(), 160); el.onclose?.(); };
  document.addEventListener('keydown', onKey);
  document.body.append(el);
  requestAnimationFrame(() => el.classList.add('open'));
  return { el, close };
}

function textEditor(app) {
  let color = 0, busy = false;
  const { el, close } = overlay('st-compose');
  const ta = h('textarea', { class: 'st-text-in', maxlength: 700, rows: 3, placeholder: t('Type a status'), 'aria-label': t('Type a status') });
  const send = h('button', { class: 'st-send', type: 'button', hidden: true, 'aria-label': t('Send') }, icon('send', 24));
  const paint = () => { el.style.background = STATUS_COLORS[color]; };
  const fit = () => { ta.style.height = 'auto'; ta.style.height = Math.min(ta.scrollHeight, innerHeight * 0.6) + 'px'; send.hidden = !ta.value.trim(); };
  ta.addEventListener('input', fit);
  send.onclick = async () => {
    if (busy || !ta.value.trim()) return;
    busy = true; send.replaceChildren(h('span', { class: 'spinner light' }));
    const err = await app.status.postText(ta.value, STATUS_COLORS[color]);
    busy = false; send.replaceChildren(icon('send', 24));
    if (err) toast(err); else { haptic(10); close(); }
  };
  el.append(
    h('div', { class: 'st-top' }, iconBtn('x', t('Close'), close), h('div', { class: 'grow' }),
      iconBtn('palette', t('Colour'), () => { color = (color + 1) % STATUS_COLORS.length; paint(); ta.focus(); })),
    h('div', { class: 'st-center' }, ta), send);
  paint();
  setTimeout(() => ta.focus(), 60);
}

function pickMedia(app, capture) {
  const inp = h('input', { type: 'file', accept: 'image/*,video/*', hidden: true });
  if (capture) inp.setAttribute('capture', capture);
  inp.onchange = () => { const f = inp.files[0]; inp.remove(); if (f) mediaEditor(app, f); };
  document.body.append(inp); inp.click();
}

function mediaEditor(app, file) {
  const kind = kindOf(file);
  if (kind !== 'image' && kind !== 'video') return toast(t('Pick a photo or a video'));
  if (file.size > MAX_STATUS_BYTES) return toast(t('Status files can be up to 50 MB'));
  const { el, close } = overlay('st-compose st-media');
  const url = URL.createObjectURL(file);
  el.onclose = () => setTimeout(() => URL.revokeObjectURL(url), 400);
  const cap = h('input', { class: 'st-cap-in', placeholder: t('Add a caption…'), maxlength: 700, 'aria-label': t('Add a caption…') });
  const send = h('button', { class: 'st-send inline', type: 'button', 'aria-label': t('Send') }, icon('send', 22));
  // Posting runs in the background (ring + percent on My status); chats stay usable.
  send.onclick = () => { app.status.postInBackground(file, cap.value.trim()); haptic(10); close(); };
  cap.addEventListener('keydown', (e) => { if (e.key === 'Enter') { e.preventDefault(); send.click(); } });
  el.append(
    h('div', { class: 'st-top' }, iconBtn('x', t('Close'), close)),
    h('div', { class: 'st-center' }, kind === 'image' ? h('img', { src: url, alt: '' }) : h('video', { src: url, controls: true, playsinline: true })),
    h('div', { class: 'st-cap' }, cap, send));
}

/** Full-screen viewer: bars at the top, 6 s per photo / text (videos run to
 *  their end), tap right = next, tap left = previous, hold = pause.
 *  Own statuses: Seen by + Delete. */
export function openViewer(app, items, start = 0) {
  if (!items?.length) return;
  items = [...items];
  let i = Math.max(0, Math.min(items.length - 1, start));
  let elapsed = 0, last = 0, raf = 0, paused = false, dur = SHOW_MS, video = null, token = 0, objUrl = null;
  const { el, close: closeOv } = overlay('st-viewer');
  const bars = h('div', { class: 'st-bars' });
  const head = h('div', { class: 'st-vhead' });
  const stage = h('div', { class: 'st-stage' });
  const foot = h('div', { class: 'st-foot' });
  el.append(stage, bars, head, foot);
  el.onclose = () => { token++; cancelAnimationFrame(raf); if (video) video.pause(); if (objUrl) { const u = objUrl; objUrl = null; setTimeout(() => URL.revokeObjectURL(u), 400); } };
  const close = closeOv;
  bars.replaceChildren(...items.map(() => h('span', null, h('i'))));
  const drawBars = () => {
    const k = video && video.duration ? video.currentTime / video.duration : elapsed / dur;
    [...bars.children].forEach((b, n) => { b.firstChild.style.width = (n < i ? 100 : n === i ? Math.min(100, k * 100) : 0) + '%'; });
  };
  const tick = (now) => {
    if (!paused && !video) { elapsed += now - last; if (elapsed >= dur) { next(); return; } }
    last = now; drawBars();
    raf = requestAnimationFrame(tick);
  };
  const run = () => { cancelAnimationFrame(raf); last = performance.now(); raf = requestAnimationFrame(tick); };
  const next = () => { if (i < items.length - 1) { i++; show(); } else close(); };
  const prev = () => { if (i > 0) { i--; show(); } else { elapsed = 0; if (video) video.currentTime = 0; } };
  const pause = (p) => { paused = p; if (video) p ? video.pause() : video.play().catch(() => {}); };

  const show = async () => {
    const my = ++token;
    const s = items[i], mine = s.userId === app.me.id;
    elapsed = 0; dur = SHOW_MS; paused = false;
    if (video) { video.pause(); video = null; }
    if (objUrl) { URL.revokeObjectURL(objUrl); objUrl = null; }
    app.status.markSeen(s);
    el.style.background = s.kind === 'text' && !s.err ? s.bg : '#000';
    head.replaceChildren(...[
      iconBtn('back', t('Back'), close, 'st-ic'),
      avatar(app.nameOf(s.userId), app.avatarUrl(app.profiles.get(s.userId)), 36),
      h('div', { class: 'grow' }, h('b', null, mine ? t('My status') : app.nameOf(s.userId)), h('small', { class: 'block' }, fmtListTime(s.createdAt))),
      mine ? iconBtn('trash', t('Delete'), () => del(s), 'st-ic') : null].filter(Boolean));
    // (replaceChildren would print a null as the text "null")
    foot.replaceChildren(...[
      s.kind !== 'text' && s.text ? h('div', { class: 'st-caption' }, s.text) : null,
      mine ? h('button', { class: 'st-seen', type: 'button', onclick: () => seenBy(s) }, icon('eye', 18), ' ', t('Seen by {n}', { n: s.views.size })) : null].filter(Boolean));
    if (s.err) {
      stage.replaceChildren(h('div', { class: 'st-msg' }, icon('lock', 44), h('p', null, t('This status can’t be opened on this device.'))));
    } else if (s.kind === 'text') {
      stage.replaceChildren(h('div', { class: 'st-big-text' }, s.text));
    } else {
      paused = true;
      stage.replaceChildren(h('div', { class: 'st-msg' }, s.media?.th ? h('img', { class: 'st-th', src: s.media.th, alt: '' }) : null, h('span', { class: 'spinner light' })));
      try {
        const blob = await app.status.fileOf(s);
        if (my !== token) return;
        objUrl = URL.createObjectURL(blob);
        if (s.kind === 'video') {
          video = h('video', { src: objUrl, autoplay: true, playsinline: true });
          video.onended = () => { if (my === token) next(); };
          video.onerror = () => { if (my === token) { video = null; paused = false; } };
          stage.replaceChildren(video);
          video.play().catch(() => { video.muted = true; video.play().catch(() => {}); });
        } else stage.replaceChildren(h('img', { src: objUrl, alt: '' }));
        paused = false;
      } catch {
        if (my !== token) return;
        stage.replaceChildren(h('div', { class: 'st-msg' }, h('p', null, t('This status is no longer available'))));
        paused = false;
      }
    }
    drawBars(); run();
  };

  const seenBy = async (s) => {
    pause(true);
    const views = [...s.views.entries()].sort((a, b) => new Date(b[1]) - new Date(a[1]));
    await app.status.ensureProfiles(views.map((v) => v[0]));
    sheet(h('div', { class: 'dialog' }, h('h3', null, t('Viewed by {n}', { n: views.length })),
      views.length ? h('div', { class: 'list' }, views.map(([uid, at]) => h('div', { class: 'list-item' },
        avatar(app.nameOf(uid), app.avatarUrl(app.profiles.get(uid)), 40),
        h('div', { class: 'grow' }, h('b', null, app.nameOf(uid)), h('small', { class: 'muted block' }, fmtDay(at) + ', ' + fmtTime(at)))))) :
        h('p', { class: 'muted' }, t('No views yet'))), { onClose: () => pause(false) });
  };
  const del = async (s) => {
    pause(true);
    const ok = await confirmDialog({ title: t('Delete this status update?'), text: t('It will be deleted for everyone who received it.'), ok: t('Delete'), danger: true });
    if (!ok) return pause(false);
    const err = await app.status.remove(s);
    if (err) toast(err);
    close();
  };

  // tap left third = previous, elsewhere = next; hold = pause; swipe down = close
  let down = null;
  el.addEventListener('pointerdown', (e) => {
    if (e.target.closest('button, .st-foot, a')) return;
    down = { x: e.clientX, y: e.clientY, at: Date.now() };
    pause(true);
  });
  el.addEventListener('pointerup', (e) => {
    if (!down) return;
    const d = down; down = null;
    if (e.clientY - d.y > 80) return close();
    pause(false);
    const dx = e.clientX - d.x;
    if (Math.abs(dx) > 60 && Math.abs(dx) > Math.abs(e.clientY - d.y)) return dx < 0 ? next() : prev(); // swipe
    if (Date.now() - d.at > 250 || Math.abs(e.clientX - d.x) > 20) return; // hold or drag: just resume
    if (e.clientX < el.clientWidth / 3) prev(); else next();
  });
  el.addEventListener('pointercancel', () => { down = null; pause(false); });
  el.addEventListener('keydown', (e) => { if (e.key === 'ArrowRight') next(); else if (e.key === 'ArrowLeft') prev(); else if (e.key === ' ') { e.preventDefault(); pause(!paused); } });
  el.tabIndex = -1; setTimeout(() => el.focus(), 30);
  show();
}
