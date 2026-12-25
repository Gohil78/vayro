// Supabase Edge Function `push-message` (Vayro, 2026-12-20).
//
// WhatsApp-style push for EVERY new message, so the receiver's phone rings
// when Vayro is in the background or closed (swiped away).
//
// Called by the database trigger `vayro_message_push` (see
// supabase/vayro-setup.sql) with { message_id }, authenticated with a shared
// secret kept in Supabase Vault. For each receiver of the message (every chat
// member except the sender) it sends one FCM HTTP v1 message per device token:
//
//   Android: notification { title, body } + data { type, chat, msg, kind, title, body, tag }
//            high priority, channel "messages" (files: "files"), tag = chat id.
//            Android shows "Sender / New message" by itself even if the app is
//            killed; the app's background handler then decrypts the message on
//            the phone and replaces it with "Sender: <text>".
//   Web / iOS / other: data only (the website's service worker shows it).
//
// Messages are end-to-end encrypted, so the server NEVER sees the text.
// Muted chats and blocked people are skipped; hidden chats say "Vayro / New message".
// Tokens that FCM reports as gone (UNREGISTERED / 404) are deleted.
//
// Deploy with "Verify JWT" OFF. Needs the secret FCM_SERVICE_ACCOUNT = the
// whole Firebase service-account JSON (Firebase → Project settings → Service
// accounts → Generate new private key) of project vayro-8d5b2.
import { createClient } from 'npm:@supabase/supabase-js@2';

type ServiceAccount = { project_id: string; client_email: string; private_key: string };
type Row = Record<string, unknown>;

function env(name: string): string | undefined {
  const v = Deno.env.get(name);
  return v && v.trim() ? v : undefined;
}

