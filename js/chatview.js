// One open conversation: windowed message list, composer, menus, media,
// typing indicator and presence. destroy() releases everything it created.
import { CONFIG } from '../config.js';
import { t } from './i18n.js';
import { chOpts } from './supa.js';
import { h, icon, iconBtn, toast, haptic, sheet, confirmDialog, fmtTime, fmtDay, fmtLastSeen, fmtFull, fmtSize, fmtDur, avatar, downloadBlob, throttle, debounce, isTouch, popMenu } from './util.js';
import { draftKey, sealText, openText } from './crypto.js';
import { emojiPicker, QUICK, pushRecent } from './emoji.js';
import { flagsForChat, flagSet, outboxAll } from './store.js';
import { ringAvatar, openStatusOf } from './status.js';
import { saveMsgs, loadMsgs } from './offline.js';
import { fetchMedia, compressImage, videoInfo, audioDuration, kindOf, startRecording, recorderSupported, MAX_BYTES } from './media.js';

const MAX_DOM = 300;      // keep at most this many messages in the DOM
const TRIM_TO = 180;
const EDIT_WINDOW = 2 * 60 * 1000;

export class ChatView {
  constructor(app, chat) {
    this.app = app;
    this.chat = chat;
    this.msgs = new Map();
    this.list = [];          // ids in time order
    this.hasMore = true;
    this.loading = false;
    this.flags = new Map();
    this.typing = new Map(); // uid → timeout
    this.timers = new Set();
    this.replyTo = null;
    this.editing = null;
    this.alive = true;
  }

  // ------------------------------------------------------------ mount
  async mount(container) {
    const c = this.chat;
    this.title = h('div', { class: 'chat-title' }, this.app.chatName(c));
    this.status = h('div', { class: 'chat-status' }, c.is_group ? t('{n} members', { n: c.member_count }) : '');
    const peer = c.peer_id ? this.app.profiles.get(c.peer_id) : null;
    const head = h('header', { class: 'chat-head glass' },
      iconBtn('back', t('Back'), () => this.app.closeChat(), 'only-mobile'),
      h('button', { class: 'chat-head-id', type: 'button', onclick: () => this.openInfo() },
        this.headAv = this.headAvatar(),
        h('div', { class: 'chat-head-text' }, this.title, this.status)),
      h('div', { class: 'grow' }),
      c.is_group ? null : iconBtn('video', t('Video call'), () => this.app.calls.start(c.peer_id, true)),
      c.is_group ? null : iconBtn('phone', t('Voice call'), () => this.app.calls.start(c.peer_id, false)),
      iconBtn('more', t('Chat options'), (e) => this.chatMenu(e.currentTarget)));

    this.notice = h('div', { class: 'chat-notice', hidden: true });
    this.sentinel = h('div', { class: 'top-sentinel' }, h('span', { class: 'spinner' }));
    this.listEl = h('div', { class: 'msg-list', role: 'log', 'aria-live': 'polite', 'aria-label': t('Messages') }, this.sentinel);
    this.scroller = h('div', { class: 'msg-scroll' }, h('div', { class: 'e2e-pill' }, icon('lock', 13), ' ' + t('Messages and calls are end-to-end encrypted. Tap the name for the safety number.')), this.listEl);
    this.jump = h('button', { class: 'jump-btn glass', type: 'button', hidden: true, 'aria-label': t('Scroll to latest'), onclick: () => this.scrollBottom(true) }, icon('back', 20, 'rot-270'));
    this.draftEl = h('div', { class: 'row them draft-row', hidden: true, 'aria-live': 'off' }, h('div', { class: 'bubble draft-bubble' }, h('div', { class: 'text' })));
    this.scroller.append(this.draftEl);
    this.composer = this.buildComposer();
    this.blockBar = h('button', { class: 'block-bar glass', type: 'button', hidden: true, onclick: () => this.app.toggleBlock(this.chat.peer_id) }, icon('ban', 16), ' ', t('You blocked this contact. Tap to unblock.'));
    this.el = h('section', { class: 'chat-view', 'aria-label': t('Conversation with {name}', { name: this.app.chatName(c) }) }, head, this.notice, this.scroller, this.jump, this.blockBar, this.composer);
    container.replaceChildren(this.el);

    // observers
    this.topIO = new IntersectionObserver((es) => { if (es.some((e) => e.isIntersecting)) this.loadOlder(); }, { root: this.scroller, rootMargin: '400px 0px 0px 0px' });
    this.mediaIO = new IntersectionObserver((es) => es.forEach((e) => {
      if (!e.isIntersecting) return;
      this.mediaIO.unobserve(e.target);
      const m = this.msgs.get(e.target.dataset.mid);
      if (m) this.loadMedia(m, e.target, false);
    }), { root: this.scroller, rootMargin: '300px 0px' });
    this.stick = true;
    this.resizeObs = new ResizeObserver(() => { if (this.stick && this.scroller) this.scroller.scrollTop = this.scroller.scrollHeight; });
    this.resizeObs.observe(this.listEl);
    this.scroller.addEventListener('scroll', () => { this.stick = this.atBottom(40); }, { passive: true });
    this.onScroll = throttle(() => {
      const near = this.atBottom();
      this.jump.hidden = near;
      if (near) this.app.markRead(this.chat.id);
    }, 150);
    this.scroller.addEventListener('scroll', this.onScroll, { passive: true });
    this.bindGestures();

    // local flags (starred / deleted-for-me)
    for (const f of await flagsForChat(c.id)) this.flags.set(f.id, f);

    await this.loadInitial();
    if (!this.alive) return;
    this.topIO.observe(this.sentinel);
    this.joinRealtime(peer);
    this.checkKeyChange();
    this.refreshBlocked();
  }

  /** Header photo: with the status ring when they have one (1:1 chats). */
  headAvatar() {
    const c = this.chat;
    if (c.is_group) return avatar(c.title, null, 40);
    return h('span', { class: 'head-av', onclick: (e) => { if (openStatusOf(this.app, c.peer_id)) e.stopPropagation(); } }, ringAvatar(this.app, c.peer_id, this.app.chatName(c), 40));
  }
  refreshHeadAvatar() {
    if (!this.headAv?.isConnected) return;
    const n = this.headAvatar(); this.headAv.replaceWith(n); this.headAv = n;
  }

  openInfo() { if (this.chat.is_group) this.showMembers(); else this.app.openProfile(this.chat.peer_id, this.chat.id); }
  blocked() { return !this.chat.is_group && !!this.app.prefs?.isBlocked(this.chat.peer_id); }
  refreshBlocked() {
    if (!this.blockBar) return;
    const b = this.blocked();
    this.blockBar.hidden = !b; this.composer.hidden = b;
    if (b) this.hideDraft();
  }

  destroy() {
    this.alive = false;
    this.topIO?.disconnect(); this.mediaIO?.disconnect(); this.resizeObs?.disconnect();
    this.scroller?.removeEventListener('scroll', this.onScroll);
    clearTimeout(this.draftTimer);
    for (const tm of this.timers) clearTimeout(tm);
    for (const tm of this.typing.values()) clearTimeout(tm);
    this.recorder?.cancel?.();
    if (this.chatCh) this.app.sb.removeChannel(this.chatCh);
    if (this.presCh) this.app.sb.removeChannel(this.presCh);
    for (const m of this.msgs.values()) this.releaseMsg(m);
    if (this.app.audioOwner?.view === this) this.app.stopAudio();
    this.msgs.clear(); this.list = []; this.flags.clear(); this.typing.clear();
    this.el?.remove();
    this.composerRO?.disconnect();
    this.el = this.listEl = this.scroller = null;
  }

  releaseMsg(m) {
    for (const u of m.urls || []) URL.revokeObjectURL(u);
    m.urls = [];
    if (m.el) { m.el.querySelectorAll('[data-mid]').forEach((x) => this.mediaIO?.unobserve(x)); m.el.remove(); m.el = null; }
  }

  later(fn, ms) { const tm = setTimeout(() => { this.timers.delete(tm); fn(); }, ms); this.timers.add(tm); return tm; }

  // ------------------------------------------------------------ realtime (typing + presence)
  joinRealtime(peer) {
    const sb = this.app.sb;
    this.chatCh = sb.channel('chat:' + this.chat.id, chOpts())
      .on('broadcast', { event: 'typing' }, ({ payload }) => this.onTyping(payload))
      .on('broadcast', { event: 'draft' }, ({ payload }) => this.onDraft(payload).catch(() => {}))
      .subscribe();
    this.sendTyping = throttle(() => { if (!this.blocked()) this.chatCh?.send({ type: 'broadcast', event: 'typing', payload: { uid: this.app.me.id } }).catch?.(() => {}); }, 2500);
    this.sendDraft = trailing(() => this.pushDraft().catch(() => {}), 150);
    if (!this.chat.is_group && this.chat.peer_id) {
      this.peerOnline = false;
      this.lastSeen = peer?.last_seen;
      this.presCh = sb.channel('presence:' + this.chat.peer_id, chOpts())
        .on('presence', { event: 'sync' }, () => {
          const online = Object.keys(this.presCh.presenceState() || {}).length > 0;
          if (this.peerOnline && !online) this.lastSeen = new Date().toISOString();
          this.peerOnline = online; this.renderStatus();
        })
        .subscribe();
    }
    this.renderStatus();
  }

