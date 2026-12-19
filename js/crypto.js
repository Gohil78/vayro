// End-to-end encryption with WebCrypto only (no DOM; also runs in Node 20+).
//
// Device key: ECDH P-256, private key NON-extractable, stored in IndexedDB.
// Per message: random 256-bit content key (CEK) encrypts the JSON payload with
// AES-GCM (AAD = chatId|messageId). The CEK is wrapped for every member device
// with a per-chat pairwise key:
//     wrapKey = HKDF-SHA256( ECDH(myPriv, theirPub), salt = "hush/v1/<chatId>" )
// Media blobs get their own random AES-GCM key, which travels inside the
// encrypted payload. The server only ever sees ciphertext.

const subtle = globalThis.crypto.subtle;
const te = new TextEncoder();
const td = new TextDecoder();
const ECDH = { name: 'ECDH', namedCurve: 'P-256' };

export function toB64(buf) {
  const bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  return btoa(s);
}
export function fromB64(str) {
  const s = atob(str);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
}
const rand = (n) => globalThis.crypto.getRandomValues(new Uint8Array(n));

export async function generateDeviceKey() {
  // extractable=false → the private key can never be exported, only used.
  return subtle.generateKey(ECDH, false, ['deriveBits']);
}

export async function exportPublicJwk(pub) {
  const j = await subtle.exportKey('jwk', pub);
  return { kty: j.kty, crv: j.crv, x: j.x, y: j.y };
}

export async function importPublicJwk(jwk) {
  return subtle.importKey('jwk', { kty: jwk.kty, crv: jwk.crv, x: jwk.x, y: jwk.y, ext: true }, ECDH, true, []);
}

