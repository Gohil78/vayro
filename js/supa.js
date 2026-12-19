// Supabase client (loaded from a CDN at runtime; no build step).
import { CONFIG } from '../config.js';

export const configured = !/YOUR-PROJECT|YOUR-ANON/.test(CONFIG.SUPABASE_URL + CONFIG.SUPABASE_ANON_KEY);

let client = null;
export async function getClient() {
  if (client) return client;
  const { createClient } = await import(CONFIG.SUPABASE_JS_URL);
  client = createClient(CONFIG.SUPABASE_URL, CONFIG.SUPABASE_ANON_KEY, {
    auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true, flowType: 'pkce' },
    realtime: { params: { eventsPerSecond: 10 } },
  });
  return client;
}

/** Channel options for our private broadcast/presence topics. */
export function chOpts(extra = {}) {
  return { config: { private: !!CONFIG.PRIVATE_CHANNELS, broadcast: { self: false, ack: false }, ...extra } };
}

/** Send a broadcast without joining the channel (REST), used for call signalling. */
export async function sendTo(sb, topic, event, payload) {
  const ch = sb.channel(topic, chOpts());
  try {
    if (typeof ch.httpSend === 'function') return await ch.httpSend(event, payload);
    return await ch.send({ type: 'broadcast', event, payload });
  } finally {
    sb.removeChannel(ch);
  }
}

/** Expired / invalid session (the phone slept through the token refresh). */
export function isAuthError(err) {
  const s = `${err?.code || ''} ${err?.message || ''}`;
  return err?.status === 401 || /PGRST30[13]|JWT|jwt|token is expired|Invalid token/i.test(s);
}

export function isNetworkError(err) {
  if (!navigator.onLine) return true;
  const m = String(err?.message || err || '');
  return err?.network || /Failed to fetch|NetworkError|network|Load failed|fetch/i.test(m) && !err?.code;
}