  // ---- live typing preview (1:1): the other person sees the text as it is
  // typed, as a faded bubble. Encrypted (see crypto.draftKey), never stored.
  async draftKeyFor(peerKid, peerPub) {
    return draftKey(this.app.priv, peerPub, this.chat.id, `${this.app.kid}|${peerKid}|${this.chat.id}`);
  }
  async pushDraft() {
    if (this.chat.is_group || !this.chatCh || this.blocked()) return;
    const text = this.editing ? '' : (this.input?.value || '').slice(0, 2000);
    if (text === this.lastDraft) return;
    this.lastDraft = text;
    const peer = (await this.app.members(this.chat.id)).find((m) => m.uid !== this.app.me.id);
    if (!peer?.pub) return;
    const base = { uid: this.app.me.id, kid: this.app.kid, to: peer.kid };
    const payload = text.trim() ? { ...base, ...(await sealText(await this.draftKeyFor(peer.kid, peer.pub), text)) } : { ...base, clear: true };
    this.chatCh?.send({ type: 'broadcast', event: 'draft', payload }).catch?.(() => {});
  }
  /** Tell the other side to remove my draft bubble (message sent, or I left the box). */
  hideMyDraft() {
    if (this.chat.is_group || !this.lastDraft) return;
    this.lastDraft = '';
    this.app.members(this.chat.id).then((ms) => {
      const peer = ms.find((m) => m.uid !== this.app.me.id);
      if (peer) this.chatCh?.send({ type: 'broadcast', event: 'draft', payload: { uid: this.app.me.id, kid: this.app.kid, to: peer.kid, clear: true } }).catch?.(() => {});
    }).catch(() => {});
  }
  async onDraft(p) {
    if (!p?.uid || p.uid === this.app.me.id || p.uid !== this.chat.peer_id || this.blocked()) return;
    if (p.to && p.to !== this.app.kid) return;   // encrypted for another device of mine
    if (p.clear) return this.hideDraft();
    await this.app.prefetchKeys([p.kid]);
    const pub = this.app.pubs.get(p.kid)?.pub; if (!pub) return;
    const text = await openText(await this.draftKeyFor(p.kid, pub), p.iv, p.c);
    this.onTyping({ uid: p.uid });
    this.showDraft(text);
  }
  showDraft(text) {
    if (!this.draftEl) return;
    const stick = this.atBottom(80);
    this.draftEl.querySelector('.text').textContent = text;
    this.draftEl.hidden = false;
    if (stick) this.scroller.scrollTop = this.scroller.scrollHeight;
    clearTimeout(this.draftTimer);
    this.draftTimer = setTimeout(() => this.hideDraft(), 6000);
  }
  hideDraft() { clearTimeout(this.draftTimer); if (this.draftEl) { this.draftEl.hidden = true; this.draftEl.querySelector('.text').textContent = ''; } }

  onTyping({ uid }) {
    if (!uid || uid === this.app.me.id) return;
    clearTimeout(this.typing.get(uid));
    this.typing.set(uid, setTimeout(() => { this.typing.delete(uid); this.renderStatus(); }, 4000));
    this.renderStatus();
  }

  renderStatus() {
    if (!this.status) return;
    const net = this.app.netText?.() || '';
    if (net) { this.status.classList.remove('online', 'typing'); this.status.textContent = net; return; }
    const typers = [...this.typing.keys()];
    this.status.classList.toggle('typing', typers.length > 0);
    if (typers.length) {
      this.status.classList.remove('online');
      this.status.replaceChildren(h('span', { class: 'dots' }, h('i'), h('i'), h('i')),
        this.chat.is_group ? ' ' + t('{names} typing…', { names: typers.map((u) => this.app.nameOf(u).split(' ')[0]).join(', ') }) : ' ' + t('typing…'));
      return;
    }
    if (this.chat.is_group) { this.status.textContent = t('{n} members · tap for info', { n: this.chat.member_count }); return; }
    this.status.classList.toggle('online', !!this.peerOnline);
    this.status.textContent = this.peerOnline ? t('online') : fmtLastSeen(this.lastSeen);
  }

  checkKeyChange() {
    if (this.chat.is_group) return;
    const p = this.app.profiles.get(this.chat.peer_id);
    if (!p?.current_key_id) { this.showNotice(t('{name} hasn’t set up encryption on any device yet. Messages can be sent once they open {app}.', { name: this.app.nameOf(this.chat.peer_id), app: CONFIG.APP_NAME })); return; }
    const k = 'hush.kid.' + this.chat.peer_id;
    const prev = localStorage.getItem(k);
    if (prev && prev !== p.current_key_id) this.showNotice(t('{name}’s security code changed — they probably reinstalled or logged in on a new device. Check the safety number.', { name: this.app.nameOf(this.chat.peer_id) }));
    localStorage.setItem(k, p.current_key_id);
  }
  showNotice(msg) { this.notice.hidden = false; this.notice.replaceChildren(icon('shield', 16), h('span', null, msg), iconBtn('x', t('Dismiss'), () => { this.notice.hidden = true; })); }

  // ------------------------------------------------------------ loading
  async fetchPage(before) {
    let q = this.app.sb.from('messages').select('*').eq('chat_id', this.chat.id);
    const cleared = this.app.prefs?.clearedAt(this.chat.id);
    if (cleared) q = q.gt('created_at', cleared);
    if (before) q = q.lt('created_at', before);
    const { data, error } = await q.order('created_at', { ascending: false }).limit(CONFIG.PAGE_SIZE);
    if (error) throw error;
    return (data || []).reverse();
  }

  async hydrate(rows) {
    await this.app.prefetchKeys(rows.map((r) => r.sender_kid));
    const out = [];
    for (const row of rows) {
      const d = await this.app.decrypt(row);
      out.push({ row, payload: d.payload, err: d.err, deleted: d.deleted, receipts: new Map(), reactions: new Map(), urls: [] });
    }
    const ids = rows.map((r) => r.id);
    const mine = rows.filter((r) => r.sender_id === this.app.me.id).map((r) => r.id);
    const [rc, rx] = await Promise.all([this.app.inChunks('receipts', 'message_id', mine), this.app.inChunks('reactions', 'message_id', ids)]);
    const byId = new Map(out.map((m) => [m.row.id, m]));
    for (const r of rc) byId.get(r.message_id)?.receipts.set(r.user_id, r);
    for (const r of rx) byId.get(r.message_id)?.reactions.set(r.user_id, r.emoji);
    return out;
  }

  async loadInitial() {
    this.loading = true;
    try {
      let ms = null;
      if (this.app.netState !== 'offline') {
        try {
          const rows = await this.fetchPage(null);
          if (!this.alive) return;
          this.hasMore = rows.length >= CONFIG.PAGE_SIZE;
          ms = await this.hydrate(rows);
        } catch (e) { console.warn('load messages', e); this.app.noteError?.(e); }
      }
      if (!this.alive) return;
      const fromCache = !ms;
      if (fromCache) {
        // Offline or the server failed: show what this browser saved last time.
        ms = await loadMsgs(this.app.me.id, this.chat.id);
        if (!this.alive) return;
        this.hasMore = false;
        if (!ms.length && this.app.netState !== 'offline') throw new Error('load failed');
      }
      // queued (offline) messages for this chat
      for (const item of (await outboxAll()).filter((i) => i.chatId === this.chat.id)) {
        if (ms.some((m) => m.row.id === item.id)) continue;
        const row = { ...item.row, created_at: item.at };
        const d = await this.app.decrypt(row);
        ms.push({ row, payload: d.payload, err: d.err, receipts: new Map(), reactions: new Map(), urls: [], pending: !item.failed, queued: !item.failed, failed: !!item.failed });
      }
      const unread = this.chat.unread || 0;
      this.appendMany(ms, unread);
      this.scrollBottom(false);
      if (!fromCache) { this.app.markRead(this.chat.id); this.saveSoon(); }
      else if (!ms.length) this.listEl.append(h('div', { class: 'sys' }, t('You are offline — showing nothing cached yet.')));
    } catch (e) {
      console.warn(e);
      if (this.alive) this.listEl.append(h('div', { class: 'sys' }, this.app.netState === 'offline' ? t('You are offline — showing nothing cached yet.') : t('Could not load messages.')));
    } finally {
      this.loading = false;
      if (this.sentinel) this.sentinel.hidden = !this.hasMore;
    }
  }

  async loadOlder() {
    if (this.loading || !this.hasMore || !this.alive) return;
    const first = this.msgs.get(this.list[0]);
    if (!first) return;
    this.loading = true;
    try {
      const rows = await this.fetchPage(first.row.created_at);
      if (!this.alive) return;
      this.hasMore = rows.length >= CONFIG.PAGE_SIZE;
      const ms = (await this.hydrate(rows)).filter((m) => !this.msgs.has(m.row.id));
      if (!this.alive || !ms.length) return;
      const before = this.scroller.scrollHeight, top = this.scroller.scrollTop; this.stick = false;
      const frag = document.createDocumentFragment();
      let prev = null;
      for (const m of ms) { this.msgs.set(m.row.id, m); frag.append(...this.rowsFor(m, prev)); prev = m; }
      // drop the old first day separator if the day continues
      const firstSep = this.sentinel.nextElementSibling;
      if (firstSep?.classList.contains('day-sep') && firstSep.dataset.day === fmtDay(prev.row.created_at)) firstSep.remove();
      this.sentinel.after(frag);
      this.list = [...ms.map((m) => m.row.id), ...this.list];
      this.scroller.scrollTop = top + (this.scroller.scrollHeight - before);
    } catch (e) { console.warn(e); }
    finally {
      this.loading = false;
      if (this.sentinel) this.sentinel.hidden = !this.hasMore;
    }
  }

