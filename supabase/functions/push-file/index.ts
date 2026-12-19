// Supabase Edge Function `push-file` (Vayro, 2026-12-20).
//
// Called by the database trigger `vayro_file_push` (see
// supabase/migrations/2026-12-20-flutter-file-push.sql) with { message_id }
// when someone sends a file. It sends a DATA-only FCM push
//   { type: 'file', chat, msg, kind, size, title: 'Open the app',
//     body: '<Sender> is trying to send you a file (<size>)', tag: chat }
// to every receiver who is offline (last seen more than 150 s ago).
// Muted chats and blocked people are skipped; hidden chats get "Vayro / New message".
// The file NAME is end-to-end encrypted, so it is never known here: the
// Android app decrypts the message on the phone and adds the name.
//
// Deploy with "Verify JWT" OFF (the trigger authenticates with a shared
// secret from Supabase Vault instead). Needs the FCM_SERVICE_ACCOUNT secret
// (the Firebase service-account JSON), the same one the `push` function uses.
import { createClient } from 'npm:@supabase/supabase-js@2';

const OFFLINE_AFTER_MS = 150_000; // the apps update last_seen every 120 s while open

type ServiceAccount = { project_id: string; client_email: string; private_key: string };

function env(name: string): string | undefined {
  const v = Deno.env.get(name);
  return v && v.trim() ? v : undefined;
}

function serviceKey(): string {
  const legacy = env('SUPABASE_SERVICE_ROLE_KEY');
  if (legacy) return legacy;
  // Projects on the new API keys expose them as JSON {name: key}.
  try {
    const all = JSON.parse(env('SUPABASE_SECRET_KEYS') || '{}');
    const first = all.default || Object.values(all)[0];
    if (typeof first === 'string') return first;
  } catch { /* ignore */ }
  throw new Error('No service role / secret key in the function environment');
}

function fmtSize(n: number | null | undefined): string {
  if (n == null) return '';
  if (n < 1024) return `${n} B`;
  if (n < 1048576) return `${(n / 1024).toFixed(0)} KB`;
  if (n < 1073741824) return `${(n / 1048576).toFixed(n < 10485760 ? 1 : 0)} MB`;
  return `${(n / 1073741824).toFixed(n < 10737418240 ? 2 : 1)} GB`;
}

