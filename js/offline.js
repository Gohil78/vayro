// Offline cache for the website (same idea as app_flutter/lib/data/offline_cache.dart):
// the chat list, profiles, messages of each chat, Updates and statuses that
// were last loaded are kept in this browser, so Vayro opens and shows them
// without a network instead of an error.
//
// Stored in IndexedDB ("hush" → kv, keys "cache:<uid>:<name>"), each value
// AES-GCM encrypted with a NON-extractable key that never leaves this browser
// (kv "cachekey:<uid>"). The plaintext exists only in memory on this device.
import * as S from './store.js';

export const MSGS_PER_CHAT = 200;
const DROP = new Set(['ciphertext', 'keys']);   // never needed offline (we keep the plaintext)
const enc = new TextEncoder(), dec = new TextDecoder();
const keys = new Map();

async function keyFor(uid) {
  if (keys.has(uid)) return keys.get(uid);
  const p = (async () => {
    let k = await S.kvGet('cachekey:' + uid).catch(() => null);
    if (!k) {
      k = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
      await S.kvSet('cachekey:' + uid, k).catch(() => {});
    }
    return k;
  })();
  keys.set(uid, p);
  return p;
}

const slot = (uid, name) => 'cache:' + uid + ':' + name;

export async function cacheGet(uid, name) {
  try {
    const v = await S.kvGet(slot(uid, name));
    if (!v?.iv || !v?.data) return null;
    const plain = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: v.iv }, await keyFor(uid), v.data);
    return JSON.parse(dec.decode(plain));
  } catch { return null; }
}

const queue = new Map();
/** Save (never throws); writes to the same slot run one after another. */
export function cachePut(uid, name, value) {
  const k = slot(uid, name);
  const run = (queue.get(k) || Promise.resolve()).then(async () => {
    try {
      const iv = crypto.getRandomValues(new Uint8Array(12));
      const data = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, await keyFor(uid), enc.encode(JSON.stringify(value)));
      await S.kvSet(k, { iv, data });
    } catch (e) { console.warn('cache', name, e); }
  });
  queue.set(k, run);
  return run;
}

export async function cacheWipe(uid) {
  keys.delete(uid);
  await S.kvDelPrefix('cache:' + uid + ':').catch(() => {});
  await S.kvDel('cachekey:' + uid).catch(() => {});
}

export const strip = (row) => (row ? Object.fromEntries(Object.entries(row).filter(([k]) => !DROP.has(k))) : row);

/** A message of an open chat → plain JSON (Maps become objects). */
export function packMsg(m) {
  return { r: strip(m.row), p: m.payload ?? null, e: m.err ?? null, d: !!m.deleted, rc: Object.fromEntries(m.receipts || []), rx: Object.fromEntries(m.reactions || []) };
}
export function unpackMsg(j) {
  if (!j?.r?.id) return null;
  return { row: j.r, payload: j.p, err: j.e, deleted: !!j.d, receipts: new Map(Object.entries(j.rc || {})), reactions: new Map(Object.entries(j.rx || {})), urls: [] };
}

/** Keep the newest MSGS_PER_CHAT sent messages of a chat (no pending / failed ones). */
export function saveMsgs(uid, chatId, msgs) {
  const list = msgs.filter((m) => m && !m.pending && !m.failed && !m.queued).map(packMsg);
  return cachePut(uid, 'msgs:' + chatId, list.slice(-MSGS_PER_CHAT));
}
export async function loadMsgs(uid, chatId) {
  const l = await cacheGet(uid, 'msgs:' + chatId);
  return Array.isArray(l) ? l.map(unpackMsg).filter(Boolean).sort((a, b) => String(a.row.created_at).localeCompare(String(b.row.created_at))) : [];
}

/** Chat list entry ↔ JSON (without its DOM element). */
export function packChat(c) {
  return { id: c.id, is_group: c.is_group, title: c.title, last_message_at: c.last_message_at, unread: c.unread, peer_id: c.peer_id, member_count: c.member_count, last: strip(c.last), lastPayload: c.lastPayload ?? null, lastErr: c.lastErr ?? null, lastTick: c.lastTick ?? null };
}
export function unpackChat(j) { return j?.id ? { ...j, rc: new Map() } : null; }

/** A message that arrived for a chat that is not open: add it to that chat's
 *  cache (replacing an older copy with the same id), keep the newest MSGS_PER_CHAT. */
export function addCachedMsg(uid, chatId, m) {
  if (!uid || !chatId || !m?.row?.id) return Promise.resolve();
  const name = 'msgs:' + chatId;
  const k = slot(uid, name);
  const run = (queue.get(k) || Promise.resolve()).then(async () => {
    try {
      const l = await cacheGet(uid, name);
      const list = (Array.isArray(l) ? l : []).filter((j) => j?.r?.id && j.r.id !== m.row.id);
      list.push(packMsg({ receipts: new Map(), reactions: new Map(), ...m }));
      list.sort((a, b) => String(a.r.created_at).localeCompare(String(b.r.created_at)));
      const iv = crypto.getRandomValues(new Uint8Array(12));
      const data = await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, await keyFor(uid), enc.encode(JSON.stringify(list.slice(-MSGS_PER_CHAT))));
      await S.kvSet(k, { iv, data });
    } catch (e) { console.warn('cache add', e); }
  });
  queue.set(k, run);
  return run;
}