  // Windowing: when many messages are in the DOM and the user is at the
  // bottom, drop the oldest ones (they reload on scroll-up).
  trim() {
    if (this.list.length <= MAX_DOM || !this.atBottom()) return;
    const drop = this.list.splice(0, this.list.length - TRIM_TO);
    for (const id of drop) { const m = this.msgs.get(id); if (m) { this.releaseMsg(m); this.msgs.delete(id); } }
    while (this.sentinel.nextElementSibling && !this.sentinel.nextElementSibling.classList.contains('row')) this.sentinel.nextElementSibling.remove();
    const firstM = this.msgs.get(this.list[0]);
    if (firstM?.el) firstM.el.before(this.daySep(firstM.row.created_at));
    this.hasMore = true; this.sentinel.hidden = false;
  }

  /** Keep this chat's newest messages in the offline cache (debounced). */
  saveSoon = debounce(() => {
    if (!this.alive || !this.app.me) return;
    saveMsgs(this.app.me.id, this.chat.id, this.list.map((id) => this.msgs.get(id)).filter(Boolean));
  }, 1500);

  appendMany(ms, unreadCount = 0) {
    const frag = document.createDocumentFragment();
    let prev = this.msgs.get(this.list[this.list.length - 1]) || null;
    const firstUnreadIdx = unreadCount ? Math.max(0, ms.filter((m) => m.row.sender_id !== this.app.me.id).length - unreadCount) : -1;
    let theirs = 0;
    for (const m of ms) {
      this.msgs.set(m.row.id, m);
      this.list.push(m.row.id);
      const rows = this.rowsFor(m, prev);
      if (m.row.sender_id !== this.app.me.id) {
        if (theirs === firstUnreadIdx && unreadCount) rows.unshift(h('div', { class: 'unread-sep' }, t('{n} unread message(s)', { n: unreadCount })));
        theirs++;
      }
      frag.append(...rows);
      prev = m;
    }
    this.listEl.append(frag);
    if (!this.loading) this.saveSoon();
  }

  daySep(ts) { const d = fmtDay(ts); return h('div', { class: 'day-sep', dataset: { day: d } }, h('span', null, d)); }

  rowsFor(m, prev) {
    const out = [];
    if (!prev || fmtDay(prev.row.created_at) !== fmtDay(m.row.created_at)) out.push(this.daySep(m.row.created_at));
    m.el = this.renderRow(m, prev);
    out.push(m.el);
    return out;
  }

  // ------------------------------------------------------------ realtime events from app
  async onInsert(row) {
    if (this.msgs.has(row.id)) { const m = this.msgs.get(row.id); if (m.pending) this.markSent(row.id, row); return; }
    const [m] = await this.hydrate([row]);
    if (!this.alive || this.msgs.has(row.id)) return;
    const stick = this.atBottom() || row.sender_id === this.app.me.id;
    this.appendMany([m]);
    if (row.sender_id !== this.app.me.id) { this.typing.delete(row.sender_id); this.renderStatus(); this.hideDraft(); }
    if (stick) { this.scrollBottom(true); this.trim(); }
    else this.jump.hidden = false;
  }

  async onUpdate(row) {
    const m = this.msgs.get(row.id); if (!m) return;
    const merged = { ...m.row, ...row };   // keep columns the realtime payload left out
    const d = await this.app.decrypt(merged);
    m.row = merged; m.payload = d.payload; m.err = d.err; m.deleted = d.deleted;
    if (m.deleted) m.reactions.clear();
    this.rerender(m);
  }

  onReceipt(rec) {
    const m = this.msgs.get(rec.message_id); if (!m || m.row.sender_id !== this.app.me.id) return;
    m.receipts.set(rec.user_id, rec);
    const tk = m.el?.querySelector('.ticks'); if (tk) tk.replaceWith(this.ticks(m));
  }

  onReaction(type, rec) {
    const m = this.msgs.get(rec.message_id); if (!m) return;
    if (type === 'DELETE') m.reactions.delete(rec.user_id); else m.reactions.set(rec.user_id, rec.emoji);
    this.renderReactions(m);
  }

  rerender(m) {
    if (!m.el) return;
    const idx = this.list.indexOf(m.row.id);
    const prev = idx > 0 ? this.msgs.get(this.list[idx - 1]) : null;
    for (const u of m.urls) URL.revokeObjectURL(u);
    m.urls = [];
    m.el.querySelectorAll('[data-mid]').forEach((x) => this.mediaIO.unobserve(x));
    const n = this.renderRow(m, prev);
    m.el.replaceWith(n); m.el = n;
    this.saveSoon();
  }

  // ------------------------------------------------------------ local send lifecycle (called by app.send)
  addLocal(row, payload) {
    const m = { row, payload, receipts: new Map(), reactions: new Map(), urls: [], pending: true, progress: row.media_size ? 0 : null };
    this.appendMany([m]);
    this.scrollBottom(true);
    this.trim();
  }
  setProgress(id, p) {
    const m = this.msgs.get(id); if (!m) return;
    m.progress = p;
    const el = m.el?.querySelector('.progress');
    if (el) { el.style.setProperty('--p', p); el.querySelector('b').textContent = Math.round(p * 100) + '%'; }
  }
  markSent(id, serverRow) {
    const m = this.msgs.get(id); if (!m) return;
    m.pending = false; m.queued = false; m.progress = null;
    if (serverRow) m.row = { ...m.row, ...serverRow };
    this.rerender(m);
  }
  markQueued(id) { const m = this.msgs.get(id); if (!m) return; m.pending = true; m.queued = true; m.failed = false; m.progress = null; this.rerender(m); }
  /** Not sent (server refused). The bubble stays with a Retry option; it never vanishes. */
  markFailed(id) { const m = this.msgs.get(id); if (!m) return; m.pending = false; m.queued = false; m.failed = true; m.progress = null; this.rerender(m); }
  removeLocal(id) {
    const m = this.msgs.get(id); if (!m) return;
    this.releaseMsg(m); this.msgs.delete(id); this.list = this.list.filter((x) => x !== id);
  }

  // ------------------------------------------------------------ rendering
  renderRow(m, prev) {
    const mine = m.row.sender_id === this.app.me.id;
    const hidden = this.flags.get(m.row.id)?.hidden;
    const groupStart = !prev || prev.row.sender_id !== m.row.sender_id || (new Date(m.row.created_at) - new Date(prev.row.created_at) > 5 * 60e3);
    const row = h('div', { class: `row ${mine ? 'me' : 'them'} ${groupStart ? 'start' : ''} ${m.pending ? 'pending' : ''}`, dataset: { id: m.row.id } });
    if (hidden) { row.classList.add('hidden-row'); return row; }
    const bubble = h('div', { class: 'bubble', tabindex: '0' });
    row.append(h('div', { class: 'swipe-hint', 'aria-hidden': 'true' }, icon('reply', 18)), bubble);

    if (this.chat.is_group && !mine && groupStart) bubble.append(h('div', { class: 'sender', style: { color: `hsl(${this.app.hueOf(m.row.sender_id)} 70% var(--name-l))` } }, this.app.nameOf(m.row.sender_id)));

    if (m.deleted || m.row.deleted_at) {
      bubble.classList.add('deleted', 'inline-meta');
      bubble.append(h('span', { class: 'del-text' }, icon('trash', 14), mine ? ' ' + t('You deleted this message') : ' ' + t('This message was deleted'), this.metaSpace(m, mine)), this.meta(m, mine));
      return row;
    }
    if (m.err) {
      bubble.classList.add('locked', 'inline-meta');
      bubble.append(h('span', { class: 'del-text' }, icon('lock', 14),
        m.err === 'otherdevice' || m.err === 'nokey' ? ' ' + t('Sent before this device was set up — it can’t be decrypted here.') : ' ' + t('This message could not be decrypted.'), this.metaSpace(m, mine)), this.meta(m, mine));
      return row;
    }
    const p = m.payload || {};
    // Group notices ("Ravi added Mira", "Mira left"): a small centred line.
    const sys = p.sys && typeof p.sys.a === 'string' ? this.app.groupNoticeText?.(p.sys, m.row.sender_id) : '';
    if (sys) {
      row.className = 'row sys-row'; row.replaceChildren(h('div', { class: 'sys-line' }, sys));
      return row;
    }
    if (p.fw) bubble.append(h('div', { class: 'fw' }, icon('forward', 13), ' Forwarded'));
    if (p.rq) {
      bubble.append(h('button', { class: 'quote', type: 'button', dataset: { act: 'goto', target: m.row.reply_to || '' } },
        h('b', null, p.rq.s || ''), h('span', null, p.rq.t || '')));
    }
    if (p.m) bubble.append(this.renderMedia(m));
    if (p.t) {
      const jumbo = /^\p{Extended_Pictographic}{1,3}$/u.test(p.t.trim());
      // WhatsApp style: the bubble is as wide as its text and the time sits on
      // the last line when it fits (an invisible copy of the time keeps room
      // for it at the end of the text; the visible time is drawn over it).
      const inline = !jumbo;
      bubble.append(h('div', { class: 'text' + (jumbo ? ' jumbo' : '') }, linkify(p.t), inline ? this.metaSpace(m, mine) : null));
      if (inline) bubble.classList.add('inline-meta');
    }
    if (p.m && !p.t && (m.row.kind === 'image' || m.row.kind === 'video')) bubble.classList.add('media-only');
    bubble.append(this.meta(m, mine));
    if (m.failed) {
      bubble.classList.add('failed');
      row.append(h('button', { class: 'fail-note', type: 'button', dataset: { act: 'failed' } }, icon('info', 13), ' ', t('Not sent. Tap to resend.')));
    }
    if (this.flags.get(m.row.id)?.star) bubble.classList.add('starred');
    this.renderReactions(m, row);
    return row;
  }

