// Vayro service worker: offline app shell + CDN module cache.
// Bump VERSION when you change files so phones pick up the update.
const VERSION = 'hush-v3.10.0'; // 1.0.14: download page fix, only / is cached as the offline index.html
const SHELL = [
  './', './index.html', './privacy.html', './manifest.webmanifest', './config.js',
  './css/app.css',
  './js/app.js', './js/chatview.js', './js/calls.js', './js/crypto.js', './js/emoji.js',
  './js/media.js', './js/store.js', './js/supa.js', './js/util.js', './js/push.js', './js/official.js', './js/announce.js',
  './js/i18n.js', './js/i18n-dict.js', './js/native.js', './js/prefs.js', './js/p2p.js', './js/opfs-worker.js', './js/status.js', './js/offline.js', './js/privacy.js',
  './admin.html', './js/admin.js',
  './icons/icon-192.png', './icons/icon-512.png', './icons/favicon-32.png', './icons/logo-mark.svg',
];
const AVATARS = 'hush-avatars';
const CDN = /^https:\/\/(esm\.sh|cdn\.jsdelivr\.net|www\.gstatic\.com\/firebasejs)\//;

self.addEventListener('install', (e) => {
  // cache: 'reload' skips the browser's HTTP cache, so a new version caches the new files.
  e.waitUntil(caches.open(VERSION).then((c) => c.addAll(SHELL.map((u) => new Request(u, { cache: 'reload' })))).then(() => self.skipWaiting()));
});

self.addEventListener('activate', (e) => {
  e.waitUntil((async () => {
    for (const k of await caches.keys()) if (k !== VERSION && k.startsWith('hush-v')) await caches.delete(k);
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);

  // Public profile photos: stale-while-revalidate in their own cache, so photos show offline.
  // (Wiped on sign out by store.wipeAll; not touched by version bumps.)
  if (/\.supabase\.(co|in)$/.test(url.hostname) && url.pathname.startsWith('/storage/v1/object/public/avatars/')) {
    e.respondWith(caches.open(AVATARS).then(async (c) => {
      const hit = await c.match(req);
      const net = fetch(req).then((res) => { if (res.ok) c.put(req, res.clone()); return res; }).catch(() => hit || Response.error());
      return hit || net;
    }));
    return;
  }

  // Never cache other Supabase API / storage / realtime traffic (it is private and live).
  if (/\.supabase\.(co|in)$/.test(url.hostname)) return;

  // CDN modules (supabase-js): cache-first, they are versioned.
  if (CDN.test(req.url)) {
    e.respondWith(caches.open(VERSION + '-cdn').then(async (c) => {
      const hit = await c.match(req);
      if (hit) return hit;
      const res = await fetch(req);
      if (res.ok) c.put(req, res.clone());
      return res;
    }));
    return;
  }

  if (url.origin !== location.origin) return;

  // Pages and config: network-first so updates show up; fall back to cache offline.
  if (req.mode === 'navigate' || url.pathname.endsWith('/config.js')) {
    e.respondWith(fetch(req).then((res) => {
      const copy = res.clone();
      // Only the app page itself becomes the offline index.html (download.html, privacy.html, admin.html are cached as themselves).
      caches.open(VERSION).then((c) => c.put(req.mode === 'navigate' && /(\/|\/index\.html)$/.test(url.pathname) ? './index.html' : req, copy));
      return res;
    }).catch(async () => (await caches.match(req)) || (await caches.match('./index.html'))));
    return;
  }

  // Everything else from our origin: stale-while-revalidate.
  e.respondWith(caches.open(VERSION).then(async (c) => {
    const hit = await c.match(req);
    const net = fetch(req).then((res) => { if (res.ok) c.put(req, res.clone()); return res; }).catch(() => hit);
    return hit || net;
  }));
});

// ---------------------------------------------------------------- push (FCM, optional)
// The 'push' Edge Function sends DATA-ONLY messages: { type, title, body, chat, tag }.
// They never contain message text (messages are end-to-end encrypted).
function pushData(e) {
  let j = {};
  try { j = e.data ? e.data.json() : {}; } catch { try { j = { body: e.data.text() }; } catch {} }
  const d = j.data || j;                 // FCM wraps the fields in "data"
  return { type: d.type || 'message', title: d.title || 'Vayro', body: d.body || 'New message', chat: d.chat || '', tag: d.tag || d.chat || 'hush' };
}

// Muted / hidden chats (written by the app into IndexedDB "hush" → kv → notifyPrefs).
function notifyPrefs() {
  return new Promise((res) => {
    try {
      const r = indexedDB.open('hush');
      r.onupgradeneeded = () => r.transaction.abort();   // never create the app's DB from here
      r.onerror = () => res(null);
      r.onsuccess = () => {
        const db = r.result;
        if (!db.objectStoreNames.contains('kv')) { db.close(); return res(null); }
        const g = db.transaction('kv').objectStore('kv').get('notifyPrefs');
        g.onsuccess = () => { res(g.result || null); db.close(); };
        g.onerror = () => { res(null); db.close(); };
      };
    } catch { res(null); }
  });
}

self.addEventListener('push', (e) => {
  const d = pushData(e);
  e.waitUntil((async () => {
    // If Vayro is open and visible on screen, the app already shows the message live.
    const wins = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    if (d.type === 'message' && wins.some((w) => w.visibilityState === 'visible' && w.focused)) return;
    const np = d.chat ? await notifyPrefs() : null;
    if (d.type === 'message' && np?.muted?.includes(d.chat)) return;
    if (np?.hidden?.includes(d.chat)) { d.title = 'Vayro'; d.body = 'New message'; }
    const call = d.type === 'call';
    await self.registration.showNotification(d.title, {
      body: d.body, tag: d.tag, renotify: true,
      icon: 'icons/icon-192.png', badge: 'icons/favicon-32.png',
      requireInteraction: call, vibrate: call ? [400, 200, 400, 200, 400] : [120],
      data: { chat: call ? 'call:' + d.chat : d.chat, type: d.type },
    });
    if (d.type !== 'call' && self.navigator?.setAppBadge) self.navigator.setAppBadge().catch(() => {});
  })());
});

// FCM may rotate the browser subscription; tell open pages to re-register.
self.addEventListener('pushsubscriptionchange', (e) => {
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((ws) => ws.forEach((w) => w.postMessage({ pushRefresh: true }))));
});

self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const raw = e.notification.data?.chat || '';
  // 'official' → Vayro Official chat; 'call:<chatId>' → open that chat (the caller re-sends the offer);
  // legacy 'call' tag from the in-app notification → just focus.
  const chat = raw.startsWith('call:') ? raw.slice(5) : raw === 'call' ? '' : raw;
  const target = new URL('./' + (chat ? '?chat=' + encodeURIComponent(chat) : ''), self.registration.scope).href;
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    const c = all.find((w) => w.url.startsWith(self.registration.scope) && !/admin\.html/.test(w.url)) || all[0];
    if (c) { await c.focus(); if (chat) c.postMessage({ openChat: chat }); }
    else await self.clients.openWindow(target);
  })());
});
