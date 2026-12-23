// Local storage on the device (IndexedDB):
//   kv         device key (non-extractable CryptoKey objects), small settings
//   media      decrypted media blobs (the server copy is deleted after download)
//   media_meta {id,size,at} — used for LRU eviction without loading blobs
//   outbox     encrypted messages waiting for the network
//   flags      starred / deleted-for-me (kept only on this device)
import { CONFIG } from '../config.js';

const DB_NAME = 'hush';
let dbp = null;

function open() {
  if (dbp) return dbp;
  dbp = new Promise((resolve, reject) => {
    const r = indexedDB.open(DB_NAME, 1);
    r.onupgradeneeded = () => {
      const db = r.result;
      db.createObjectStore('kv');
      db.createObjectStore('media');
      db.createObjectStore('media_meta', { keyPath: 'id' }).createIndex('at', 'at');
      db.createObjectStore('outbox', { keyPath: 'id' });
      db.createObjectStore('flags', { keyPath: 'id' }).createIndex('chat', 'chatId');
    };
    r.onsuccess = () => {
      r.result.onversionchange = () => { r.result.close(); dbp = null; };
      resolve(r.result);
    };
    r.onerror = () => reject(r.error);
  });
  return dbp;
}

function req(r) { return new Promise((res, rej) => { r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); }); }
async function tx(stores, mode, fn) {
  const db = await open();
  return new Promise((resolve, reject) => {
    const t = db.transaction(stores, mode);
    let out;
    Promise.resolve(fn(t)).then((v) => { out = v; }, reject);
    t.oncomplete = () => resolve(out);
    t.onerror = () => reject(t.error);
    t.onabort = () => reject(t.error);
  });
}

// ---- kv
export const kvGet = (k) => tx(['kv'], 'readonly', (t) => req(t.objectStore('kv').get(k)));
export const kvSet = (k, v) => tx(['kv'], 'readwrite', (t) => { t.objectStore('kv').put(v, k); });
export const kvDel = (k) => tx(['kv'], 'readwrite', (t) => { t.objectStore('kv').delete(k); });

/** Delete every kv entry whose key starts with `prefix` (offline cache wipe). */
export const kvDelPrefix = (prefix) => tx(['kv'], 'readwrite', (t) => new Promise((res) => {
  const cur = t.objectStore('kv').openCursor();
  cur.onsuccess = () => { const c = cur.result; if (!c) return res(); if (String(c.key).startsWith(prefix)) c.delete(); c.continue(); };
  cur.onerror = () => res();
}));

// ---- media cache with LRU eviction
let total = null; // bytes, lazily computed
async function computeTotal() {
  if (total != null) return total;
  const all = await tx(['media_meta'], 'readonly', (t) => req(t.objectStore('media_meta').getAll()));
  total = all.reduce((s, m) => s + (m.size || 0), 0);
  return total;
}
export async function mediaGet(id) {
  const blob = await tx(['media'], 'readonly', (t) => req(t.objectStore('media').get(id)));
  if (blob) tx(['media_meta'], 'readwrite', (t) => { t.objectStore('media_meta').put({ id, size: blob.size, at: Date.now() }); }).catch(() => {});
  return blob || null;
}
export async function mediaPut(id, blob) {
  await computeTotal();
  await tx(['media', 'media_meta'], 'readwrite', (t) => {
    t.objectStore('media').put(blob, id);
    t.objectStore('media_meta').put({ id, size: blob.size, at: Date.now() });
  });
  total += blob.size;
  await evict();
}
export async function evict(capBytes = CONFIG.MEDIA_CACHE_MB * 1024 * 1024) {
  await computeTotal();
  if (total <= capBytes) return 0;
  let freed = 0;
  await tx(['media', 'media_meta'], 'readwrite', (t) => new Promise((res) => {
    const cur = t.objectStore('media_meta').index('at').openCursor();
    cur.onsuccess = () => {
      const c = cur.result;
      if (!c || total - freed <= capBytes * 0.85) return res();
      freed += c.value.size || 0;
      t.objectStore('media').delete(c.value.id);
      c.delete();
      c.continue();
    };
  }));
  total -= freed;
  return freed;
}
export async function mediaUsage() { return computeTotal(); }
export async function mediaClear() {
  await tx(['media', 'media_meta'], 'readwrite', (t) => { t.objectStore('media').clear(); t.objectStore('media_meta').clear(); });
  total = 0;
}

// ---- outbox
export const outboxAll = () => tx(['outbox'], 'readonly', (t) => req(t.objectStore('outbox').getAll()));
export const outboxPut = (item) => tx(['outbox'], 'readwrite', (t) => { t.objectStore('outbox').put(item); });
export const outboxDel = (id) => tx(['outbox'], 'readwrite', (t) => { t.objectStore('outbox').delete(id); });

// ---- flags (star / hidden)
export const flagGet = (id) => tx(['flags'], 'readonly', (t) => req(t.objectStore('flags').get(id)));
export const flagsForChat = (chatId) => tx(['flags'], 'readonly', (t) => req(t.objectStore('flags').index('chat').getAll(chatId)));
export const flagsAll = () => tx(['flags'], 'readonly', (t) => req(t.objectStore('flags').getAll()));
export async function flagSet(id, chatId, patch) {
  const cur = (await flagGet(id)) || { id, chatId };
  const next = { ...cur, ...patch, chatId };
  await tx(['flags'], 'readwrite', (t) => {
    if (!next.star && !next.hidden) t.objectStore('flags').delete(id);
    else t.objectStore('flags').put(next);
  });
  return next;
}

// ---- wipe everything (sign-out "forget this device" / account deletion)
export async function wipeAll() {
  const db = await open();
  db.close(); dbp = null; total = null;
  await new Promise((res) => { const r = indexedDB.deleteDatabase(DB_NAME); r.onsuccess = r.onerror = r.onblocked = () => res(); });
  try { const names = await caches.keys(); await Promise.all(names.filter((n) => n.startsWith('hush-media') || n === 'hush-avatars').map((n) => caches.delete(n))); } catch {}
}