  /** Invisible copy of the time at the end of the text (keeps room for the real one). */
  metaSpace(m, mine) { const el = this.meta(m, mine); el.className = 'meta meta-space'; el.setAttribute('aria-hidden', 'true'); return el; }

  meta(m, mine) {
    const dead = !!(m.deleted || m.row.deleted_at);
    return h('span', { class: 'meta' },
      !dead && this.flags.get(m.row.id)?.star ? icon('star', 11, 'star-ic') : null,
      !dead && m.row.edited_at ? h('span', { class: 'edited' }, 'edited') : null,
      h('time', { datetime: m.row.created_at }, fmtTime(m.row.created_at)),
      mine && !m.row.deleted_at ? this.ticks(m) : null);
  }

  ticks(m) {
    if (m.failed) return h('span', { class: 'ticks failed', title: t('Not sent. Tap to resend.'), dataset: { act: 'failed' }, role: 'button' }, icon('info', 14));
    if (m.pending) return h('span', { class: 'ticks', title: m.queued ? t('Waiting for network') : t('Sending') }, icon('clock', 13));
    const recips = Math.max(0, (this.chat.member_count || 2) - 1);
    const rs = [...m.receipts.values()];
    const all = (k) => rs.length >= recips && rs.length > 0 && rs.every((r) => r[k]);
    if (all('read_at')) return h('span', { class: 'ticks read', title: t('Read') }, icon('checks', 15));
    if (all('delivered_at')) return h('span', { class: 'ticks', title: t('Delivered') }, icon('checks', 15));
    return h('span', { class: 'ticks', title: t('Sent') }, icon('check', 14));
  }

  renderReactions(m, rowEl = m.el) {
    if (!rowEl) return;
    rowEl.querySelector('.reactions')?.remove();
    if (!m.reactions.size) return;
    const counts = new Map();
    for (const e of m.reactions.values()) counts.set(e, (counts.get(e) || 0) + 1);
    const mineE = m.reactions.get(this.app.me.id);
    rowEl.append(h('button', { class: 'reactions', type: 'button', dataset: { act: 'reactinfo' }, 'aria-label': t('Reactions') },
      [...counts].map(([e, n]) => h('span', { class: e === mineE ? 'mine' : '' }, e, n > 1 ? h('small', null, n) : null))));
  }

  renderMedia(m) {
    const p = m.payload.m, kind = m.row.kind;
    if (p.p2p && this.app.p2p) return this.app.p2p.bubble(m);
    const progress = m.progress != null ? h('div', { class: 'progress', style: { '--p': m.progress } }, h('b', null, Math.round(m.progress * 100) + '%')) : null;
    if (kind === 'image' || kind === 'video') {
      const ratio = p.w && p.h ? Math.max(0.5, Math.min(1.8, p.w / p.h)) : 1.33;
      const box = h('div', { class: 'media ' + kind, style: { aspectRatio: String(ratio), backgroundImage: p.th ? `url("${p.th}")` : '' }, dataset: { mid: m.row.id, act: 'media' } },
        kind === 'video' ? h('span', { class: 'badge' }, icon('play', 14), ' ', p.dur ? fmtDur(p.dur) : t('Video')) : null, progress);
      this.queueMedia(m, box, p);
      return box;
    }
    if (kind === 'voice' || kind === 'audio') {
      const bars = (p.wave && p.wave.length ? p.wave : Array(40).fill(6)).map((v) => h('i', { style: { height: (8 + v) + '%' } }));
      const el = h('div', { class: 'audio ' + kind, dataset: { mid: m.row.id } },
        h('button', { class: 'play', type: 'button', dataset: { act: 'play' }, 'aria-label': t('Play') }, icon('play', 18)),
        h('div', { class: 'wave-wrap' }, kind === 'audio' ? h('div', { class: 'fname' }, icon('music', 13), ' ', p.name || t('Audio')) : null,
          h('div', { class: 'wave', style: { '--p': 0 } }, bars)),
        h('span', { class: 'dur' }, fmtDur(p.dur)), progress);
      return el;
    }
    // document
    return h('div', { class: 'doc', dataset: { mid: m.row.id } },
      h('div', { class: 'doc-ic' }, icon('file', 22), h('small', null, (p.name || '').split('.').pop().slice(0, 4).toUpperCase())),
      h('div', { class: 'doc-txt' }, h('b', null, p.name || t('Document')), h('small', null, fmtSize(p.size))),
      progress || h('button', { class: 'icon-btn', type: 'button', dataset: { act: 'doc' }, 'aria-label': t('Download') }, icon('download', 20)));
  }

  queueMedia(m, box, p) {
    const auto = (p.size || 0) <= CONFIG.AUTO_DOWNLOAD_MB * 1048576 || m.row.sender_id === this.app.me.id;
    if (m.row.kind === 'image' && auto) this.mediaIO.observe(box);
    else if (m.row.kind === 'video') this.mediaIO.observe(box); // only checks the local cache unless tapped
    else box.append(h('span', { class: 'dl' }, icon('download', 16), ' ', fmtSize(p.size)));
  }

  async loadMedia(m, box, userAction) {
    if (box.dataset.loaded) return;
    const kind = m.row.kind, p = m.payload.m;
    const autoVideo = kind === 'video' && !userAction && !(p.size <= CONFIG.AUTO_DOWNLOAD_MB * 1048576);
    try {
      if (autoVideo) {
        const { mediaGet } = await import('./store.js');
        const cached = await mediaGet(m.row.id);
        if (!cached) { if (!box.querySelector('.dl')) box.append(h('span', { class: 'dl' }, icon('download', 16), ' ', fmtSize(p.size))); return; }
        return this.showMedia(m, box, cached);
      }
      box.classList.add('loading');
      const blob = await fetchMedia(this.app, m);
      if (!this.alive || !box.isConnected) return;
      this.showMedia(m, box, blob);
    } catch (e) {
      box.classList.remove('loading');
      box.querySelector('.dl')?.remove();
      box.append(h('span', { class: 'dl err' }, e.message === 'expired' ? t('Media no longer available') : t('Tap to retry')));
    }
  }

  showMedia(m, box, blob) {
    const url = URL.createObjectURL(blob); m.urls.push(url);
    box.dataset.loaded = '1'; box.classList.remove('loading');
    box.querySelector('.dl')?.remove();
    if (m.row.kind === 'image') {
      const img = h('img', { src: url, alt: m.payload.t || t('Photo'), decoding: 'async' });
      img.onload = () => box.classList.add('ready');
      box.prepend(img);
    } else {
      box.querySelector('.badge')?.remove();
      box.prepend(h('video', { src: url, controls: true, playsinline: true, preload: 'metadata' }));
      box.classList.add('ready');
    }
  }

  // ------------------------------------------------------------ gestures (delegated: one set of listeners)
  bindGestures() {
    const L = this.listEl;
    let st = null;
    const cancel = () => { if (st) { clearTimeout(st.timer); if (st.row) { st.row.style.transform = ''; st.row.classList.remove('swiping'); } } st = null; };
    L.addEventListener('pointerdown', (e) => {
      const row = e.target.closest('.row'); if (!row || e.button > 0 || e.target.closest('video,audio,.quote,button')) return;
      st = { row, x: e.clientX, y: e.clientY, dx: 0, id: row.dataset.id, touch: e.pointerType !== 'mouse' };
      st.timer = setTimeout(() => { if (st && Math.abs(st.dx) < 8) { const r = st.row; const id = st.id; cancel(); haptic(12); this.openMenu(id, r.querySelector('.bubble')); } }, 430);
    });
    L.addEventListener('pointermove', (e) => {
      if (!st) return;
      const dx = e.clientX - st.x, dy = e.clientY - st.y;
      if (Math.abs(dy) > 12 && Math.abs(dy) > Math.abs(dx)) return cancel();
      st.dx = dx;
      if (Math.abs(dx) > 8) clearTimeout(st.timer);
      if (st.touch && dx > 0) {
        const d = Math.min(80, dx * 0.6);
        st.row.classList.add('swiping');
        st.row.style.transform = `translateX(${d}px)`;
        st.row.style.setProperty('--sw', Math.min(1, d / 56));
        if (d >= 56 && !st.fired) { st.fired = true; haptic(10); }
      }
    });
    const up = () => { if (st?.fired) { const id = st.id; cancel(); this.startReply(id); } else cancel(); };
    L.addEventListener('pointerup', up); L.addEventListener('pointercancel', cancel); L.addEventListener('pointerleave', cancel);
    L.addEventListener('contextmenu', (e) => {
      const row = e.target.closest('.row'); if (!row) return;
      if (e.target.closest('video')) return;
      e.preventDefault(); cancel(); this.openMenu(row.dataset.id, row.querySelector('.bubble'), e.clientX, e.clientY);
    });
    L.addEventListener('keydown', (e) => {
      if ((e.key === 'Enter' || e.key === 'ContextMenu') && e.target.classList.contains('bubble')) { e.preventDefault(); this.openMenu(e.target.closest('.row').dataset.id, e.target); }
    });
    L.addEventListener('click', (e) => {
      const a = e.target.closest('[data-act]');
      if (!a) {
        const fb = e.target.closest('.bubble.failed');
        if (fb && !getSelection()?.toString()) this.openMenu(fb.closest('.row').dataset.id, fb);
        return;
      }
      const row = a.closest('.row'); const m = row && this.msgs.get(row.dataset.id); if (!m) return;
      const act = a.dataset.act;
      if (act === 'goto') this.gotoMsg(a.dataset.target);
      else if (act === 'media') {
        if (a.dataset.loaded) { if (m.row.kind === 'image') this.lightbox(m, a.querySelector('img')?.src); }
        else this.loadMedia(m, a, true);
      } else if (act === 'play') this.playAudio(m, a.closest('.audio'));
      else if (act === 'doc') this.openDoc(m, a);
      else if (act === 'reactinfo') this.reactionInfo(m);
      else if (act === 'failed' && m.failed) this.openMenu(m.row.id, row.querySelector('.bubble'));
    });
  }