const wrapCache = new Map(); // cacheId → AES key; bounded
async function wrapKey(myPriv, theirPub, chatId, cacheId) {
  if (cacheId && wrapCache.has(cacheId)) return wrapCache.get(cacheId);
  const bits = await subtle.deriveBits({ name: 'ECDH', public: theirPub }, myPriv, 256);
  const hk = await subtle.importKey('raw', bits, 'HKDF', false, ['deriveKey']);
  const key = await subtle.deriveKey(
    { name: 'HKDF', hash: 'SHA-256', salt: te.encode('hush/v1/' + chatId), info: te.encode('hush message key wrap') },
    hk, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
  if (cacheId) {
    if (wrapCache.size > 500) wrapCache.delete(wrapCache.keys().next().value);
    wrapCache.set(cacheId, key);
  }
  return key;
}
export function clearKeyCache() { wrapCache.clear(); }

/**
 * @param {object} o
 * @param {string} o.chatId
 * @param {string} o.msgId
 * @param {object} o.payload            plaintext JSON payload
 * @param {CryptoKey} o.senderPriv
 * @param {string} o.senderKid
 * @param {{uid:string,kid:string,pub:CryptoKey}[]} o.recipients  include the sender
 */
export async function encryptMessage({ chatId, msgId, payload, senderPriv, senderKid, recipients }) {
  const cek = rand(32);
  const cekKey = await subtle.importKey('raw', cek, 'AES-GCM', false, ['encrypt']);
  const iv = rand(12);
  const ct = await subtle.encrypt({ name: 'AES-GCM', iv, additionalData: te.encode(chatId + '|' + msgId) },
    cekKey, te.encode(JSON.stringify(payload)));
  const keys = {};
  for (const r of recipients) {
    // slot = user id, or "uid#kid" for an extra copy (the sender's own device
    // when the account's active key is on another device).
    const slot = r.slot || r.uid;
    const wk = await wrapKey(senderPriv, r.pub, chatId, `${senderKid}>${r.kid}@${chatId}`);
    const wiv = rand(12);
    const w = await subtle.encrypt({ name: 'AES-GCM', iv: wiv, additionalData: te.encode(msgId + '|' + slot) }, wk, cek);
    keys[slot] = { w: toB64(w), iv: toB64(wiv), kid: r.kid };
  }
  cek.fill(0);
  return { ciphertext: toB64(ct), iv: toB64(iv), keys };
}

export class DecryptError extends Error {
  constructor(code) { super(code); this.code = code; }
}

/**
 * @param {object} row       message row from the server
 * @param {string} myUid
 * @param {string} myKid
 * @param {CryptoKey} myPriv
 * @param {CryptoKey} senderPub  public key of row.sender_kid
 */
export async function decryptMessage(row, myUid, myKid, myPriv, senderPub) {
  let slot = myUid;
  let entry = row.keys && row.keys[myUid];
  const alt = row.keys && row.keys[myUid + '#' + myKid];
  if (alt && (!entry || entry.kid !== myKid)) { entry = alt; slot = myUid + '#' + myKid; }
  if (!entry) throw new DecryptError('nokey');
  if (entry.kid !== myKid) throw new DecryptError('otherdevice');
  if (!senderPub) throw new DecryptError('nosender');
  try {
    const wk = await wrapKey(myPriv, senderPub, row.chat_id, `${myKid}<${row.sender_kid}@${row.chat_id}`);
    const cek = await subtle.decrypt({ name: 'AES-GCM', iv: fromB64(entry.iv), additionalData: te.encode(row.id + '|' + slot) }, wk, fromB64(entry.w));
    const cekKey = await subtle.importKey('raw', cek, 'AES-GCM', false, ['decrypt']);
    const pt = await subtle.decrypt({ name: 'AES-GCM', iv: fromB64(row.iv), additionalData: te.encode(row.chat_id + '|' + row.id) }, cekKey, fromB64(row.ciphertext));
    return JSON.parse(td.decode(pt));
  } catch (e) {
    throw new DecryptError('bad');
  }
}

/** Encrypt a file. Returns ciphertext bytes plus key/iv (base64) to put in the payload. */
export async function encryptBlob(blobOrBuf) {
  const buf = blobOrBuf instanceof ArrayBuffer ? blobOrBuf : await blobOrBuf.arrayBuffer();
  const raw = rand(32);
  const key = await subtle.importKey('raw', raw, 'AES-GCM', false, ['encrypt']);
  const iv = rand(12);
  const data = new Uint8Array(await subtle.encrypt({ name: 'AES-GCM', iv }, key, buf));
  return { data, key: toB64(raw), iv: toB64(iv) };
}

export async function decryptBlob(buf, keyB64, ivB64, mime = 'application/octet-stream') {
  const key = await subtle.importKey('raw', fromB64(keyB64), 'AES-GCM', false, ['decrypt']);
  const pt = await subtle.decrypt({ name: 'AES-GCM', iv: fromB64(ivB64) }, key, buf);
  return typeof Blob !== 'undefined' ? new Blob([pt], { type: mime }) : pt;
}

/**
 * Safety number (like Signal): 60 digits = 30 per person, derived from each
 * person's user id + device public key, ordered by user id so both sides see
 * the same number.
 */
export async function safetyNumber(uidA, jwkA, uidB, jwkB) {
  const part = async (uid, jwk) => {
    let h = te.encode(uid + '|' + jwk.x + '|' + jwk.y);
    for (let i = 0; i < 1024; i++) h = new Uint8Array(await subtle.digest('SHA-512', h));
    let s = '';
    for (let i = 0; i < 6; i++) {
      const n = ((h[i * 5] * 2 ** 32) + (h[i * 5 + 1] << 24 >>> 0) + (h[i * 5 + 2] << 16) + (h[i * 5 + 3] << 8) + h[i * 5 + 4]) % 100000;
      s += String(n).padStart(5, '0');
    }
    return s;
  };
  const [a, b] = await Promise.all([part(uidA, jwkA), part(uidB, jwkB)]);
  const full = uidA < uidB ? a + b : b + a;
  return full.match(/.{5}/g);
}

/** Short fingerprint of one key (shown in settings). */
export async function keyFingerprint(jwk) {
  const h = new Uint8Array(await subtle.digest('SHA-256', te.encode(jwk.x + jwk.y)));
  return Array.from(h.slice(0, 8), (b) => b.toString(16).padStart(2, '0')).join('').match(/.{4}/g).join(' ').toUpperCase();
}

// ---- live typing preview (1:1 chats). The draft text is encrypted with a key
// both people derive on their own: ECDH(my device key, their device key) →
// HKDF (separate salt/info from message keys). The server relays only ciphertext.
const draftCache = new Map();
export async function draftKey(myPriv, theirPub, chatId, cacheId) {
  if (cacheId && draftCache.has(cacheId)) return draftCache.get(cacheId);
  const bits = await subtle.deriveBits({ name: 'ECDH', public: theirPub }, myPriv, 256);
  const hk = await subtle.importKey('raw', bits, 'HKDF', false, ['deriveKey']);
  const key = await subtle.deriveKey({ name: 'HKDF', hash: 'SHA-256', salt: te.encode('hush/draft/v1/' + chatId), info: te.encode('hush typing preview') },
    hk, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
  if (cacheId) { if (draftCache.size > 100) draftCache.delete(draftCache.keys().next().value); draftCache.set(cacheId, key); }
  return key;
}
export async function sealText(key, text) {
  const iv = rand(12);
  const c = await subtle.encrypt({ name: 'AES-GCM', iv }, key, te.encode(text));
  return { iv: toB64(iv), c: toB64(c) };
}
export async function openText(key, iv, c) {
  return td.decode(await subtle.decrypt({ name: 'AES-GCM', iv: fromB64(iv) }, key, fromB64(c)));
}
