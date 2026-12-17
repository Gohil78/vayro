// "Vayro Official": a read-only, verified chat that shows announcements
// (broadcasts) sent by the Vayro team from the admin panel.
// Broadcasts are plain text (not end-to-end encrypted) and one-way: nobody can
// reply, and the team never sees your chats.
import { CONFIG } from '../config.js';
import { h, icon, iconBtn, fmtDay, fmtTime } from './util.js';

export const OFFICIAL_ID = 'official';
export const officialName = () => `${CONFIG.APP_NAME} Official`;

/** Small verified tick shown next to the official name. */
export function verifiedBadge(size = 16) {
  return h('span', { class: 'verified', title: 'Verified · official account', 'aria-label': 'Verified' }, icon('check', size - 4));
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
    iconBtn('x', 'Dismiss', onDismiss, 'ob-x'));
}

/** Minimal "view" with the same surface the app expects from ChatView. */
export class OfficialView {
  constructor(app) {
    this.app = app;
    this.chat = { id: OFFICIAL_ID, is_group: false, official: true };
  }
  async mount(container) {
    const head = h('header', { class: 'chat-head glass' },
      iconBtn('back', 'Back', () => this.app.closeChat(), 'only-mobile'),
      h('div', { class: 'chat-head-id' }, officialAvatar(40),
        h('div', { class: 'chat-head-text' },
          h('div', { class: 'chat-title' }, officialName(), ' ', verifiedBadge(15)),
          h('div', { class: 'chat-status' }, 'Official announcements'))),
      h('div', { class: 'grow' }));
    this.listEl = h('div', { class: 'msg-list official-list', role: 'log', 'aria-label': 'Announcements' });
    this.scroller = h('div', { class: 'msg-scroll' },
      h('div', { class: 'e2e-pill' }, icon('shield', 13), ` Messages from the ${CONFIG.APP_NAME} team. They are not end-to-end encrypted. The team can't read your chats.`),
      this.listEl);
    const foot = h('div', { class: 'official-foot glass' }, icon('lock', 15), ` Only ${CONFIG.APP_NAME} can send messages here.`);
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
    if (!out.length) out.push(h('p', { class: 'muted center pad' }, 'No announcements yet.'));
    this.listEl.replaceChildren(...out);
    requestAnimationFrame(() => { if (this.scroller) this.scroller.scrollTop = this.scroller.scrollHeight; });
  }
  // ChatView-compatible no-ops (the app calls these on whatever view is open)
  onInsert() {} onUpdate() {} onReceipt() {} onReaction() {}
  addLocal() {} setProgress() {} markSent() {} markFailed() {} markQueued() {}
  destroy() { this.el?.remove(); this.el = this.listEl = this.scroller = null; }
}