  gotoMsg(id) {
    const m = this.msgs.get(id);
    if (!m?.el) return toast(t('The original message is further up'));
    m.el.scrollIntoView({ behavior: 'smooth', block: 'center' });
    m.el.classList.add('flash'); this.later(() => m.el?.classList.remove('flash'), 1400);
  }

  lightbox(m, src) {
    if (!src) return;
    const s = sheet(h('div', { class: 'lightbox-inner' }, h('img', { src, alt: m.payload.t || t('Photo') }), m.payload.t ? h('p', null, m.payload.t) : null,
      h('div', { class: 'row-end' },
        h('button', { class: 'btn ghost', onclick: async () => downloadBlob(await fetchMedia(this.app, m), 'hush-photo.jpg') }, icon('download', 18), ' Save'),
        h('button', { class: 'btn primary', onclick: () => s.close() }, t('Close')))), { cls: 'lightbox' });
  }

  async playAudio(m, el) {
    const app = this.app;
    if (app.audioOwner?.id === m.row.id) { app.toggleAudio(); return; }
    try {
      el.classList.add('loading');
      const blob = await fetchMedia(app, m);
      el.classList.remove('loading');
      if (!this.alive) return;
      const url = URL.createObjectURL(blob); m.urls.push(url);
      const wave = el.querySelector('.wave'), btn = el.querySelector('.play'), dur = el.querySelector('.dur'), bars = [...wave.children];
      app.playAudio({ id: m.row.id, view: this, url,
        onTime: (t, d) => { const k = d ? Math.round((t / d) * bars.length) : 0; bars.forEach((b, i) => b.classList.toggle('on', i < k)); dur.textContent = fmtDur(t || d); },
        onState: (playing) => { btn.replaceChildren(icon(playing ? 'pause' : 'play', 18)); el.classList.toggle('playing', playing); },
        onEnd: () => { bars.forEach((b) => b.classList.remove('on')); dur.textContent = fmtDur(m.payload.m.dur); } });
      wave.onclick = (e) => { const r = wave.getBoundingClientRect(); app.seekAudio((e.clientX - r.left) / r.width); };
    } catch (e) { el.classList.remove('loading'); toast(e.message === 'expired' ? t('This media is no longer available') : t('Could not load audio')); }
  }

  async openDoc(m, btn) {
    btn.disabled = true;
    try { downloadBlob(await fetchMedia(this.app, m), m.payload.m.name); }
    catch (e) { toast(e.message === 'expired' ? t('This file is no longer available') : t('Download failed')); }
    finally { btn.disabled = false; }
  }

  // ------------------------------------------------------------ message menu
  openMenu(id, anchor, x, y) {
    const m = this.msgs.get(id); if (!m || m.el?.classList.contains('hidden-row')) return;
    const mine = m.row.sender_id === this.app.me.id;
    const dead = !!(m.row.deleted_at || m.err);
    const p = m.payload || {};
    const canEdit = mine && !dead && m.row.kind === 'text' && !m.pending && (Date.now() - new Date(m.row.created_at) < EDIT_WINDOW);
    const star = this.flags.get(id)?.star;
    const close = () => { menu.remove(); back.remove(); anchor?.classList.remove('lifted'); };
    const act = (fn) => () => { close(); fn(); };
    const items = [
      !dead && !m.pending && ['reply', t('Reply'), act(() => this.startReply(id))],
      !dead && p.t && ['copy', t('Copy'), act(() => navigator.clipboard?.writeText(p.t).then(() => toast(t('Copied')), () => toast(t('Copy not allowed'))))],
      canEdit && ['edit', t('Edit'), act(() => this.startEdit(id))],
      !dead && !m.pending && ['forward', t('Forward'), act(() => this.app.forward(m))],
      !dead && ['star', star ? t('Unstar') : t('Star'), act(() => this.toggleStar(m))],
      mine && !m.pending && ['info', t('Info'), act(() => this.info(m))],
      ['trash', t('Delete for me'), act(() => this.deleteForMe(m))],
      mine && !m.row.deleted_at && !m.pending && ['trash', t('Delete for everyone'), act(() => this.unsend(m)), 'danger'],
    ].filter(Boolean);
    const react = !dead && !m.pending ? h('div', { class: 'react-bar' },
      QUICK.map((e) => h('button', { type: 'button', class: m.reactions.get(this.app.me.id) === e ? 'on' : '', 'aria-label': t('React ') + e, onclick: act(() => this.react(m, e)) }, e)),
      h('button', { type: 'button', class: 'more-emoji', 'aria-label': t('More reactions'), onclick: act(() => {
        const s = sheet(emojiPicker((e) => { s.close(); this.react(m, e); }));
      }) }, icon('plus', 18))) : null;
    if (m.failed) items.splice(0, items.length, ['send', t('Resend'), act(() => this.app.retry(id))], ['trash', t('Delete'), act(() => this.app.discard(id)), 'danger']);
    const menu = h('div', { class: 'msg-menu glass', role: 'menu' }, m.failed ? null : react,
      h('div', { class: 'menu-items' }, items.map(([ic, label, fn, cls]) => h('button', { type: 'button', role: 'menuitem', class: cls || '', onclick: fn }, icon(ic, 18), h('span', null, label)))));
    const back = h('div', { class: 'menu-back', onclick: close });
    document.addEventListener('keydown', function esc(e) { if (e.key === 'Escape') { close(); document.removeEventListener('keydown', esc); } });
    document.body.append(back, menu);
    anchor?.classList.add('lifted');
    // position near the bubble (desktop) or as a bottom sheet (mobile)
    const r = anchor?.getBoundingClientRect();
    if (!isTouch() && r) {
      const mw = menu.offsetWidth, mh = menu.offsetHeight;
      let left = x ?? (mine ? r.right - mw : r.left), top = y ?? r.bottom + 6;
      left = Math.max(8, Math.min(innerWidth - mw - 8, left));
      if (top + mh > innerHeight - 8) top = Math.max(8, (y ?? r.top) - mh - 6);
      Object.assign(menu.style, { left: left + 'px', top: top + 'px' });
    } else menu.classList.add('as-sheet');
    requestAnimationFrame(() => menu.classList.add('open'));
    menu.querySelector('button')?.focus({ preventScroll: true });
  }

  async react(m, e) {
    haptic(8); pushRecent(e);
    const me = this.app.me.id;
    const same = m.reactions.get(me) === e;
    if (same) m.reactions.delete(me); else m.reactions.set(me, e);
    this.renderReactions(m);
    const tbl = this.app.sb.from('reactions');
    const { error } = same
      ? await tbl.delete().eq('message_id', m.row.id).eq('user_id', me)
      : await tbl.upsert({ message_id: m.row.id, user_id: me, chat_id: this.chat.id, emoji: e });
    if (error) toast(t('Could not save reaction'));
  }

  reactionInfo(m) {
    sheet(h('div', { class: 'dialog' }, h('h3', null, t('Reactions')),
      h('div', { class: 'list' }, [...m.reactions].map(([uid, e]) => h('div', { class: 'list-item' }, avatar(this.app.nameOf(uid), this.app.avatarUrl(this.app.profiles.get(uid)), 36),
        h('div', { class: 'grow' }, uid === this.app.me.id ? 'You' : this.app.nameOf(uid)), h('span', { class: 'big-emoji' }, e))))));
  }

  async toggleStar(m) {
    const cur = this.flags.get(m.row.id);
    const f = await flagSet(m.row.id, this.chat.id, { star: !cur?.star, snippet: (m.payload?.t || mediaLabel(m.row.kind)).slice(0, 120), at: m.row.created_at, sender: m.row.sender_id });
    if (f.star || f.hidden) this.flags.set(m.row.id, f); else this.flags.delete(m.row.id);
    toast(f.star ? t('Starred') : t('Unstarred')); haptic();
    this.rerender(m);
  }

  async deleteForMe(m) {
    const f = await flagSet(m.row.id, this.chat.id, { hidden: true, at: m.row.created_at });
    this.flags.set(m.row.id, f);
    this.rerender(m); haptic(); toast(t('Deleted for you'));
  }

  async unsend(m) {
    const ok = await confirmDialog({ title: t('Delete for everyone?'), text: t('Everyone in this chat will see “This message was deleted”.'), ok: t('Delete'), danger: true });
    if (!ok) return;
    const { error } = await this.app.sb.from('messages').update({ deleted_at: new Date().toISOString() }).eq('id', m.row.id).select().single();
    if (error) return toast(t('Could not delete: {e}', { e: error.message }));
    if (m.row.media_path) this.app.purgeMedia([{ message_id: m.row.id, media_path: m.row.media_path }]);
    m.row = { ...m.row, deleted_at: new Date().toISOString(), ciphertext: '' }; m.deleted = true; m.reactions.clear();
    this.rerender(m); haptic(12);
  }

