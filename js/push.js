// Optional push notifications through Firebase Cloud Messaging (FCM, free
// "Spark" plan). Everything here is a no-op when CONFIG.FIREBASE is empty.
//
// How it works: the page asks FCM for a token tied to OUR service worker
// (sw.js), saves it with register_push_token(), and the 'push' Edge Function
// sends data-only pushes (never message text). sw.js shows them itself, so no
// Firebase code runs in the service worker.
import { CONFIG } from '../config.js';
import { isNative, PushPlugin, nativeInfo } from './native.js';

const TOKEN_KEY = 'hush.pushToken';
const OFF_KEY = 'hush.pushOff';
const F = CONFIG.FIREBASE || {};

/** True when config.js has a complete Firebase web config + VAPID key. */
export const pushConfigured = isNative ? !!PushPlugin : !!(F.apiKey && F.projectId && F.messagingSenderId && F.appId && CONFIG.VAPID_KEY);

/** True when this browser can receive web push at all. */
export function pushSupported() {
  if (isNative) return !!PushPlugin;
  return 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window && window.isSecureContext;
}

export function pushAvailable() { return pushConfigured && pushSupported(); }

export function platform() {
  if (isNative) return 'android';
  const ua = navigator.userAgent || '';
  if (/android/i.test(ua)) return 'android';
  if (/iphone|ipad|ipod/i.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)) return 'ios';
  if (/windows|macintosh|linux|cros/i.test(ua)) return 'desktop';
  return 'other';
}

let messagingP = null;
async function messaging() {
  if (!messagingP) messagingP = (async () => {
    const base = `https://www.gstatic.com/firebasejs/${CONFIG.FIREBASE_JS_VERSION || '11.10.0'}`;
    const [{ initializeApp, getApps }, M] = await Promise.all([import(`${base}/firebase-app.js`), import(`${base}/firebase-messaging.js`)]);
    if (!(await M.isSupported())) throw new Error('This browser does not support push notifications');
    const app = getApps().find((a) => a.name === 'hush') || initializeApp(F, 'hush');
    return { M, m: M.getMessaging(app) };
  })();
  messagingP.catch(() => { messagingP = null; });
  return messagingP;
}

/** 'on' | 'off' | 'blocked' | 'unsupported' | 'unconfigured' */
export function pushState() {
  if (!pushConfigured) return 'unconfigured';
  if (!pushSupported()) return 'unsupported';
  if (isNative) return localStorage.getItem(TOKEN_KEY) && !localStorage.getItem(OFF_KEY) ? 'on' : 'off';
  if (Notification.permission === 'denied') return 'blocked';
  return Notification.permission === 'granted' && localStorage.getItem(TOKEN_KEY) && !localStorage.getItem(OFF_KEY) ? 'on' : 'off';
}

async function fetchToken() {
  const reg = await navigator.serviceWorker.ready;
  const { M, m } = await messaging();
  return M.getToken(m, { vapidKey: CONFIG.VAPID_KEY, serviceWorkerRegistration: reg });
}

/** Ask permission (must be called from a tap), get a token and save it on the server. */
// ---- Android app: @capacitor/push-notifications gives a native FCM token.
// The same 'push' Edge Function sends to it; VayroMessagingService.java shows
// the notification when the app is closed.
let nativeTokenP = null;
function nativeToken() {
  if (nativeTokenP) return nativeTokenP;
  nativeTokenP = new Promise((resolve, reject) => {
    const done = (fn, v) => { clearTimeout(tm); fn(v); };
    const tm = setTimeout(() => reject(new Error('Push registration timed out')), 20000);
    PushPlugin.addListener('registration', (r) => done(resolve, r?.value));
    PushPlugin.addListener('registrationError', (e) => done(reject, new Error(e?.error || 'Push registration failed')));
    PushPlugin.register().catch((e) => done(reject, e));
  });
  nativeTokenP.catch(() => { nativeTokenP = null; });
  return nativeTokenP;
}
async function enableNative(sb) {
  const info = await nativeInfo();
  if (!info?.firebase) throw new Error('Push is not set up in this app build yet (google-services.json is missing — see README).');
  let p = await PushPlugin.checkPermissions();
  if (p.receive !== 'granted') p = await PushPlugin.requestPermissions();
  if (p.receive !== 'granted') throw new Error('Notifications are turned off for Vayro in Android settings.');
  const token = await nativeToken();
  if (!token) throw new Error('Could not get a push token');
  const { error } = await sb.rpc('register_push_token', { p_token: token, p_platform: 'android' });
  if (error) throw error;
  localStorage.setItem(TOKEN_KEY, token);
  localStorage.removeItem(OFF_KEY);
  return token;
}

export async function enablePush(sb) {
  if (isNative) return enableNative(sb);
  if (!pushAvailable()) throw new Error(pushConfigured ? 'This browser does not support push. On iPhone, add Vayro to the Home Screen first (iOS 16.4+).' : 'Push is not set up');
  const perm = await Notification.requestPermission();
  if (perm !== 'granted') throw new Error('Notifications are blocked. Allow them in your browser settings.');
  const token = await fetchToken();
  if (!token) throw new Error('Could not get a push token');
  const { error } = await sb.rpc('register_push_token', { p_token: token, p_platform: platform() });
  if (error) throw error;
  localStorage.setItem(TOKEN_KEY, token);
  localStorage.removeItem(OFF_KEY);
  return token;
}

/** Remove this device's token from the server and from FCM. */
export async function disablePush(sb, { keepOff = true } = {}) {
  const token = localStorage.getItem(TOKEN_KEY);
  localStorage.removeItem(TOKEN_KEY);
  if (keepOff) localStorage.setItem(OFF_KEY, '1');
  if (!token) return;
  try { await sb.rpc('unregister_push_token', { p_token: token }); } catch {}
  if (isNative) { try { await PushPlugin.unregister(); nativeTokenP = null; } catch {} return; }
  if (pushAvailable()) { try { const { M, m } = await messaging(); await M.deleteToken(m); } catch {} }
}

/** On app start: if push was on, refresh the token quietly (tokens rotate). */
export async function refreshPush(sb) {
  if (pushState() !== 'on') return;
  try {
    if (isNative) { await enableNative(sb); return; }
    const token = await fetchToken();
    if (!token) return;
    await sb.rpc('register_push_token', { p_token: token, p_platform: platform() });
    localStorage.setItem(TOKEN_KEY, token);
  } catch (e) { console.warn('push refresh', e); }
}

/** Sign-out on a shared device: forget the token so the next person does not get our pushes. */
export async function forgetPush(sb) { await disablePush(sb, { keepOff: false }); }
