// Bridge to the Android app (Capacitor). Everything here is a no-op on the web.
// Plugins are reached through window.Capacitor.Plugins (no bundler needed):
//   VayroNative        our own plugin (MainActivity.java / VayroNativePlugin.java)
//   PushNotifications  @capacitor/push-notifications (FCM)
const Cap = window.Capacitor;
export const isNative = !!(Cap && typeof Cap.isNativePlatform === 'function' && Cap.isNativePlatform());
const plugin = (name) => (isNative && Cap.Plugins ? Cap.Plugins[name] || null : null);
export const Native = plugin('VayroNative');
export const PushPlugin = plugin('PushNotifications');

let active = true;
const listeners = new Set();
if (Native) {
  try {
    Native.addListener('appState', (e) => { active = !!e?.active; listeners.forEach((fn) => fn(active)); });
  } catch {}
}
/** True when the app is not on screen (web: tab hidden; Android: app minimized). */
export function appHidden() { return document.hidden || (isNative && !active); }
export function onAppState(fn) { listeners.add(fn); return () => listeners.delete(fn); }

export async function nativeInfo() {
  if (!Native) return null;
  try { return await Native.info(); } catch { return null; }
}

export function setNativeTheme(dark) { Native?.setBars({ dark }).catch?.(() => {}); }

export function nativeNotify(chat, title, body) {
  if (!Native) return false;
  Native.notify({ chat: chat || '', title, body }).catch?.(() => {});
  return true;
}

/** Muted / hidden chats for notifications shown by the native push service. */
export function nativeNotifyPrefs(muted, hidden) { Native?.setNotifyPrefs({ muted, hidden }).catch?.(() => {}); }

/** Keeps the app process (and the WebView) alive while big files transfer. */
let keepOn = false;
export function keepAlive(on, text = '') {
  if (!Native) return;
  if (!on && !keepOn) return;
  keepOn = on;
  Native.keepAlive({ on, text }).catch?.(() => {});
}

/** Chat to open when the app was launched from a notification. */
export function onOpenChat(fn) {
  if (!Native) return;
  try { Native.addListener('openChat', (e) => e?.chat && fn(e.chat)); } catch {}
  Native.getLaunchChat?.().then((r) => r?.chat && fn(r.chat)).catch?.(() => {});
}