  info(m) {
    const rows = [...m.receipts.values()];
    const members = rows.length ? rows : [];
    sheet(h('div', { class: 'dialog' }, h('h3', null, t('Message info')),
      h('div', { class: 'info-bubble' }, m.payload?.t || mediaLabel(m.row.kind)),
      h('div', { class: 'kv' }, h('span', null, t('Sent')), h('b', null, fmtFull(m.row.created_at))),
      m.row.edited_at ? h('div', { class: 'kv' }, h('span', null, t('Edited')), h('b', null, fmtFull(m.row.edited_at))) : null,
      members.length ? members.map((r) => h('div', { class: 'info-rec' },
        h('div', { class: 'info-name' }, avatar(this.app.nameOf(r.user_id), this.app.avatarUrl(this.app.profiles.get(r.user_id)), 30), this.app.nameOf(r.user_id)),
        h('div', { class: 'kv' }, h('span', null, icon('checks', 14), ' Delivered'), h('b', null, fmtFull(r.delivered_at))),
        h('div', { class: 'kv' }, h('span', { class: 'read-c' }, icon('checks', 14), ' Read'), h('b', null, fmtFull(r.read_at))))) : h('p', { class: 'muted' }, t('Not delivered yet.'))));
  }

  // ------------------------------------------------------------ composer
  buildComposer() {
    const ta = this.input = h('textarea', { class: 'composer-input', rows: 1, placeholder: t('Message'), 'aria-label': t('Message'), enterkeyhint: 'send' });
    const sendBtn = h('button', { class: 'send-btn', type: 'button', 'aria-label': t('Send') }, icon('mic', 22));
    this.banner = h('div', { class: 'composer-banner', hidden: true });
    const fileIn = h('input', { type: 'file', hidden: true, multiple: true });
    const pickFiles = (accept, capture) => { fileIn.accept = accept; capture ? fileIn.setAttribute('capture', capture) : fileIn.removeAttribute('capture'); fileIn.click(); };
    fileIn.onchange = () => { const fs = [...fileIn.files]; fileIn.value = ''; if (fs.length) this.previewFiles(fs); };
    const grow = () => { ta.style.height = 'auto'; ta.style.height = Math.min(140, ta.scrollHeight) + 'px'; };
    const refresh = () => { const has = ta.value.trim().length > 0 || this.editing; sendBtn.replaceChildren(icon(has ? (this.editing ? 'check' : 'send') : 'mic', 22)); sendBtn.classList.toggle('is-send', !!has); sendBtn.setAttribute('aria-label', has ? t('Send') : t('Record voice note')); };
    ta.addEventListener('input', () => { grow(); refresh(); if (ta.value) this.sendTyping?.(); this.sendDraft?.(); });
    ta.addEventListener('blur', () => { if (this.lastDraft) this.hideMyDraft(); });
    ta.addEventListener('focus', () => { if (ta.value) this.sendDraft?.(); });
    ta.addEventListener('keydown', (e) => {
      if (e.key === 'Enter' && !e.shiftKey && !isTouch()) { e.preventDefault(); this.submit(); }
      if (e.key === 'Escape') this.clearBanner();
    });
    ta.addEventListener('paste', (e) => { const fs = [...(e.clipboardData?.files || [])]; if (fs.length) { e.preventDefault(); this.previewFiles(fs); } });
    sendBtn.onclick = () => { if (ta.value.trim() || this.editing) this.submit(); else this.record(); };
    this.refreshSend = () => { grow(); refresh(); };
    const emojiBtn = iconBtn('smile', t('Emoji'), () => {
      if (this.emojiOpen) { this.emojiOpen.remove(); this.emojiOpen = null; return; }
      this.emojiOpen = h('div', { class: 'composer-emoji glass' }, emojiPicker((e) => {
        const s = ta.selectionStart ?? ta.value.length; ta.value = ta.value.slice(0, s) + e + ta.value.slice(ta.selectionEnd ?? s);
        ta.selectionStart = ta.selectionEnd = s + e.length; this.refreshSend(); haptic(4);
      }));
      this.composerWrap.prepend(this.emojiOpen);
    });
    const attach = iconBtn('clip', t('Attach'), () => {
      const s = sheet(h('div', { class: 'attach-grid' },
        attachItem('image', t('Photo & video'), 'grad-a', () => { s.close(); pickFiles('image/*,video/*'); }),
        attachItem('camera', t('Camera'), 'grad-b', () => { s.close(); pickFiles('image/*', 'environment'); }),
        attachItem('music', t('Audio'), 'grad-c', () => { s.close(); pickFiles('audio/*'); }),
        attachItem('file', t('Document'), 'grad-d', () => { s.close(); pickFiles('*/*'); })));
    });
    this.recBar = h('div', { class: 'rec-bar', hidden: true });
    // WhatsApp (iOS) layout: round +, pill text box with the emoji button inside,
    // camera, round green mic / send. The bar floats over the chat (no solid background).
    attach.classList.add('c-round', 'c-plus'); attach.replaceChildren(icon('plus', 22));
    emojiBtn.classList.add('c-emoji');
    const cam = iconBtn('camera', t('Camera'), () => pickFiles('image/*', 'environment'));
    cam.classList.add('c-cam');
    const row = h('div', { class: 'composer-row' }, attach, h('div', { class: 'composer-pill' }, ta, emojiBtn), cam, sendBtn);
    const syncCam = () => { cam.hidden = !!(ta.value.trim() || this.editing); attach.hidden = !!this.editing; };
    ta.addEventListener('input', syncCam);
    const prevRefresh = this.refreshSend; this.refreshSend = () => { prevRefresh(); syncCam(); };
    this.composerWrap = h('footer', { class: 'composer' }, this.banner, this.recBar, row, fileIn);
    // keep room under the last message for the floating bar
    if (self.ResizeObserver) {
      this.composerRO = new ResizeObserver(() => { if (this.el) this.el.style.setProperty('--composer-h', this.composerWrap.offsetHeight + 'px'); });
      this.composerRO.observe(this.composerWrap);
    }
    // drag & drop on desktop
    this.composerWrap.addEventListener('dragover', (e) => e.preventDefault());
    return this.composerWrap;
  }

  clearBanner() {
    this.replyTo = null;
    if (this.editing) { this.editing = null; this.input.value = ''; }
    this.banner.hidden = true; this.banner.replaceChildren();
    this.refreshSend();
  }

  startReply(id) {
    const m = this.msgs.get(id); if (!m || m.row.deleted_at || m.err || m.pending || m.failed) return;
    this.editing = null;
    this.replyTo = m;
    this.banner.hidden = false;
    this.banner.replaceChildren(icon('reply', 16), h('div', { class: 'grow' }, h('b', null, m.row.sender_id === this.app.me.id ? 'You' : this.app.nameOf(m.row.sender_id)), h('span', null, snippet(m))), iconBtn('x', t('Cancel reply'), () => this.clearBanner()));
    this.input.focus();
  }

  startEdit(id) {
    const m = this.msgs.get(id); if (!m) return;
    this.replyTo = null; this.editing = m;
    this.banner.hidden = false;
    this.banner.replaceChildren(icon('edit', 16), h('div', { class: 'grow' }, h('b', null, t('Edit message')), h('span', null, t('You can edit for 2 minutes after sending'))), iconBtn('x', t('Cancel edit'), () => this.clearBanner()));
    this.input.value = m.payload.t; this.refreshSend(); this.input.focus();
  }

  async submit() {
    const text = this.input.value.trim();
    if (this.editing) {
      const m = this.editing;
      if (!text) return toast(t('Message cannot be empty'));
      if (Date.now() - new Date(m.row.created_at) >= EDIT_WINDOW) { this.clearBanner(); return toast(t('The 2-minute edit window has passed')); }
      if (text !== m.payload.t) {
        const ok = await this.app.edit(this.chat.id, m, text);
        if (ok) { m.row = ok; m.payload = { ...m.payload, t: text }; this.rerender(m); }
      }
      this.editing = null; this.input.value = ''; this.clearBanner(); return;
    }
    if (!text) return;
    haptic(6);
    const payload = { t: text, rq: this.replyTo ? { s: this.replyTo.row.sender_id === this.app.me.id ? 'You' : this.app.nameOf(this.replyTo.row.sender_id), t: snippet(this.replyTo) } : null };
    const replyId = this.replyTo?.row.id || null;
    this.input.value = ''; this.clearBanner(); this.emojiOpen?.remove(); this.emojiOpen = null;
    this.hideMyDraft();
    this.app.send(this.chat.id, 'text', payload, { replyTo: replyId });
  }