function b64url(data: ArrayBuffer | Uint8Array | string): string {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : new Uint8Array(data);
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

let cachedToken: { token: string; exp: number } | null = null;

/** OAuth access token for FCM HTTP v1 from the service account (RS256 JWT). */
async function fcmAccessToken(sa: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedToken && cachedToken.exp - 60 > now) return cachedToken.token;
  const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claims = b64url(JSON.stringify({
    iss: sa.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  }));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, '').replace(/\s+/g, '');
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(`${header}.${claims}`));
  const jwt = `${header}.${claims}.${b64url(sig)}`;
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: jwt }),
  });
  const j = await res.json();
  if (!res.ok || !j.access_token) throw new Error(`Google token error: ${JSON.stringify(j).slice(0, 200)}`);
  cachedToken = { token: j.access_token, exp: now + (j.expires_in || 3600) };
  return j.access_token;
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'POST only' }, 405);
  const url = env('SUPABASE_URL');
  if (!url) return json({ error: 'SUPABASE_URL missing' }, 500);
  const sb = createClient(url, serviceKey(), { auth: { persistSession: false, autoRefreshToken: false } });

  // Only our database trigger may call this (shared secret from Vault).
  const { data: secret } = await sb.rpc('vayro_push_file_secret');
  if (!secret || req.headers.get('x-vayro-secret') !== secret) return json({ error: 'forbidden' }, 403);

  const raw = env('FCM_SERVICE_ACCOUNT');
  if (!raw) return json({ skipped: 'FCM_SERVICE_ACCOUNT is not set' });
  let sa: ServiceAccount;
  try { sa = JSON.parse(raw); } catch { return json({ error: 'FCM_SERVICE_ACCOUNT is not valid JSON' }, 500); }

  const { message_id } = await req.json().catch(() => ({}));
  if (!message_id) return json({ error: 'message_id missing' }, 400);

  const { data: msg } = await sb.from('messages')
    .select('id, chat_id, sender_id, kind, media_path, media_size, deleted_at')
    .eq('id', message_id).maybeSingle();
  if (!msg || msg.deleted_at || !msg.sender_id) return json({ skipped: 'no message' });
  if (!['image', 'video', 'audio', 'doc'].includes(msg.kind)) return json({ skipped: 'not a file' });

  const { data: members } = await sb.from('chat_members').select('user_id').eq('chat_id', msg.chat_id);
  const receivers = (members || []).map((m: { user_id: string }) => m.user_id).filter((u: string) => u !== msg.sender_id);
  if (!receivers.length) return json({ skipped: 'no receivers' });

  const [{ data: profs }, { data: prefs }, { data: blocks }, { data: targets }] = await Promise.all([
    sb.from('profiles').select('id, username, display_name, last_seen').in('id', [msg.sender_id, ...receivers]),
    sb.from('chat_prefs').select('user_id, muted_until, hidden').eq('chat_id', msg.chat_id).in('user_id', receivers),
    sb.from('blocks').select('blocker, blocked').or(`blocker.eq.${msg.sender_id},blocked.eq.${msg.sender_id}`),
    sb.from('vayro_push_targets').select('user_id, token, platform').in('user_id', receivers),
  ]);
  const prof = new Map((profs || []).map((p: Record<string, unknown>) => [p.id as string, p]));
  const sender = prof.get(msg.sender_id) as Record<string, string> | undefined;
  const senderName = sender?.display_name?.trim() || (sender?.username ? '@' + sender.username : 'Someone');
  const pref = new Map((prefs || []).map((p: Record<string, unknown>) => [p.user_id as string, p]));
  const blockedWith = new Set((blocks || []).map((b: Record<string, string>) => (b.blocker === msg.sender_id ? b.blocked : b.blocker)));
  const size = fmtSize(msg.media_size);
  const isP2p = msg.kind === 'doc' && !msg.media_path;

  const sends: Promise<unknown>[] = [];
  const now = Date.now();
  let token: string | null = null;
  for (const t of (targets || []) as { user_id: string; token: string; platform: string | null }[]) {
    const p = prof.get(t.user_id) as Record<string, string> | undefined;
    const seen = p?.last_seen ? Date.parse(p.last_seen) : 0;
    if (now - seen < OFFLINE_AFTER_MS) continue; // online: the app shows it live
    if (blockedWith.has(t.user_id)) continue;
    const cp = pref.get(t.user_id) as Record<string, unknown> | undefined;
    if (cp?.muted_until && Date.parse(cp.muted_until as string) > now) continue;
    const hidden = cp?.hidden === true;
    const data: Record<string, string> = {
      type: 'file',
      chat: msg.chat_id,
      msg: msg.id,
      kind: msg.kind,
      size: msg.media_size != null ? String(msg.media_size) : '',
      p2p: isP2p ? '1' : '',
      tag: msg.chat_id,
      title: hidden ? 'Vayro' : 'Open the app',
      body: hidden ? 'New message' : `${senderName} is trying to send you a file${size ? ` (${size})` : ''}`,
    };
    token ??= await fcmAccessToken(sa);
    sends.push(fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({
        message: {
          token: t.token,
          data,
          android: { priority: 'HIGH', ttl: '86400s' },
          webpush: { headers: { Urgency: 'high', TTL: '86400' } },
          apns: { headers: { 'apns-priority': '10' }, payload: { aps: { 'content-available': 1 } } },
        },
      }),
    }).then((r) => r.ok ? 'ok' : r.text()));
  }
  const results = await Promise.all(sends);
  return json({ sent: results.filter((r) => r === 'ok').length, failed: results.filter((r) => r !== 'ok').length });
});
