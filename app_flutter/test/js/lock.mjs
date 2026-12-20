// Hidden-chats lock made exactly like js/prefs.js (Prefs.setSecret / hash):
// PBKDF2-SHA256, 210k iterations, random 16-byte salt, 256 bits, base64.
//   node lock.mjs <secret> <kind>   → JSON lock as stored in profile_private.hidden_lock
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const { toB64 } = await import(path.join(here, '../../../js/crypto.js'));

async function hash(secret, salt, iter) {
  const base = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), 'PBKDF2', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations: iter }, base, 256);
  return toB64(bits);
}
const [secret, kind] = process.argv.slice(2);
const salt = crypto.getRandomValues(new Uint8Array(16));
const iter = 210000;
console.log(JSON.stringify({ v: 1, kind, salt: toB64(salt), iter, hash: await hash(secret, salt, iter) }));