  previewFiles(files) {
    // ≤ MAX_UPLOAD_MB → encrypted upload to Supabase storage (as before).
    // Bigger → sent directly phone-to-phone (WebRTC), no size limit, 1:1 chats only.
    const small = files.filter((f) => f.size <= MAX_BYTES);
    let big = files.filter((f) => f.size > MAX_BYTES);
    if (big.length && (this.chat.is_group || !this.chat.peer_id)) { toast(t('Files over {n} MB can only be sent in one-to-one chats', { n: CONFIG.MAX_UPLOAD_MB }), 4500); big = []; }
    if (big.length && !window.RTCPeerConnection) { toast(t('This browser cannot send big files')); big = []; }
    if (big.length && this.blocked()) big = [];
    const ok = [...small, ...big];
    if (!ok.length) return;
    const urls = [];
    const cap = h('input', { class: 'field', placeholder: t('Add a caption…'), 'aria-label': t('Caption') });
    const thumbs = ok.map((f) => {
      const k = kindOf(f);
      if (f.size <= MAX_BYTES && (k === 'image' || k === 'video')) { const u = URL.createObjectURL(f); urls.push(u); return k === 'image' ? h('img', { src: u, alt: '' }) : h('video', { src: u, muted: true }); }
      return h('div', { class: 'doc small' }, icon(k === 'audio' ? 'music' : 'file', 20), h('span', null, f.name), h('small', null, fmtSize(f.size)));
    });
    const s = sheet(h('div', { class: 'dialog' }, h('h3', null, ok.length > 1 ? t('Send {n} files', { n: ok.length }) : t('Send 1 file')),
      h('div', { class: 'preview-strip' }, thumbs), cap,
      big.length ? h('p', { class: 'small muted' }, icon('info', 13), ' ', t('Files over {n} MB go directly to {name}’s phone (no upload, no size limit). They start as soon as you are both online; Vayro can stay in the background.', { n: CONFIG.MAX_UPLOAD_MB, name: this.app.nameOf(this.chat.peer_id) })) : null,
      h('div', { class: 'row-end' }, h('button', { class: 'btn ghost', onclick: () => s.close() }, t('Cancel')),
        h('button', { class: 'btn primary', onclick: async () => {
          s.close();
          const caption = cap.value.trim();
          if (small.length) await this.sendFiles(small, caption);
          for (const [i, f] of big.entries()) await this.app.p2p.send(this.chat.id, this.chat.peer_id, f, !small.length && i === 0 ? caption : '');
        } }, icon('send', 18), ' ', t('Send')))),
    { onClose: () => urls.forEach((u) => URL.revokeObjectURL(u)) });
  }

  async sendFiles(files, caption) {
    for (const [i, f] of files.entries()) {
      try {
        const kind = kindOf(f);
        const cap = i === 0 ? caption : '';
        let blob = f, meta = { name: f.name, mime: f.type || 'application/octet-stream' };
        if (kind === 'image') { const c = await compressImage(f); blob = c.blob; Object.assign(meta, { w: c.w, h: c.h, th: c.th, mime: blob.type || 'image/jpeg' }); }
        else if (kind === 'video') Object.assign(meta, await videoInfo(f));
        else if (kind === 'audio') meta.dur = await audioDuration(f);
        await this.app.send(this.chat.id, kind, { t: cap, m: meta }, { blob });
      } catch (e) { console.warn(e); toast(t('Could not send {name}', { name: f.name })); }
    }
  }

  async record() {
    if (!recorderSupported()) return toast(t('Voice notes need HTTPS and microphone access'));
    if (this.recorder) return;
    const time = h('span', { class: 'rec-time' }, '0:00');
    const lv = h('div', { class: 'rec-wave' });
    this.recBar.hidden = false;
    this.recBar.replaceChildren(h('span', { class: 'rec-dot' }), time, lv,
      iconBtn('trash', t('Cancel recording'), () => { this.recorder?.cancel(); this.recorder = null; this.recBar.hidden = true; haptic(10); }),
      h('button', { class: 'send-btn is-send', type: 'button', 'aria-label': t('Send voice note'), onclick: async () => {
        const r = this.recorder; this.recorder = null; this.recBar.hidden = true;
        const { blob, dur, wave } = await r.stop();
        if (dur < 0.7) return toast(t('Hold on — that was too short'));
        this.app.send(this.chat.id, 'voice', { t: '', m: { name: 'voice-note', mime: blob.type, dur, wave } }, { blob });
      } }, icon('send', 22)));
    try {
      this.recorder = await startRecording((lvl, sec) => {
        time.textContent = fmtDur(sec);
        const bar = h('i', { style: { height: Math.max(8, lvl * 100) + '%' } });
        lv.append(bar); if (lv.children.length > 60) lv.firstChild.remove();
        if (sec > 15 * 60) this.recBar.querySelector('.send-btn')?.click();
      });
      haptic(15);
    } catch (e) {
      this.recBar.hidden = true; this.recorder = null;
      toast(e.name === 'NotAllowedError' ? t('Microphone permission denied') : t('Could not start recording'));
    }
  }

  // ------------------------------------------------------------ chat menu, encryption screen
  chatMenu(anchor) {
    const c = this.chat, app = this.app;
    const muted = app.prefs?.isMuted(c.id);
    popMenu([
      [c.is_group ? 'users' : 'user', c.is_group ? t('Group info') : t('View contact'), () => this.openInfo()],
      ['search', t('Search'), () => this.openSearch()],
      [muted ? 'bell' : 'bellOff', muted ? t('Unmute') : t('Mute'), () => app.muteChat(c)],
      ['star', t('Starred messages'), () => app.showStarred(c.id)],
      ['shield', t('Encryption & safety number'), () => this.showEncryption()],
      ['eyeOff', app.prefs?.isHidden(c.id) ? t('Unhide chat') : t('Hide chat'), () => (app.prefs?.isHidden(c.id) ? app.setPref(c, { hidden: false }, t('Chat is visible again')) : app.hideChat(c))],
      !c.is_group && ['ban', this.blocked() ? t('Unblock') : t('Block'), () => app.toggleBlock(c.peer_id)],
      ['x', t('Clear chat'), () => app.clearChat(c), 'danger'],
    ], { anchor });
  }

  // ---- message search (messages are end-to-end encrypted, so the search
  // runs on this device over the newest ~1500 messages of the chat)
  openSearch() {
    if (this.searchBar) { this.searchBar.querySelector('input').focus(); return; }
    const inp = h('input', { class: 'search', type: 'search', placeholder: t('Search messages'), 'aria-label': t('Search messages'), enterkeyhint: 'search' });
    const results = h('div', { class: 'search-results glass', hidden: true });
    const close = () => { this.searchBar?.remove(); results.remove(); this.searchBar = null; };
    this.searchBar = h('div', { class: 'chat-search glass' }, icon('search', 18), inp, iconBtn('x', t('Close'), close));
    const run = debounce(async () => {
      const q = inp.value.trim().toLowerCase();
      if (q.length < 2) { results.hidden = true; return; }
      results.hidden = false; results.replaceChildren(h('div', { class: 'pad center' }, h('span', { class: 'spinner' })));
      const found = await this.searchMessages(q);
      if (!this.alive || inp.value.trim().toLowerCase() !== q) return;
      results.replaceChildren(...(found.length ? found.map(({ row, text }) => h('button', { class: 'list-item', type: 'button', onclick: () => { close(); this.jumpTo(row.id); } },
        h('div', { class: 'grow' }, h('b', null, row.sender_id === this.app.me.id ? t('You') : this.app.nameOf(row.sender_id)), h('small', { class: 'muted block ellip' }, text.slice(0, 120))),
        h('small', { class: 'muted' }, fmtDay(row.created_at)))) : [h('p', { class: 'muted pad' }, t('No messages found'))]));
    }, 300);
    inp.addEventListener('input', run);
    inp.addEventListener('keydown', (e) => { if (e.key === 'Escape') close(); });
    this.notice.before(this.searchBar, results);
    inp.focus();
  }

  async searchMessages(q) {
    if (!this.searchRows) {
      const rows = [];
      const cleared = this.app.prefs?.clearedAt(this.chat.id);
      for (let i = 0; i < 3; i++) {
        let qq = this.app.sb.from('messages').select('*').eq('chat_id', this.chat.id).is('deleted_at', null);
        if (cleared) qq = qq.gt('created_at', cleared);
        const { data, error } = await qq.order('created_at', { ascending: false }).range(i * 500, i * 500 + 499);
        if (error || !data?.length) break;
        rows.push(...data);
        if (data.length < 500) break;
      }
      await this.app.prefetchKeys(rows.map((r) => r.sender_kid));
      this.searchRows = rows;
      setTimeout(() => { this.searchRows = null; }, 120000);
    }
    const out = [];
    for (const row of this.searchRows) {
      if (this.flags.get(row.id)?.hidden) continue;
      const d = await this.app.decrypt(row);
      const text = [d.payload?.t, d.payload?.m?.name].filter(Boolean).join(' · ');
      if (text && text.toLowerCase().includes(q)) out.push({ row, text });
      if (out.length >= 60) break;
    }
    return out;
  }

  async jumpTo(id) {
    for (let i = 0; i < 60 && !this.msgs.has(id) && this.hasMore && this.alive; i++) {
      if (this.loading) { await new Promise((r) => setTimeout(r, 120)); continue; }
      await this.loadOlder();
    }
    this.gotoMsg(id);
  }

