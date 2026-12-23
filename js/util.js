// Small DOM + formatting helpers shared by every screen.
import { t, locale } from './i18n.js';

export const $ = (s, r = document) => r.querySelector(s);
export const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));

export function h(tag, props, ...kids) {
  const e = document.createElement(tag);
  if (props) for (const [k, v] of Object.entries(props)) {
    if (v == null || v === false) continue;
    if (k === 'class') e.className = v;
    else if (k === 'style' && typeof v === 'object') Object.assign(e.style, v);
    else if (k === 'html') e.innerHTML = v;
    else if (k === 'dataset') Object.assign(e.dataset, v);
    else if (k.startsWith('on') && typeof v === 'function') e.addEventListener(k.slice(2).toLowerCase(), v);
    else if (k === 'value' || k === 'checked' || k === 'disabled' || k === 'srcObject') e[k] = v;
    else e.setAttribute(k, v === true ? '' : v);
  }
  for (const c of kids.flat(Infinity)) if (c != null && c !== false) e.append(c.nodeType ? c : String(c));
  return e;
}

// ---- icons (inline SVG, stroke style)
const P = {
  send: '<path d="M4 12l16-8-6 16-2.5-6.5z"/><path d="M11.5 13.5L20 4"/>',
  mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0014 0M12 18v3"/>',
  micOff: '<path d="M9 9v2a3 3 0 005.1 2.1M15 9.3V6a3 3 0 00-5.7-1.3"/><path d="M5 11a7 7 0 0011.4 5.4M19 11a7 7 0 01-.6 2.8M12 18v3M3 3l18 18"/>',
  clip: '<path d="M20 11.5l-8.2 8.2a5 5 0 01-7-7l8.5-8.5a3.3 3.3 0 014.7 4.7l-8.4 8.4a1.7 1.7 0 01-2.4-2.4l7.7-7.7"/>',
  smile: '<circle cx="12" cy="12" r="9"/><path d="M8.5 14.5a4.5 4.5 0 007 0M9 9.5h.01M15 9.5h.01"/>',
  phone: '<path d="M5 4h3l2 5-2.5 1.5a11 11 0 006 6L15 14l5 2v3a2 2 0 01-2 2A16 16 0 013 6a2 2 0 012-2"/>',
  phoneOff: '<path d="M10.7 13.3a11 11 0 003.3 2.2L15 14l5 2v3a2 2 0 01-2 2 16 16 0 01-9.5-4.5M6 13.6A16 16 0 013 6a2 2 0 012-2h3l2 5-2.5 1.5M3 21L21 3"/>',
  video: '<rect x="3" y="6" width="13" height="12" rx="3"/><path d="M16 10l5-3v10l-5-3"/>',
  videoOff: '<path d="M16 10l5-3v10l-5-3M13 6h0a3 3 0 013 3v4M16 16a3 3 0 01-3 2H6a3 3 0 01-3-3V9a3 3 0 012-2.8M3 3l18 18"/>',
  back: '<path d="M15 5l-7 7 7 7"/>',
  more: '<circle cx="12" cy="5" r="1.4"/><circle cx="12" cy="12" r="1.4"/><circle cx="12" cy="19" r="1.4"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-3.5-3.5"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  edit: '<path d="M4 20h4L19 9l-4-4L4 16z"/><path d="M13.5 6.5l4 4"/>',
  check: '<path d="M4 12.5l5 5L20 7"/>',
  userPlus: '<circle cx="10" cy="8" r="4"/><path d="M3 20a7 7 0 0114 0M19 8v6M16 11h6"/>',
  checks: '<path d="M2 12.5l5 5L17.5 7M12 16.5l1 1L23.5 7"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  reply: '<path d="M9 14L4 9l5-5"/><path d="M4 9h10a6 6 0 016 6v4"/>',
  trash: '<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>',
  copy: '<rect x="8" y="8" width="12" height="12" rx="2.5"/><path d="M16 8V6a2 2 0 00-2-2H6a2 2 0 00-2 2v8a2 2 0 002 2h2"/>',
  forward: '<path d="M15 14l5-5-5-5"/><path d="M20 9H10a6 6 0 00-6 6v4"/>',
  star: '<path d="M12 3.5l2.6 5.4 5.9.8-4.3 4.1 1 5.8-5.2-2.8-5.2 2.8 1-5.8-4.3-4.1 5.9-.8z"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5h.01"/>',
  x: '<path d="M6 6l12 12M18 6L6 18"/>',
  camera: '<path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/>',
  flip: '<path d="M4 12a8 8 0 0114-5.3L20 9M20 4v5h-5M20 12a8 8 0 01-14 5.3L4 15M4 20v-5h5"/>',
  speaker: '<path d="M4 9v6h4l5 4V5L8 9z"/><path d="M16.5 8.5a5 5 0 010 7M19 6a8.5 8.5 0 010 12"/>',
  image: '<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="9" cy="10" r="2"/><path d="M21 16l-5-5-8 8"/>',
  file: '<path d="M14 3H6v18h12V7z"/><path d="M14 3v4h4M9 13h6M9 17h4"/>',
  music: '<path d="M9 18V5l11-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="17" cy="16" r="3"/>',
  lock: '<rect x="5" y="11" width="14" height="10" rx="2.5"/><path d="M8 11V8a4 4 0 018 0v3"/>',
  shield: '<path d="M12 3l8 3v6c0 4.5-3.4 8-8 9-4.6-1-8-4.5-8-9V6z"/><path d="M8.5 12l2.5 2.5 4.5-5"/>',
  moon: '<path d="M20 14.5A8 8 0 019.5 4 8 8 0 1020 14.5z"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M2 12h2M20 12h2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
  logout: '<path d="M15 4h4v16h-4M10 8l-4 4 4 4M6 12h10"/>',
  download: '<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',
  user: '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0116 0"/>',
  users: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0113 0M16 4.6a3.5 3.5 0 010 6.8M18 14a6.5 6.5 0 013.5 6"/>',
  play: '<path d="M7 4.5v15l12-7.5z" fill="currentColor"/>',
  pause: '<path d="M7 4h3v16H7zM14 4h3v16h-3z" fill="currentColor"/>',
  stop: '<rect x="6" y="6" width="12" height="12" rx="2" fill="currentColor"/>',
  settings: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 00.3 1.8l.1.1a2 2 0 11-2.8 2.8l-.1-.1a1.7 1.7 0 00-1.8-.3 1.7 1.7 0 00-1 1.5V21a2 2 0 11-4 0v-.1a1.7 1.7 0 00-1.1-1.5 1.7 1.7 0 00-1.8.3l-.1.1a2 2 0 11-2.8-2.8l.1-.1a1.7 1.7 0 00.3-1.8 1.7 1.7 0 00-1.5-1H3a2 2 0 110-4h.1a1.7 1.7 0 001.5-1.1 1.7 1.7 0 00-.3-1.8l-.1-.1a2 2 0 112.8-2.8l.1.1a1.7 1.7 0 001.8.3H9a1.7 1.7 0 001-1.5V3a2 2 0 114 0v.1a1.7 1.7 0 001 1.5 1.7 1.7 0 001.8-.3l.1-.1a2 2 0 112.8 2.8l-.1.1a1.7 1.7 0 00-.3 1.8V9a1.7 1.7 0 001.5 1H21a2 2 0 110 4h-.1a1.7 1.7 0 00-1.5 1z"/>',
  chat: '<path d="M20 12a8 8 0 01-11.6 7.1L4 20l1-4.2A8 8 0 1120 12z"/>',
  chart: '<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>',
  dots: '<circle cx="5" cy="12" r="1.6" fill="currentColor"/><circle cx="12" cy="12" r="1.6" fill="currentColor"/><circle cx="19" cy="12" r="1.6" fill="currentColor"/>',
  updates: '<circle cx="12" cy="12" r="4.2"/><path d="M12 3a9 9 0 019 9M21 12a9 9 0 01-9 9M12 21a9 9 0 01-6.4-2.6M3.6 15.4A9 9 0 013 12M3.6 8.6A9 9 0 017 4.4"/>',
  pin: '<path d="M9 4h6l-1 5 3 3v2H7v-2l3-3z"/><path d="M12 14v6"/>',
  bellOff: '<path d="M8.6 4.6A6 6 0 0118 9c0 3 .8 5 2 6.5H9M6.2 6.6A6 6 0 006 9c0 3-.8 5-2 6.5h4M10 19a2 2 0 004 0M3 3l18 18"/>',
  bell: '<path d="M6 9a6 6 0 0112 0c0 3 .8 5 2 6.5H4C5.2 14 6 12 6 9zM10 19a2 2 0 004 0"/>',
  archive: '<rect x="3" y="4" width="18" height="4.5" rx="1.5"/><path d="M5 8.5V19a1.5 1.5 0 001.5 1.5h11A1.5 1.5 0 0019 19V8.5M10 12.5h4"/>',
  eyeOff: '<path d="M10.6 5.1A9.7 9.7 0 0112 5c5 0 8.5 4.5 9.5 7a13 13 0 01-2.7 3.8M6.6 6.6C4.4 8 3 10.2 2.5 12c1 2.5 4.5 7 9.5 7a9.6 9.6 0 005.4-1.6M9.9 9.9a3 3 0 004.2 4.2M3 3l18 18"/>',
  eye: '<path d="M2.5 12C3.5 9.5 7 5 12 5s8.5 4.5 9.5 7c-1 2.5-4.5 7-9.5 7s-8.5-4.5-9.5-7z"/><circle cx="12" cy="12" r="3"/>',
  ban: '<circle cx="12" cy="12" r="9"/><path d="M5.6 5.6l12.8 12.8"/>',
  flag: '<path d="M5 21V4M5 4h11l-2 4 2 4H5"/>',
  globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 010 18M12 3a14 14 0 000 18"/>',
  unread: '<path d="M20 12a8 8 0 01-11.6 7.1L4 20l1-4.2A8 8 0 1116 5.1"/><circle cx="19" cy="5" r="2.5" fill="currentColor"/>',
  callIn: '<path d="M5 4h3l2 5-2.5 1.5a11 11 0 006 6L15 14l5 2v3a2 2 0 01-2 2A16 16 0 013 6a2 2 0 012-2"/><path d="M15 3l-0 6h6M15 9l6-6"/>',
  callOut: '<path d="M5 4h3l2 5-2.5 1.5a11 11 0 006 6L15 14l5 2v3a2 2 0 01-2 2A16 16 0 013 6a2 2 0 012-2"/><path d="M21 9V3h-6M21 3l-6 6"/>',
  key: '<circle cx="8" cy="15" r="4"/><path d="M10.8 12.2L20 3M16 7l3 3M18 5l2 2"/>',
  share: '<path d="M12 3v12M7 8l5-5 5 5M5 13v6a2 2 0 002 2h10a2 2 0 002-2v-6"/>',
  heart: '<path d="M12 20s-7-4.4-9-9a4.8 4.8 0 019-3 4.8 4.8 0 019 3c-2 4.6-9 9-9 9z"/>',
  apps: '<rect x="4" y="4" width="6" height="6" rx="1.5"/><rect x="14" y="4" width="6" height="6" rx="1.5"/><rect x="4" y="14" width="6" height="6" rx="1.5"/><rect x="14" y="14" width="6" height="6" rx="1.5"/>',
  auto: '<circle cx="12" cy="12" r="9"/><path d="M12 3a9 9 0 000 18z" fill="currentColor"/>',
  palette: '<path d="M12 3a9 9 0 000 18c1.1 0 1.7-.8 1.7-1.7 0-.5-.2-.8-.5-1.2-.3-.3-.5-.7-.5-1.2 0-.9.8-1.7 1.7-1.7H16a5 5 0 005-5c0-4-4-7.2-9-7.2z"/><circle cx="7.5" cy="11.5" r="1" fill="currentColor"/><circle cx="10" cy="7.5" r="1" fill="currentColor"/><circle cx="14.5" cy="7.5" r="1" fill="currentColor"/><circle cx="17" cy="11.5" r="1" fill="currentColor"/>',
  wifiOff: '<path d="M3 3l18 18M8.5 16.5a5 5 0 017 0M5 12.5a10 10 0 015.2-2.7M19 12.5a10 10 0 00-2.1-1.6M2 8.8a15 15 0 015.5-3.2M22 8.8A15 15 0 0012 5c-.7 0-1.3 0-2 .1M12 20h.01"/>',
};
export function icon(name, size = 22, cls = '') {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24');
  s.setAttribute('width', size); s.setAttribute('height', size);
  s.setAttribute('fill', 'none'); s.setAttribute('stroke', 'currentColor');
  s.setAttribute('stroke-width', '1.9'); s.setAttribute('stroke-linecap', 'round'); s.setAttribute('stroke-linejoin', 'round');
  s.setAttribute('aria-hidden', 'true');
  if (cls) s.setAttribute('class', cls);
  s.innerHTML = P[name] || '';
  return s;
}
export const iconBtn = (name, label, onclick, cls = '') =>
  h('button', { class: 'icon-btn ' + cls, type: 'button', 'aria-label': label, title: label, onclick }, icon(name));