function serviceKey(): string {
  const legacy = env('SUPABASE_SERVICE_ROLE_KEY');
  if (legacy) return legacy;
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

function kindLabel(kind: string): string {
  switch (kind) {
    case 'image': return '📷 Photo';
    case 'video': return '🎥 Video';
    case 'audio': return '🎵 Audio';
    case 'voice': return '🎤 Voice message';
    case 'doc': return '📄 Document';
    default: return 'New message';
  }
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

/** Ignore a missing optional table (chat_prefs / blocks before the SQL ran). */
async function soft<T>(p: PromiseLike<{ data: T | null; error: unknown }>): Promise<T | null> {
  try {
    const { data, error } = await p;
    return error ? null : data;
  } catch {
    return null;
  }
}

/**
 * 1.0.19: a contact request to a private account. Called by the trigger
 * `vayro_request_push` on public.contact_requests (migration
 * 2026-12-25-request-push.sql) with { request_id }. The owner gets
 * "<name> / wants to message you"; tapping it opens Requests in the app.
 */
// deno-lint-ignore no-explicit-any
async function pushRequest(sb: any, sa: ServiceAccount, requestId: string): Promise<Response> {
  const { data: r } = await sb.from('contact_requests').select('id, from_user, to_user, status').eq('id', requestId).maybeSingle();
  if (!r || r.status !== 'pending') return json({ skipped: 'no pending request' });
  const [{ data: profs }, blocks, { data: targets, error: tErr }] = await Promise.all([
    sb.from('profiles').select('id, username, display_name').in('id', [r.from_user]),
    soft(sb.from('blocks').select('blocker, blocked').or(`and(blocker.eq.${r.to_user},blocked.eq.${r.from_user}),and(blocker.eq.${r.from_user},blocked.eq.${r.to_user})`)),
    sb.from('vayro_push_targets').select('user_id, token, platform').eq('user_id', r.to_user),
  ]);
  if (tErr) return json({ error: `push tokens: ${tErr.message}` }, 500);
  if (((blocks as Row[] | null) || []).length) return json({ skipped: 'blocked' });
  const sender = (profs || [])[0] as Row | undefined;
  const title = (sender?.display_name as string | undefined)?.trim() || (sender?.username ? '@' + sender.username : 'Vayro');
  const body = 'wants to message you';
  const data: Record<string, string> = { type: 'request', chat: 'requests', req: r.id, tag: 'requests', title, body };
  const dead: string[] = [];
  let token: string | null = null;
  const sends: Promise<string>[] = [];
  for (const t of (targets || []) as { token: string; platform: string | null }[]) {
    if (!t.token) continue;
    const android = (t.platform ?? 'android') === 'android';
    const message: Row = android
      ? {
        token: t.token,
        notification: { title, body },
        data,
        android: {
          priority: 'HIGH',
          ttl: '86400s',
          notification: { channel_id: 'messages', tag: 'requests', icon: 'ic_stat_vayro', sound: 'default', notification_priority: 'PRIORITY_HIGH', visibility: 'PRIVATE' },
        },
      }
      : {
        token: t.token,
        data,
        webpush: { headers: { Urgency: 'high', TTL: '86400' } },
        apns: { headers: { 'apns-priority': '10' }, payload: { aps: { alert: { title, body }, sound: 'default', 'thread-id': 'requests' } } },
      };
    token ??= await fcmAccessToken(sa);
    sends.push(fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({ message }),
    }).then(async (res) => {
      if (res.ok) return 'ok';
      const txt = await res.text();
      if (res.status === 404 || /UNREGISTERED|registration-token-not-registered/i.test(txt)) dead.push(t.token);
      return `${res.status}: ${txt.slice(0, 160)}`;
    }).catch((e) => String(e)));
  }
  const results = await Promise.all(sends);
  for (const d of dead) await soft(sb.rpc('vayro_drop_push_token', { p_token: d }));
  const failed = results.filter((x) => x !== 'ok');
  return json({ request: true, sent: results.length - failed.length, failed: failed.length });
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ error: 'POST only' }, 405);
  const url = env('SUPABASE_URL');
  if (!url) return json({ error: 'SUPABASE_URL missing' }, 500);
  const sb = createClient(url, serviceKey(), { auth: { persistSession: false, autoRefreshToken: false } });

  // Only our database trigger may call this (shared secret from Vault).
  const { data: secret } = await sb.rpc('vayro_push_secret');
  if (!secret || req.headers.get('x-vayro-secret') !== secret) return json({ error: 'forbidden' }, 403);

  const raw = env('FCM_SERVICE_ACCOUNT');
  if (!raw) return json({ skipped: 'FCM_SERVICE_ACCOUNT is not set' });
  let sa: ServiceAccount;
  try { sa = JSON.parse(raw); } catch { return json({ error: 'FCM_SERVICE_ACCOUNT is not valid JSON' }, 500); }

  const { message_id, request_id } = await req.json().catch(() => ({}));
  if (request_id) return await pushRequest(sb, sa, String(request_id));
  if (!message_id) return json({ error: 'message_id missing' }, 400);

  const { data: msg } = await sb.from('messages')
    .select('id, chat_id, sender_id, kind, media_path, media_size, deleted_at')
    .eq('id', message_id).maybeSingle();
  if (!msg || msg.deleted_at || !msg.sender_id) return json({ skipped: 'no message' });

  const { data: members } = await sb.from('chat_members').select('user_id').eq('chat_id', msg.chat_id);
  const receivers = (members || []).map((m: { user_id: string }) => m.user_id).filter((u: string) => u !== msg.sender_id);
  if (!receivers.length) return json({ skipped: 'no receivers' });

  const [{ data: profs }, chat, prefs, blocks, { data: targets, error: tErr }] = await Promise.all([
    sb.from('profiles').select('id, username, display_name').in('id', [msg.sender_id]),
    soft(sb.from('chats').select('id, is_group, title').eq('id', msg.chat_id).maybeSingle()),
    soft(sb.from('chat_prefs').select('user_id, muted_until, hidden').eq('chat_id', msg.chat_id).in('user_id', receivers)),
    soft(sb.from('blocks').select('blocker, blocked').or(`blocker.eq.${msg.sender_id},blocked.eq.${msg.sender_id}`)),
    sb.from('vayro_push_targets').select('user_id, token, platform').in('user_id', receivers),
  ]);
  if (tErr) return json({ error: `push tokens: ${tErr.message}` }, 500);
  const sender = (profs || [])[0] as Row | undefined;
  const senderName = (sender?.display_name as string | undefined)?.trim() || (sender?.username ? '@' + sender.username : 'Someone');
  const isGroup = (chat as Row | null)?.is_group === true || receivers.length > 1;
  const groupTitle = ((chat as Row | null)?.title as string | undefined)?.trim() || 'Group';
  const pref = new Map(((prefs as Row[] | null) || []).map((p) => [p.user_id as string, p]));
  const blockedWith = new Set(((blocks as Row[] | null) || []).map((b) => (b.blocker === msg.sender_id ? b.blocked : b.blocker) as string));
  const isFile = ['image', 'video', 'audio', 'doc'].includes(msg.kind);
  const size = fmtSize(msg.media_size);

  const now = Date.now();
  const sends: Promise<string>[] = [];
  const dead: string[] = [];
  let token: string | null = null;
  for (const t of (targets || []) as { user_id: string; token: string; platform: string | null }[]) {
    if (!t.token || blockedWith.has(t.user_id)) continue;
    const cp = pref.get(t.user_id);
    if (cp?.muted_until && Date.parse(cp.muted_until as string) > now) continue;
    const hidden = cp?.hidden === true;
    let title: string, body: string;
    if (hidden) {
      title = 'Vayro'; body = 'New message';
    } else if (isFile) {
      title = 'Open the app';
      body = `${senderName} is trying to send you a file${size ? ` (${size})` : ''}`;
    } else {
      const what = msg.kind === 'text' ? 'New message' : kindLabel(msg.kind);
      title = isGroup ? groupTitle : senderName;
      body = isGroup ? `${senderName}: ${what}` : what;
    }
    const data: Record<string, string> = {
      type: isFile && !hidden ? 'file' : 'message',
      chat: msg.chat_id,
      msg: msg.id,
      kind: msg.kind ?? '',
      size: msg.media_size != null ? String(msg.media_size) : '',
      tag: msg.chat_id,
      title: isGroup && !hidden ? groupTitle : title,
      body,
    };
    const android = (t.platform ?? 'android') === 'android';
    const message: Row = android
      ? {
        token: t.token,
        notification: { title, body },
        data,
        android: {
          priority: 'HIGH',
          ttl: '86400s',
          collapse_key: msg.chat_id,
          notification: {
            channel_id: isFile && !hidden ? 'files' : 'messages',
            tag: msg.chat_id,
            icon: 'ic_stat_vayro',
            sound: 'default',
            notification_priority: 'PRIORITY_HIGH',
            default_vibrate_timings: true,
            visibility: 'PRIVATE',
          },
        },
      }
      : {
        token: t.token,
        data,
        webpush: { headers: { Urgency: 'high', TTL: '86400' } },
        apns: { headers: { 'apns-priority': '10' }, payload: { aps: { alert: { title, body }, sound: 'default', 'thread-id': msg.chat_id } } },
      };
    token ??= await fcmAccessToken(sa);
    sends.push(fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
      body: JSON.stringify({ message }),
    }).then(async (r) => {
      if (r.ok) return 'ok';
      const txt = await r.text();
      if (r.status === 404 || /UNREGISTERED|registration-token-not-registered/i.test(txt)) dead.push(t.token);
      return `${r.status}: ${txt.slice(0, 160)}`;
    }).catch((e) => String(e)));
  }
  const results = await Promise.all(sends);
  for (const d of dead) await soft(sb.rpc('vayro_drop_push_token', { p_token: d }));
  const failed = results.filter((r) => r !== 'ok');
  return json({ sent: results.length - failed.length, failed: failed.length, removed: dead.length, errors: failed.slice(0, 3) });
});
