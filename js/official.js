// "Vayro Official": a read-only, verified chat that shows announcements
// (broadcasts) sent by the Vayro team from the admin panel.
// Broadcasts are plain text (not end-to-end encrypted) and one-way: nobody can
// reply, and the team never sees your chats.
import { t } from './i18n.js';
import { CONFIG } from '../config.js';
import { h, icon, iconBtn, fmtDay, fmtTime } from './util.js';

export const OFFICIAL_ID = 'official';
export const officialName = () => t('{app} Official', { app: CONFIG.APP_NAME });

/** Small verified tick shown next to the official name. */
// Same badge as the app (Material "verified", blue #53BDEB with a white
// check, like WhatsApp's): a scalloped seal, never a plain black circle.
const SEAL = 'M23 12l-2.44-2.79.34-3.69-3.61-.82-1.89-3.2L12 2.96 8.6 1.5 6.71 4.69 3.1 5.5l.34 3.7L1 12l2.44 2.79-.34 3.7 3.61.82L8.6 22.5l3.4-1.47 3.4 1.46 1.89-3.19 3.61-.82-.34-3.69L23 12z';
const CHECK = 'M10.09 16.72l-3.8-3.81 1.48-1.48 2.32 2.33 5.85-5.87 1.48 1.48-7.33 7.35z';
export function verifiedBadge(size = 16) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24'); svg.setAttribute('width', size); svg.setAttribute('height', size); svg.setAttribute('aria-hidden', 'true');
  const a = document.createElementNS(ns, 'path'); a.setAttribute('d', SEAL); a.setAttribute('class', 'vseal');
  const b = document.createElementNS(ns, 'path'); b.setAttribute('d', CHECK); b.setAttribute('class', 'vcheck');
  svg.append(a, b);
  return h('span', { class: 'verified', title: t('Verified · official account'), 'aria-label': t('Verified'), role: 'img' }, svg);
}

export function officialAvatar(size = 50) {
  return h('div', { class: 'avatar official-av', style: { width: size + 'px', height: size + 'px' } }, h('div', { class: 'logo-orb mini' }));
}

/** Banner on top of the chat list for the newest unread announcement. */
export function officialBanner(a, { onOpen, onDismiss }) {
  return h('div', { class: 'official-banner glass', role: 'status' },
    officialAvatar(34),
    h('button', { class: 'ob-body', type: 'button', onclick: onOpen },
      h('div', { class: 'ob-top' }, h('b', null, officialName()), verifiedBadge(15)),
      h('div', { class: 'ob-text' }, h('b', null, a.title + ' · '), a.body)),
    iconBtn('x', t('Dismiss'), onDismiss, 'ob-x'));
}

/** Minimal "view" with the same surface the app expects from ChatView. */
export class OfficialView {
  constructor(app) {
    this.app = app;
    this.chat = { id: OFFICIAL_ID, is_group: false, official: true };
  }
  async mount(container) {
    const head = h('header', { class: 'chat-head glass' },
      iconBtn('back', t('Back'), () => this.app.closeChat(), 'only-mobile'),
      h('div', { class: 'chat-head-id' }, officialAvatar(40),
        h('div', { class: 'chat-head-text' },
          h('div', { class: 'chat-title' }, officialName(), ' ', verifiedBadge(15)),
          h('div', { class: 'chat-status' }, t('Official announcements')))),
      h('div', { class: 'grow' }));
    this.listEl = h('div', { class: 'msg-list official-list', role: 'log', 'aria-label': t('Announcements') });
    this.scroller = h('div', { class: 'msg-scroll' },
      h('div', { class: 'e2e-pill' }, icon('shield', 13), ' ' + t('Messages from the {app} team. They are not end-to-end encrypted. The team can’t read your chats.', { app: CONFIG.APP_NAME })),
      this.listEl);
    const foot = h('div', { class: 'official-foot glass' }, icon('lock', 15), ' ' + t('Only {app} can send messages here.', { app: CONFIG.APP_NAME }));
    this.el = h('section', { class: 'chat-view official-view', 'aria-label': officialName() }, head, this.scroller, foot);
    container.replaceChildren(this.el);
    this.render();
    this.app.markAnnouncementsRead();
  }
  render() {
    if (!this.listEl) return;
    const list = [...(this.app.announcements || [])].sort((a, b) => new Date(a.created_at) - new Date(b.created_at));
    const out = []; let day = '';
    for (const a of list) {
      const d = fmtDay(a.created_at);
      if (d !== day) { day = d; out.push(h('div', { class: 'day-sep glass' }, d)); }
      out.push(h('div', { class: 'row them official-row' },
        h('div', { class: 'bubble official-bubble' },
          h('div', { class: 'sender official-sender' }, officialName(), ' ', verifiedBadge(14)),
          h('div', { class: 'official-title' }, a.title),
          h('div', { class: 'text' }, a.body),
          h('span', { class: 'meta' }, fmtTime(a.created_at)))));
    }
    if (!out.length) out.push(h('p', { class: 'muted center pad' }, t('No announcements yet.')));
    this.listEl.replaceChildren(...out);
    requestAnimationFrame(() => { if (this.scroller) this.scroller.scrollTop = this.scroller.scrollHeight; });
  }
  // ChatView-compatible no-ops (the app calls these on whatever view is open)
  onInsert() {} onUpdate() {} onReceipt() {} onReaction() {}
  addLocal() {} setProgress() {} markSent() {} markFailed() {} markQueued() {}
  destroy() { this.el?.remove(); this.el = this.listEl = this.scroller = null; }
}