// ---- feedback
export function haptic(pattern = 8) { try { navigator.vibrate?.(pattern); } catch {} }

let toastEl;
export function toast(msg, ms = 2800) {
  if (!toastEl) { toastEl = h('div', { class: 'toast', role: 'status', 'aria-live': 'polite' }); document.body.append(toastEl); }
  toastEl.textContent = msg;
  toastEl.classList.add('show');
  clearTimeout(toastEl._t);
  toastEl._t = setTimeout(() => toastEl.classList.remove('show'), ms);
}

// ---- sheets / dialogs
export function sheet(content, { onClose, cls = '' } = {}) {
  const back = h('div', { class: 'sheet-back' });
  const panel = h('div', { class: 'sheet glass ' + cls, role: 'dialog', 'aria-modal': 'true' }, h('div', { class: 'sheet-grab' }), content);
  back.append(panel);
  const close = () => {
    back.classList.add('closing');
    document.removeEventListener('keydown', onKey);
    setTimeout(() => back.remove(), 180);
    onClose?.();
  };
  const onKey = (e) => { if (e.key === 'Escape') close(); };
  back.addEventListener('click', (e) => { if (e.target === back) close(); });
  document.addEventListener('keydown', onKey);
  document.body.append(back);
  requestAnimationFrame(() => back.classList.add('open'));
  const f = panel.querySelector('input,textarea,button:not(.icon-btn)');
  setTimeout(() => f?.focus?.({ preventScroll: true }), 60);
  return { close, panel };
}

