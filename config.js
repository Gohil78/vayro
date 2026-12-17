// =====================================================================
// Vayro configuration — the ONLY file you need to edit.
// Supabase Dashboard → Project Settings → API (or "API Keys"):
//   * Project URL            → SUPABASE_URL
//   * anon / publishable key → SUPABASE_ANON_KEY
// The anon (publishable) key is safe in a browser because every table is
// protected by Row Level Security (see schema.sql).
// NEVER put the service_role / secret key here.
// =====================================================================
export const CONFIG = {
  APP_NAME: 'Vayro',
  SUPABASE_URL: 'https://etgfticjyybdmqpduwif.supabase.co',
  SUPABASE_ANON_KEY: 'sb_publishable_So_RetSHATymb_RGG3kfkw_dRZDomgA',

  // supabase-js v2 from a CDN (no build step). jsDelivr alternative:
  // 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm'
  SUPABASE_JS_URL: 'https://esm.sh/@supabase/supabase-js@2',

  // Realtime Authorization (private channels, see schema.sql section 7).
  // If calls/typing do not work, open Supabase → Realtime → Settings and check
  // that private channels are allowed; as a last resort set this to false.
  PRIVATE_CHANNELS: true,

  // WebRTC. Public Google STUN servers work on most Wi-Fi and home networks.
  ICE_SERVERS: [
    { urls: ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'] },
  ],
  // TURN relay — left EMPTY on purpose. Some mobile networks (carrier-grade NAT,
  // strict office/college firewalls) block direct peer-to-peer media, and then
  // calls connect but have no audio/video, or fail. A TURN server relays the
  // (still encrypted) media. Free/cheap options: Open Relay (metered.ca),
  // Cloudflare Calls TURN, or your own coturn. Example:
  //   TURN: { urls: 'turn:global.relay.metered.ca:443?transport=tcp', username: '...', credential: '...' },
  TURN: { urls: '', username: '', credential: '' },

  // ---- Push notifications (OPTIONAL, free Firebase "Spark" plan, no card).
  // Leave these EMPTY and Vayro works normally; the push settings are hidden and
  // notifications only show while the app is open or in the background.
  // To turn push on: Firebase console → Project settings → General → "Your apps"
  // → Web app config (apiKey … appId), and Cloud Messaging → Web Push
  // certificates → key pair (VAPID_KEY). See README "Push notifications".
  FIREBASE: { apiKey: '', authDomain: '', projectId: '', messagingSenderId: '', appId: '' },
  VAPID_KEY: '',
  FIREBASE_JS_VERSION: '11.10.0',   // loaded from https://www.gstatic.com/firebasejs/<version>/

  MAX_UPLOAD_MB: 50,          // Supabase free plan limit per file
  MEDIA_CACHE_MB: 300,        // local decrypted media cache (IndexedDB), LRU-evicted
  AUTO_DOWNLOAD_MB: 5,        // images/voice notes up to this size download automatically
  PAGE_SIZE: 40,              // messages loaded per page

  // DPDP Act 2023 — Grievance Officer / contact (replace before going live)
  GRIEVANCE_NAME: 'Grievance Officer (replace me)',
  GRIEVANCE_EMAIL: 'grievance@example.com',
  PRIVACY_VERSION: '2026-12',
};
