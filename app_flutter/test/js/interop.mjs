// Interop helper for test/crypto_interop_test.dart. Uses the web app's real
// js/crypto.js (../../../js/crypto.js) under Node 20+.
//   node interop.mjs gen              → JSON: two key pairs + a message, blob and
//                                       draft encrypted by crypto.js
//   node interop.mjs verify <file>    → decrypts what the Dart port encrypted,
//                                       prints JSON results
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const E2E = await import(path.join(here, '../../../js/crypto.js'));
const subtle = globalThis.crypto.subtle;
const ECDH = { name: 'ECDH', namedCurve: 'P-256' };

async function genPair() {
  const kp = await subtle.generateKey(ECDH, true, ['deriveBits']);
  const jwk = await subtle.exportKey('jwk', kp.privateKey);
  return { d: jwk.d, x: jwk.x, y: jwk.y, priv: kp.privateKey, pub: kp.publicKey };
}
async function importPriv(k) {
  return subtle.importKey('jwk', { kty: 'EC', crv: 'P-256', x: k.x, y: k.y, d: k.d, ext: true }, ECDH, true, ['deriveBits']);
}
const pubJwk = (k) => ({ kty: 'EC', crv: 'P-256', x: k.x, y: k.y });
const plain = (k) => ({ d: k.d, x: k.x, y: k.y });

const mode = process.argv[2];
if (mode === 'gen') {
  const A = await genPair();
  const B = await genPair();
  const uidA = '11111111-1111-4111-8111-111111111111', kidA = 'aaaaaaaa-0000-4000-8000-000000000001';
  const uidB = '22222222-2222-4222-8222-222222222222', kidB = 'bbbbbbbb-0000-4000-8000-000000000002';
  const kidA2 = 'aaaaaaaa-0000-4000-8000-0000000000a2';
  const chatId = '33333333-3333-4333-8333-333333333333', msgId = '44444444-4444-4444-8444-444444444444';
  const payload = { t: 'Hello from the web 👋 — કેમ છો?', rq: { s: 'You', t: 'quoted' }, m: { name: 'a.pdf', mime: 'application/pdf', size: 1234 } };
  // A's active key is on another device (kidA2) → this device gets a "uid#kid" copy, like recipientsFor().
  const enc = await E2E.encryptMessage({ chatId, msgId, payload, senderPriv: A.priv, senderKid: kidA,
    recipients: [{ uid: uidB, kid: kidB, pub: B.pub }, { uid: uidA, slot: uidA + '#' + kidA, kid: kidA, pub: A.pub }] });
  const row = { id: msgId, chat_id: chatId, sender_id: uidA, sender_kid: kidA, kind: 'text', ...enc };
  const blobPlain = new TextEncoder().encode('binary file content ' + 'x'.repeat(5000));
  const blob = await E2E.encryptBlob(blobPlain.buffer);
  const dk = await E2E.draftKey(A.priv, B.pub, chatId);
  const sealed = await E2E.sealText(dk, 'typing…');
  const safety = await E2E.safetyNumber(uidA, pubJwk(A), uidB, pubJwk(B));
  const fp = await E2E.keyFingerprint(pubJwk(A));
  console.log(JSON.stringify({ A: plain(A), B: plain(B), uidA, kidA, uidB, kidB, chatId, payload, row,
    blob: { data: E2E.toB64(blob.data), key: blob.key, iv: blob.iv, plain: E2E.toB64(blobPlain) },
    draft: sealed, safety, fp }));
} else if (mode === 'verify') {
  const j = JSON.parse(readFileSync(process.argv[3], 'utf8'));
  const out = {};
  // 1. message encrypted by Dart (sender C, a Dart-generated key) → decrypt as A and as B
  const A = await importPriv(j.A), B = await importPriv(j.B);
  const C = await E2E.importPublicJwk(j.Cpub);
  out.asA = await E2E.decryptMessage(j.row, j.uidA, j.kidA, A, C);
  out.asB = await E2E.decryptMessage(j.row, j.uidB, j.kidB, B, C);
  // 2. blob encrypted by Dart
  const pt = await E2E.decryptBlob(E2E.fromB64(j.blob.data), j.blob.key, j.blob.iv);
  // decryptBlob returns a Blob where Blob exists (Node 18+), else an ArrayBuffer
  out.blob = E2E.toB64(new Uint8Array(typeof Blob !== 'undefined' && pt instanceof Blob ? await pt.arrayBuffer() : pt));
  // 3. draft sealed by Dart with draftKey(C, A)
  const dk = await E2E.draftKey(A, C, j.row.chat_id);
  out.draft = await E2E.openText(dk, j.draft.iv, j.draft.c);
  // 4. tampering must fail
  try { await E2E.decryptMessage({ ...j.row, id: '55555555-5555-4555-8555-555555555555' }, j.uidB, j.kidB, B, C); out.tamper = 'decrypted'; }
  catch (e) { out.tamper = e.code; }
  console.log(JSON.stringify(out));
} else {
  console.error('usage: interop.mjs gen | verify <file>');
  process.exit(2);
}