export function confirmDialog({ title, text, ok = t('OK'), danger = false, input = null }) {
  return new Promise((resolve) => {
    let done = false;
    const inp = input ? h('input', { class: 'field', placeholder: input.placeholder || '', 'aria-label': input.label || title }) : null;
    const finish = (v) => { if (done) return; done = true; s.close(); resolve(v); };
    const okBtn = h('button', { class: 'btn ' + (danger ? 'danger' : 'primary'), onclick: () => {
      if (inp && input.match && inp.value.trim() !== input.match) { inp.classList.add('shake'); haptic([10, 40, 10]); setTimeout(() => inp.classList.remove('shake'), 400); return; }
      finish(inp ? inp.value : true);
    } }, ok);
    const s = sheet(h('div', { class: 'dialog' },
      h('h3', null, title), text ? h('p', { class: 'muted' }, text) : null, inp,
      h('div', { class: 'row-end' }, h('button', { class: 'btn ghost', onclick: () => finish(false) }, t('Cancel')), okBtn)),
      { onClose: () => { if (!done) { done = true; resolve(false); } } });
  });
}

// ---- formatting
const pad = (n) => String(n).padStart(2, '0');
export function fmtTime(d) {
  d = new Date(d);
  return d.toLocaleTimeString(locale(), { hour: 'numeric', minute: '2-digit' });
}
/** 0 = today, 1 = yesterday, n = days ago */
function daysAgo(d) {
  const t0 = new Date(); t0.setHours(0, 0, 0, 0);
  return Math.round((t0 - new Date(d).setHours(0, 0, 0, 0)) / 864e5);
}
export function fmtDay(d) {
  d = new Date(d);
  const diff = daysAgo(d);
  if (diff === 0) return t('Today');
  if (diff === 1) return t('Yesterday');
  if (diff < 7) return d.toLocaleDateString(locale(), { weekday: 'long' });
  return d.toLocaleDateString(locale(), { day: 'numeric', month: 'short', year: d.getFullYear() === new Date().getFullYear() ? undefined : 'numeric' });
}
export function fmtListTime(d) {
  const diff = daysAgo(d);
  return diff === 0 ? fmtTime(d) : diff === 1 ? t('Yesterday') : diff < 7 ? new Date(d).toLocaleDateString(locale(), { weekday: 'short' }) : new Date(d).toLocaleDateString(locale(), { day: 'numeric', month: 'short' });
}
export function fmtLastSeen(d) {
  if (!d) return '';
  const ms = Date.now() - new Date(d);
  if (ms < 60e3) return t('last seen just now');
  if (ms < 3600e3) return t('last seen {n} min ago', { n: Math.floor(ms / 60e3) });
  const diff = daysAgo(d);
  if (diff === 0) return t('last seen today at {time}', { time: fmtTime(d) });
  if (diff === 1) return t('last seen yesterday at {time}', { time: fmtTime(d) });
  return t('last seen {day} at {time}', { day: fmtDay(d), time: fmtTime(d) });
}
export function fmtFull(d) { return d ? new Date(d).toLocaleString(locale(), { dateStyle: 'medium', timeStyle: 'short' }) : '—'; }
export function fmtSize(n) {
  if (n == null) return '';
  if (n < 1024) return n + ' B';
  if (n < 1048576) return (n / 1024).toFixed(0) + ' KB';
  if (n < 1073741824) return (n / 1048576).toFixed(n < 10485760 ? 1 : 0) + ' MB';
  return (n / 1073741824).toFixed(n < 10737418240 ? 2 : 1) + ' GB';
}
export function fmtDur(s) { s = Math.max(0, Math.round(s || 0)); return `${Math.floor(s / 60)}:${pad(s % 60)}`; }

