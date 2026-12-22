// Status interop helper for test/status_interop_test.dart. Uses the web app's
// real js/crypto.js the same way js/status.js does: chatId "status:<owner>",
// msgId = status id, payload {t, bg} / {t, m:{k, iv, mime, w, h, th, size}}.
//   node status.mjs gen              → statuses posted "by the website"
//   node status.mjs verify <file>    → opens statuses posted by the Dart app
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const E2E = await import(path.join(here, '../../../js/crypto.js'));
const subtle = globalThis.crypto.subtle;
const ECDH = { name: 'ECDH', namedCurve: 'P-256' };
const genPair = async () => { const kp = await subtle.generateKey(ECDH, true, ['deriveBits']); const j = await subtle.exportKey('jwk', kp.privateKey); return { d: j.d, x: j.x, y: j.y, priv: kp.privateKey, pub: kp.publicKey }; };
const importPriv = (k) => subtle.importKey('jwk', { kty: 'EC', crv: 'P-256', x: k.x, y: k.y, d: k.d, ext: true }, ECDH, true, ['deriveBits']);
// same as StatusItem.cryptoRow in js/status.js
const cryptoRow = (row) => ({ ...row, chat_id: 'status:' + row.user_id });

const mode = process.argv[2];
if (mode === 'gen') {
  const A = await genPair(), B = await genPair();
  const uidA = '11111111-1111-4111-8111-111111111111', kidA = 'aaaaaaaa-0000-4000-8000-000000000001';
  const uidB = '22222222-2222-4222-8222-222222222222', kidB = 'bbbbbbbb-0000-4000-8000-000000000002';
  const textId = '77777777-7777-4777-8777-777777777777', photoId = '88888888-8888-4888-8888-888888888888';
  const recipients = [{ uid: uidB, kid: kidB, pub: B.pub }, { uid: uidA, kid: kidA, pub: A.pub }];
  const textPayload = { t: 'Good morning ☀️ સુપ્રભાત', bg: '#7E57C2' };
  const file = new TextEncoder().encode('jpeg bytes ' + 'z'.repeat(3000));
  const blob = await E2E.encryptBlob(file.buffer);
  const photoPayload = { t: 'caption', m: { mime: 'image/jpeg', w: 1600, h: 1200, th: 'data:image/jpeg;base64,AAAA', k: blob.key, iv: blob.iv, size: file.length } };
  const row = async (id, kind, payload, media_path = null) => ({ id, user_id: uidA, kind, sender_kid: kidA, media_path,
    ...(await E2E.encryptMessage({ chatId: 'status:' + uidA, msgId: id, payload, senderPriv: A.priv, senderKid: kidA, recipients })) });
  console.log(JSON.stringify({ A: { d: A.d, x: A.x, y: A.y }, B: { d: B.d, x: B.x, y: B.y }, uidA, kidA, uidB, kidB,
    text: { row: await row(textId, 'text', textPayload), payload: textPayload },
    photo: { row: await row(photoId, 'image', photoPayload, `${uidA}/${photoId}.bin`), payload: photoPayload, data: E2E.toB64(blob.data), plain: E2E.toB64(file) } }));
} else if (mode === 'verify') {
  const j = JSON.parse(readFileSync(process.argv[3], 'utf8'));
  const B = await importPriv(j.B);
  const C = await E2E.importPublicJwk(j.Cpub);
  const out = { asB: await E2E.decryptMessage(cryptoRow(j.row), j.uidB, j.kidB, B, C) };
  // The AAD binds the status to its owner: another owner id must not open it.
  try { await E2E.decryptMessage({ ...j.row, chat_id: 'status:' + j.uidB }, j.uidB, j.kidB, B, C); out.otherOwner = 'decrypted'; }
  catch (e) { out.otherOwner = e.code; }
  console.log(JSON.stringify(out));
} else { console.error('usage: status.mjs gen | verify <file>'); process.exit(2); }