  // ---- group info (WhatsApp style). Admin actions and Exit need the
  // 2026-12-22 SQL (vayro_group_meta); without it the screen is read-only.
  async showMembers() {
    const app = this.app, c = this.chat, me = app.me.id;
    let ms = [], meta = null, busy = false;
    const body = h('div', { class: 'profile group-info' }, h('div', { class: 'pad center' }, h('span', { class: 'spinner' })));
    const s = sheet(body, { cls: 'profile-sheet' });
    const isAdmin = (m) => (meta ? meta.admins.has(m.uid) : m.role === 'admin');
    const rules = {
      canRemove: (uid) => !!meta?.isAdmin && uid !== me && uid !== meta.creator,
      canMakeAdmin: (uid) => !!meta?.isAdmin && uid !== me && !meta.admins.has(uid),
      canDismiss: (uid) => !!meta?.isAdmin && uid !== me && meta.admins.has(uid) && uid !== meta.creator,
    };
    const run = async (job, done) => {
      if (busy) return; busy = true; body.classList.add('busy');
      const err = await job();
      busy = false; body.classList.remove('busy');
      if (err) toast(err); else if (done) toast(done);
      if (body.isConnected) await load();
    };
    const load = async () => {
      try { ms = await app.members(c.id, true); } catch { ms = ms || []; }
      meta = await app.groupMeta(c.id);
      if (meta) {
        const rank = (m) => (m.uid === me ? 0 : meta.admins.has(m.uid) ? 1 : 2);
        ms = [...ms].sort((a, b) => rank(a) - rank(b) || app.nameOf(a.uid).toLowerCase().localeCompare(app.nameOf(b.uid).toLowerCase()));
      }
      render();
    };
    const memberMenu = (m, anchor) => {
      const name = app.nameOf(m.uid);
      popMenu([
        ['chat', t('Message {name}', { name }), async () => {
          const { data: cid, error } = await app.sb.rpc('start_direct_chat', { other: m.uid });
          if (error) return toast(error.message);
          s.close(); await app.loadChats(); app.openChat(cid);
        }],
        ['user', t('View {name}', { name }), () => { s.close(); app.openProfile(m.uid); }],
        rules.canMakeAdmin(m.uid) && ['shield', t('Make group admin'), () => run(() => app.groupSetAdmin(c.id, m.uid, true))],
        rules.canDismiss(m.uid) && ['x', t('Dismiss as admin'), () => run(() => app.groupSetAdmin(c.id, m.uid, false))],
        rules.canRemove(m.uid) && ['trash', t('Remove {name}', { name }), async () => {
          const ok = await confirmDialog({ title: t('Remove {name} from the group?', { name }), ok: t('Remove'), danger: true });
          if (ok) run(() => app.groupRemove(c.id, m.uid));
        }, 'danger'],
      ], { anchor, header: h('div', { class: 'menu-head' }, name) });
    };
    const addMembers = () => {
      const have = new Set(ms.map((m) => m.uid));
      const options = [...app.chats.values()].filter((x) => !x.is_group && x.peer_id && !have.has(x.peer_id) && !app.prefs?.isBlocked(x.peer_id)).map((x) => x.peer_id);
      if (!options.length) return toast(t('Everyone you chat with is already in this group'));
      const picked = new Set();
      const go = h('button', { class: 'btn primary', disabled: true, onclick: () => { s2.close(); run(() => app.groupAdd(c.id, [...picked]), t('Added')); } }, t('Add'));
      const s2 = sheet(h('div', { class: 'dialog' }, h('h3', null, t('Add members')),
        h('div', { class: 'list pick' }, options.map((uid) => {
          const cb = h('input', { type: 'checkbox', 'aria-label': app.nameOf(uid), onchange: () => { cb.checked ? picked.add(uid) : picked.delete(uid); go.disabled = !picked.size; } });
          return h('label', { class: 'list-item' }, avatar(app.nameOf(uid), app.avatarUrl(app.profiles.get(uid)), 38), h('div', { class: 'grow' }, app.nameOf(uid)), cb);
        })),
        h('div', { class: 'row-end' }, go)));
    };
    const leave = async () => {
      const ok = await confirmDialog({ title: t('Exit group?'), text: t('Everyone in the group will see that you left.'), ok: t('Exit'), danger: true });
      if (!ok) return;
      busy = true;
      const err = await app.groupLeave(c.id);
      busy = false;
      if (err) return toast(err);
      s.close();
    };
    const render = () => {
      const muted = app.prefs?.isMuted(c.id);
      const n = ms.length || c.member_count || 0;
      const btn = (ic, label, fn, cls = '') => h('button', { type: 'button', class: cls, onclick: fn }, icon(ic, 18), h('span', null, label));
      body.replaceChildren(
        h('div', { class: 'avatar group-av prof-av-group' }, icon('users', 46)),
        h('h2', null, app.chatName(c)),
        h('p', { class: 'muted' }, t('Group') + ' · ' + t('{n} members', { n })),
        h('div', { class: 'prof-card members-card' },
          h('small', { class: 'muted' }, t('{n} members', { n })),
          meta?.isAdmin ? h('button', { class: 'list-item add-row', type: 'button', onclick: addMembers }, h('div', { class: 'avatar add-av' }, icon('plus', 22)), h('div', { class: 'grow' }, h('b', null, t('Add members')))) : null,
          ...ms.map((m) => {
            const mine = m.uid === me;
            return h(mine ? 'div' : 'button', { class: 'list-item', type: mine ? undefined : 'button', onclick: mine ? undefined : (e) => memberMenu(m, e.currentTarget) },
              avatar(app.nameOf(m.uid), app.avatarUrl(m.profile), 40),
              h('div', { class: 'grow' }, h('b', null, mine ? t('You') : app.nameOf(m.uid)),
                h('small', { class: 'muted block ellip' }, m.profile?.about || ('@' + (m.profile?.username || '')))),
              isAdmin(m) ? h('span', { class: 'chip admin-chip' }, t('Group admin')) : null);
          })),
        h('div', { class: 'menu-items big' },
          btn(muted ? 'bell' : 'bellOff', muted ? t('Unmute') : t('Mute'), () => { s.close(); app.muteChat(c); }),
          btn('star', t('Starred messages'), () => { s.close(); app.showStarred(c.id); }),
          btn('shield', t('Encryption & safety number'), () => { s.close(); this.showEncryption(); }),
          btn('x', t('Clear chat'), () => { s.close(); app.clearChat(c); }, 'danger'),
          meta ? btn('logout', t('Exit group'), leave, 'danger') : null));
    };
    await load();
  }

  async showEncryption() {
    const ms = await this.app.members(this.chat.id, true);
    const meJwk = this.app.myJwk;
    const others = ms.filter((m) => m.uid !== this.app.me.id);
    const blocks = [];
    for (const o of others) {
      if (!o.jwk) { blocks.push(h('p', { class: 'muted' }, t('{name} has not set up encryption yet.', { name: this.app.nameOf(o.uid) }))); continue; }
      const { safetyNumber } = await import('./crypto.js');
      const groups = await safetyNumber(this.app.me.id, meJwk, o.uid, o.jwk);
      blocks.push(h('div', { class: 'safety' }, h('b', null, this.app.nameOf(o.uid)),
        h('div', { class: 'safety-grid', 'aria-label': t('Safety number') }, groups.map((g, i) => h('span', { style: { '--i': i } }, g)))));
    }
    sheet(h('div', { class: 'dialog' },
      h('div', { class: 'shield-hero' }, icon('shield', 40)),
      h('h3', null, t('End-to-end encrypted')),
      h('p', { class: 'muted' }, t('Messages, photos, voice notes and files in this chat are locked on your device before they leave it. Only the people in this chat can unlock them — not {app}, not Supabase. Calls are encrypted peer-to-peer.', { app: CONFIG.APP_NAME })),
      h('p', { class: 'muted small' }, t('To verify, compare these numbers with the other person in person or on a call. If they match, nobody is in the middle.')),
      blocks));
  }

  // ------------------------------------------------------------ scrolling
  atBottom(px = 120) { const s = this.scroller; return !s || s.scrollHeight - s.scrollTop - s.clientHeight < px; }
  scrollBottom(smooth) {
    const s = this.scroller; if (!s) return;
    this.stick = true;
    requestAnimationFrame(() => s.scrollTo({ top: s.scrollHeight, behavior: smooth ? 'smooth' : 'auto' }));
    this.jump.hidden = true;
  }
}

/** Throttle that always delivers the last call (so the final text is sent). */
function trailing(fn, ms) {
  let last = 0, tm = null;
  return () => {
    const wait = ms - (Date.now() - last);
    if (wait <= 0) { last = Date.now(); fn(); }
    else if (!tm) tm = setTimeout(() => { tm = null; last = Date.now(); fn(); }, wait);
  };
}

function attachItem(ic, label, cls, fn) {
  return h('button', { class: 'attach-item', type: 'button', onclick: fn }, h('span', { class: 'attach-ic ' + cls }, icon(ic, 24)), h('span', null, label));
}

export function mediaLabel(kind) {
  return { image: t('📷 Photo'), video: t('🎬 Video'), audio: t('🎵 Audio'), voice: t('🎙️ Voice message'), doc: t('📄 Document') }[kind] || t('Message');
}
function snippet(m) {
  const p = m.payload || {};
  return (p.t || (p.m?.name && m.row.kind === 'doc' ? '📄 ' + p.m.name : mediaLabel(m.row.kind))).slice(0, 90);
}

// Text → nodes with safe clickable links (no innerHTML).
function linkify(text) {
  const out = []; const re = /\bhttps?:\/\/[^\s<]+[^\s<.,:;"')\]!?]/gi; let last = 0, mt;
  while ((mt = re.exec(text))) {
    if (mt.index > last) out.push(text.slice(last, mt.index));
    out.push(h('a', { href: mt[0], target: '_blank', rel: 'noopener noreferrer nofollow' }, mt[0]));
    last = mt.index + mt[0].length;
  }
  if (last < text.length) out.push(text.slice(last));
  return out;
}