export const uuid = () => crypto.randomUUID();
export function debounce(fn, ms) { let t; const d = (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); }; d.cancel = () => clearTimeout(t); return d; }
export function throttle(fn, ms) { let last = 0; return (...a) => { const n = Date.now(); if (n - last >= ms) { last = n; fn(...a); } }; }

// ---- avatars
function hue(str) { let x = 0; for (const c of str || '?') x = (x * 31 + c.charCodeAt(0)) >>> 0; return x % 360; }
export function initials(name) {
  const p = (name || '?').trim().split(/\s+/);
  return ((p[0]?.[0] || '?') + (p.length > 1 ? p[p.length - 1][0] : '')).toUpperCase();
}
export function avatar(name, url, size = 44, extra = '') {
  const hh = hue(name);
  const el = h('div', { class: 'avatar ' + extra, style: { width: size + 'px', height: size + 'px', fontSize: Math.round(size * 0.38) + 'px',
    background: `hsl(${hh} 7% var(--av-l, 30%))` }, 'aria-hidden': 'true' }, initials(name));
  if (url) {
    const img = h('img', { src: url, alt: '', loading: 'lazy', decoding: 'async' });
    img.onerror = () => img.remove();
    el.append(img);
  }
  return el;
}

export function downloadBlob(blob, name) {
  const url = URL.createObjectURL(blob);
  const a = h('a', { href: url, download: name || 'file' });
  document.body.append(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 4000);
}

export const isTouch = () => matchMedia('(pointer: coarse)').matches;

/**
 * Small action menu: a popover next to the pointer on desktop, a bottom sheet
 * on touch screens. items: [icon, label, fn, cls?] (falsy entries are skipped).
 */
export function popMenu(items, { anchor = null, x = null, y = null, header = null } = {}) {
  const close = () => { menu.remove(); back.remove(); document.removeEventListener('keydown', esc); };
  const esc = (e) => { if (e.key === 'Escape') close(); };
  const menu = h('div', { class: 'msg-menu glass', role: 'menu' }, header,
    h('div', { class: 'menu-items' }, items.filter(Boolean).map(([ic, label, fn, cls]) =>
      h('button', { type: 'button', role: 'menuitem', class: cls || '', onclick: () => { close(); fn(); } }, icon(ic, 18), h('span', null, label)))));
  const back = h('div', { class: 'menu-back', onclick: close });
  document.addEventListener('keydown', esc);
  document.body.append(back, menu);
  const r = anchor?.getBoundingClientRect();
  if (!isTouch() && (r || x != null)) {
    const mw = menu.offsetWidth, mh = menu.offsetHeight;
    let left = x ?? r.left, top = y ?? r.bottom + 6;
    left = Math.max(8, Math.min(innerWidth - mw - 8, left));
    if (top + mh > innerHeight - 8) top = Math.max(8, (y ?? r.top) - mh - 6);
    Object.assign(menu.style, { left: left + 'px', top: top + 'px' });
  } else menu.classList.add('as-sheet');
  requestAnimationFrame(() => menu.classList.add('open'));
  return { close };
}

/** Long-press (touch / pen / mouse hold) + right-click on elements matching `sel` inside `root`. */
export function onLongPress(root, sel, fn, ms = 480) {
  let st = null;
  const cancel = () => { if (st) clearTimeout(st.t); st = null; };
  root.addEventListener('pointerdown', (e) => {
    const el = e.target.closest(sel); if (!el || e.button > 0) return;
    st = { el, x: e.clientX, y: e.clientY, t: setTimeout(() => { const s = st; st = null; if (!s) return; s.el.dataset.lp = '1'; setTimeout(() => delete s.el.dataset.lp, 600); haptic(12); fn(s.el, e.clientX, e.clientY); }, ms) };
  });
  root.addEventListener('pointermove', (e) => { if (st && (Math.abs(e.clientX - st.x) > 10 || Math.abs(e.clientY - st.y) > 10)) cancel(); });
  root.addEventListener('pointerup', cancel); root.addEventListener('pointercancel', cancel); root.addEventListener('pointerleave', cancel);
  root.addEventListener('contextmenu', (e) => { const el = e.target.closest(sel); if (!el) return; e.preventDefault(); cancel(); fn(el, e.clientX, e.clientY); });
  // the click that ends a long-press must not also open the item
  root.addEventListener('click', (e) => { const el = e.target.closest(sel); if (el?.dataset.lp) { e.preventDefault(); e.stopPropagation(); delete el.dataset.lp; } }, true);
}
