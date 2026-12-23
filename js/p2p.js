// Big files (over CONFIG.MAX_UPLOAD_MB) go peer-to-peer over a WebRTC
// DataChannel instead of Supabase storage. Nothing is uploaded to a server:
// the encrypted chat message only carries the file name, size and a transfer
// id + secret; the bytes flow phone-to-phone (DTLS encrypted).
//
// Signalling reuses the call inbox (Realtime broadcast "inbox:<uid>", event 'ft').
//   receiver → sender  req {id, sec}            "send me this file"
//   sender   → receiver offer / receiver → sender answer (full SDP, no trickle)
//   sender   → receiver ready {id, chat, msg}   "I'm online with the file" (every 15 s while pending)
//   either   → pause / resume / cancel
// Over the DataChannel:
//   receiver → sender {t:'start', offset} {t:'ack', n} {t:'done'}
//   sender   → receiver binary chunks…, then {t:'end'}
// The receiver writes chunks straight to disk (Android: Downloads/Vayro via
// the native plugin; web: Origin Private File System in a worker), acks every
// 4 MB, and the sender never runs more than 64 MB ahead of the disk. After a
// drop it resumes from the bytes already on disk.
import { CONFIG } from '../config.js';
import { sendTo } from './supa.js';
import { h, icon, toast, fmtSize, uuid, downloadBlob } from './util.js';
import { t } from './i18n.js';
import { Native, isNative, keepAlive } from './native.js';
import { toB64 } from './crypto.js';

export const P2P_MIN = CONFIG.MAX_UPLOAD_MB * 1024 * 1024;
const CHUNK = 256 * 1024;           // DataChannel message size
const BLOCK = 4 * 1024 * 1024;      // read from disk 4 MB at a time
const HIGH = 8 * 1024 * 1024;       // keep the channel buffer this full
const MAXQ = 15 * 1024 * 1024;      // Chrome refuses send() above 16 MB queued
const LOW = 4 * 1024 * 1024;        // bufferedAmountLowThreshold
const WINDOW = 64 * 1024 * 1024;    // max bytes in flight (sent, not yet on the receiver's disk)
const ACK_EVERY = 4 * 1024 * 1024;
export const STALL_MS = 45000;           // no bytes moved this long while active: reconnect + resume
export const stalled = (last, now = Date.now()) => now - last > STALL_MS;

function iceServers() {
  const list = [...CONFIG.ICE_SERVERS];
  if (CONFIG.TURN?.urls) list.push({ urls: CONFIG.TURN.urls, username: CONFIG.TURN.username, credential: CONFIG.TURN.credential });
  return list;
}
function waitIce(pc, ms = 3500) {
  if (pc.iceGatheringState === 'complete') return Promise.resolve();
  return new Promise((res) => {
    const done = () => { pc.removeEventListener('icegatheringstatechange', on); clearTimeout(tm); res(); };
    const on = () => { if (pc.iceGatheringState === 'complete') done(); };
    const tm = setTimeout(done, ms);
    pc.addEventListener('icegatheringstatechange', on);
  });
}
// createSyncAccessHandle only exists inside workers, so it is probed there (OpfsWriter.open falls back to memory).
const opfsOK = () => !!(navigator.storage?.getDirectory && self.FileSystemFileHandle && self.Worker);

// ---------------------------------------------------------------- writers
class NativeWriter {
  async open(rec) { const r = await Native.fileOpen({ id: rec.id, name: rec.name, mime: rec.mime, uri: rec.uri || '' }); rec.uri = r.uri; this.id = rec.id; return r.size || 0; }
  write(u8) { return Native.fileWrite({ id: this.id, data: toB64(u8) }); }
  close(done) { return Native.fileClose({ id: this.id, done: !!done }); }
}
class OpfsWriter {
  async open(rec) {
    this.w = new Worker(new URL('./opfs-worker.js', import.meta.url));
    this.seq = 0; this.pending = new Map();
    this.w.onmessage = (e) => { const p = this.pending.get(e.data.seq); this.pending.delete(e.data.seq); if (!p) return; e.data.error ? p.rej(new Error(e.data.error)) : p.res(e.data); };
    const r = await this.call({ op: 'open', name: 'p2p-' + rec.id });
    return r.size || 0;
  }
  call(msg, tr) { return new Promise((res, rej) => { const seq = ++this.seq; this.pending.set(seq, { res, rej }); this.w.postMessage({ ...msg, seq }, tr || []); }); }
  write(u8) { const b = u8.byteOffset === 0 && u8.byteLength === u8.buffer.byteLength ? u8.buffer : u8.slice().buffer; return this.call({ op: 'write', data: b }, [b]); }
  async close() { try { await this.call({ op: 'close' }); } finally { this.w.terminate(); } }
}
const memFiles = new Map(); // id → Blob parts (browsers without OPFS; resumes only while the app stays open)
class MemWriter {
  async open(rec) { this.id = rec.id; if (!memFiles.has(rec.id)) memFiles.set(rec.id, []); return memFiles.get(rec.id).reduce((s, b) => s + b.size, 0); }
  async write(u8) { memFiles.get(this.id).push(new Blob([u8])); }
  async close() {}
}
function makeWriter() { return isNative && Native ? new NativeWriter() : opfsOK() ? new OpfsWriter() : new MemWriter(); }

// ---------------------------------------------------------------- manager
export class P2P {
  constructor(app) {
    this.app = app;
    this.recs = new Map();     // transfer id → record (persisted)
    this.files = new Map();    // transfer id → File (sender, memory only)
    this.sess = new Map();     // transfer id → live session
    this.els = new Map();      // transfer id → Set(bubble elements)
    this.load();
    this.timer = setInterval(() => this.tick(), 15000);
    setTimeout(() => this.tick(), 2500);
  }
  get key() { return 'hush.p2p.' + this.app.me.id; }
  load() {
    try { for (const r of JSON.parse(localStorage.getItem(this.key) || '[]')) this.recs.set(r.id, r); } catch {}
    for (const r of this.recs.values()) {
      if (['connecting', 'active'].includes(r.status)) r.status = 'waiting';
      if (r.role === 'send' && !['done', 'canceled'].includes(r.status)) r.status = 'needfile'; // the File is gone after a restart
    }
  }
  save() {
    const keep = [...this.recs.values()].filter((r) => !(r.status === 'done' && Date.now() - (r.at || 0) > 30 * 864e5)).slice(-300);
    try { localStorage.setItem(this.key, JSON.stringify(keep)); } catch {}
  }
  destroy() {
    clearInterval(this.timer);
    for (const s of this.sess.values()) this.drop(s, 'bye', true);
    keepAlive(false);
  }
  signal(to, msg) { return sendTo(this.app.sb, 'inbox:' + to, 'ft', { ...msg, from: this.app.me.id }).catch(() => {}); }
  peerName(rec) { return this.app.nameOf(rec.peer); }

  // ------------------------------------------------ sender: start
  async send(chatId, peerId, file, caption = '') {
    const id = uuid();
    const sec = toB64(crypto.getRandomValues(new Uint8Array(16)));
    const rec = { id, role: 'send', chatId, peer: peerId, name: file.name || 'file', size: file.size, mime: file.type || 'application/octet-stream', sec, status: 'waiting', done: 0, at: Date.now() };
    this.recs.set(id, rec); this.files.set(id, file); this.save();
    rec.msgId = await this.app.send(chatId, 'doc', { t: caption, m: { name: rec.name, mime: rec.mime, size: rec.size, p2p: { id, sec } } });
    this.save();
    this.ready(rec);
  }
  ready(rec) { if (rec.msgId) this.signal(rec.peer, { t: 'ready', id: rec.id, chat: rec.chatId, msg: rec.msgId }); }

  /** Called for every rendered / received message that carries a P2P file. */
  noteIncoming(row, payload) {
    const p = payload?.m?.p2p; if (!p?.id || row.deleted_at) return null;
    let rec = this.recs.get(p.id);
    const mine = row.sender_id === this.app.me.id;
    if (!rec) {
      rec = { id: p.id, role: mine ? 'send' : 'recv', chatId: row.chat_id, msgId: row.id, peer: mine ? this.app.chats.get(row.chat_id)?.peer_id : row.sender_id,
        name: payload.m.name || 'file', size: payload.m.size || 0, mime: payload.m.mime || 'application/octet-stream', sec: p.sec, status: mine ? 'needfile' : 'waiting', done: 0, at: Date.now() };
      this.recs.set(rec.id, rec); this.save();
    }
    if (rec.role === 'recv' && !this.sess.has(rec.id) && rec.status === 'waiting' && !rec.paused) this.request(rec);
    return rec;
  }

  async fetchIncoming(msgId) {
    const { data } = await this.app.sb.from('messages').select('*').eq('id', msgId).maybeSingle();
    if (!data) return null;
    const d = await this.app.decrypt(data);
    return d.payload ? this.noteIncoming(data, d.payload) : null;
  }

  tick() {
    for (const r of this.recs.values()) {
      if (this.sess.has(r.id) || r.paused || ['done', 'canceled', 'needfile', 'error'].includes(r.status)) continue;
      if (this.app.prefs?.isBlocked(r.peer)) continue;
      if (r.role === 'send' && this.files.has(r.id)) this.ready(r);
      if (r.role === 'recv') this.request(r);
    }
  }

  request(rec) {
    if (this.sess.has(rec.id) || rec.paused || this.app.prefs?.isBlocked(rec.peer)) return;
    if (rec.reqAt && Date.now() - rec.reqAt < 5000) return;
    rec.reqAt = Date.now();
    this.signal(rec.peer, { t: 'req', id: rec.id, sec: rec.sec });
  }

  // ------------------------------------------------ signalling
  async onSignal(m) {
    if (!m?.id || !m.from || this.app.prefs?.isBlocked(m.from)) return;
    let rec = this.recs.get(m.id);
    if (!rec && m.t === 'ready' && m.msg) rec = await this.fetchIncoming(m.msg).catch(() => null);
    if (!rec || rec.peer !== m.from) return;
    switch (m.t) {
      case 'ready':
        if (rec.role === 'recv' && !['done', 'canceled'].includes(rec.status) && !rec.paused) { rec.reqAt = 0; if (rec.status !== 'waiting') rec.status = 'waiting'; this.request(rec); }
        break;
      case 'req':
        if (rec.role !== 'send' || m.sec !== rec.sec) return;
        if (rec.status === 'done' || rec.status === 'canceled') return this.signal(rec.peer, { t: rec.status === 'done' ? 'alreadydone' : 'cancel', id: rec.id });
        if (rec.paused) return this.signal(rec.peer, { t: 'pause', id: rec.id });
        if (!this.files.has(rec.id)) { rec.status = 'needfile'; this.update(rec); return this.signal(rec.peer, { t: 'nofile', id: rec.id }); }
        this.offer(rec);
        break;
      case 'offer': if (rec.role === 'recv') this.answer(rec, m.sdp); break;
      case 'answer': { const s = this.sess.get(rec.id); if (s?.role === 'send' && !s.answered) { s.answered = true; s.pc.setRemoteDescription(m.sdp).catch((e) => this.drop(s, 'sdp')); } break; }
      case 'nofile': if (rec.role === 'recv') { rec.status = 'waiting'; rec.note = 'nofile'; this.update(rec); } break;
      case 'alreadydone': break;
      case 'pause': rec.paused = true; rec.pausedBy = 'peer'; this.dropId(rec.id); this.update(rec); this.save(); break;
      case 'resume': rec.paused = false; rec.pausedBy = null; rec.reqAt = 0; this.update(rec); this.save(); if (rec.role === 'recv') this.request(rec); else this.ready(rec); break;
      case 'cancel': this.dropId(rec.id); rec.status = 'canceled'; this.update(rec); this.save(); if (rec.role === 'recv') this.discardPartial(rec); break;
    }
  }

  newSession(rec, role) {
    this.dropId(rec.id);
    const pc = new RTCPeerConnection({ iceServers: iceServers() });
    const s = { rec, role, pc, dc: null, sent: rec.done || 0, acked: rec.done || 0, written: 0, chain: Promise.resolve(), t0: Date.now(), speed: 0, lastB: 0, lastT: Date.now() };
    this.sess.set(rec.id, s);
    rec.status = 'connecting'; rec.note = null; this.update(rec);
    pc.onconnectionstatechange = () => {
      const st = pc.connectionState;
      if (st === 'failed' || st === 'closed') this.drop(s, st);
      else if (st === 'disconnected') { clearTimeout(s.dct); s.dct = setTimeout(() => { if (pc.connectionState !== 'connected') this.drop(s, 'disconnected'); }, 8000); }
    };
    s.connectTimer = setTimeout(() => { if (rec.status === 'connecting') this.drop(s, 'timeout'); }, 30000);
    // Stall watchdog (same as the app): an active transfer that stopped
    // moving for 45 s reconnects and resumes from the bytes on disk.
    s.lastProgress = Date.now();
    s.watch = setInterval(() => { if (!s.dead && rec.status === 'active' && !rec.paused && stalled(s.lastProgress)) this.drop(s, 'stall'); }, 5000);
    this.keep();
    return s;
  }

  async offer(rec) {
    const s = this.newSession(rec, 'send');
    try {
      const dc = s.dc = s.pc.createDataChannel('ft', { ordered: true });
      this.wireSender(s);
      await s.pc.setLocalDescription(await s.pc.createOffer());
      await waitIce(s.pc);
      if (this.sess.get(rec.id) !== s) return;
      this.signal(rec.peer, { t: 'offer', id: rec.id, sdp: s.pc.localDescription.toJSON() });
    } catch (e) { console.warn('p2p offer', e); this.drop(s, 'offer'); }
  }

  async answer(rec, sdp) {
    if (rec.paused || rec.status === 'done' || rec.status === 'canceled') return;
    const s = this.newSession(rec, 'recv');
    s.pc.ondatachannel = (e) => { s.dc = e.channel; this.wireReceiver(s); };
    try {
      await s.pc.setRemoteDescription(sdp);
      await s.pc.setLocalDescription(await s.pc.createAnswer());
      await waitIce(s.pc);
      if (this.sess.get(rec.id) !== s) return;
      this.signal(rec.peer, { t: 'answer', id: rec.id, sdp: s.pc.localDescription.toJSON() });
    } catch (e) { console.warn('p2p answer', e); this.drop(s, 'answer'); }
  }

  // ------------------------------------------------ sender data path
  wireSender(s) {
    const dc = s.dc, rec = s.rec;
    dc.binaryType = 'arraybuffer';
    dc.bufferedAmountLowThreshold = LOW;
    dc.onbufferedamountlow = () => { s.lastProgress = Date.now(); this.pump(s); };
    dc.onclose = () => this.drop(s, 'closed');
    dc.onmessage = (e) => {
      if (typeof e.data !== 'string') return;
      let m; try { m = JSON.parse(e.data); } catch { return; }
      if (m.t === 'start') {
        clearTimeout(s.connectTimer);
        s.sent = s.acked = Math.max(0, Math.min(m.offset || 0, rec.size)); s.lastProgress = Date.now();
        rec.done = s.acked; rec.status = 'active'; s.lastB = s.acked; s.lastT = Date.now();
        const max = s.pc.sctp?.maxMessageSize;
        s.chunk = max && max > 1024 ? Math.min(CHUNK, max) : CHUNK;
        this.update(rec); this.pump(s);
      } else if (m.t === 'ack') {
        if (m.n > s.acked) s.lastProgress = Date.now();
        s.acked = Math.max(0, Math.min(m.n, rec.size)); rec.done = s.acked; this.speed(s); this.update(rec); this.pump(s);
      } else if (m.t === 'done') {
        rec.done = rec.size; rec.status = 'done'; rec.at = Date.now(); this.save(); this.update(rec);
        this.drop(s, 'done', true);
        toast(t('File sent: {name}', { name: rec.name }));
      }
    };
  }

  async pump(s) {
    if (s.pumping || !s.chunk) return;
    const file = this.files.get(s.rec.id);
    if (!file) return this.drop(s, 'nofile');
    s.pumping = true;
    try {
      while (s.dc?.readyState === 'open' && s.sent < file.size && s.dc.bufferedAmount < HIGH && s.sent - s.acked < WINDOW && !s.rec.paused) {
        const end = Math.min(file.size, s.sent + BLOCK);
        const buf = new Uint8Array(await file.slice(s.sent, end).arrayBuffer());
        if (s.dc?.readyState !== 'open') break;
        let o = 0;
        while (o < buf.length && s.dc.bufferedAmount + s.chunk <= MAXQ) {
          const part = buf.subarray(o, Math.min(buf.length, o + s.chunk));
          s.dc.send(part); o += part.length;
        }
        s.sent += o;
        if (o < buf.length) break;   // queue full: continue on bufferedamountlow
      }
      if (s.sent >= file.size && !s.endSent && s.dc?.readyState === 'open') { s.endSent = true; s.dc.send(JSON.stringify({ t: 'end', size: file.size })); }
    } catch (e) {
      console.warn('p2p read', e);
      if (/NotReadable|NotFound/i.test(e.name || '')) { this.files.delete(s.rec.id); s.rec.status = 'needfile'; }
      this.drop(s, 'read');
    } finally { s.pumping = false; }
  }

  // ------------------------------------------------ receiver data path
  wireReceiver(s) {
    const dc = s.dc, rec = s.rec;
    dc.binaryType = 'arraybuffer';
    dc.onclose = () => this.drop(s, 'closed');
    dc.onopen = async () => {
      try {
        s.writer = makeWriter();
        let have;
        try { have = await s.writer.open(rec); }
        catch (e) {
          if (!(s.writer instanceof OpfsWriter)) throw e;
          console.warn('OPFS unavailable, receiving into memory', e);
          s.writer.w?.terminate(); s.writer = new MemWriter(); have = await s.writer.open(rec);
        }
        if (have > rec.size) throw new Error('local file is larger than expected');
        s.written = have; s.lastAck = have; rec.done = have; s.lastB = have; s.lastT = Date.now();
        clearTimeout(s.connectTimer);
        rec.status = 'active'; this.update(rec); this.save();
        dc.send(JSON.stringify({ t: 'start', offset: have }));
      } catch (e) { console.warn('p2p open file', e); rec.status = 'error'; rec.note = String(e.message || e); this.update(rec); this.drop(s, 'file', true); }
    };
    dc.onmessage = (e) => {
      if (typeof e.data === 'string') {
        let m; try { m = JSON.parse(e.data); } catch { return; }
        if (m.t === 'end') s.chain = s.chain.then(() => this.finishRecv(s));
        return;
      }
      const u8 = new Uint8Array(e.data);
      const n = u8.byteLength;   // read before write(): the OPFS writer transfers (detaches) the buffer
      s.chain = s.chain.then(async () => {
        if (s.dead) return;
        await s.writer.write(u8);
        s.written += n; rec.done = s.written; s.lastProgress = Date.now();
        if (s.written - s.lastAck >= ACK_EVERY) { s.lastAck = s.written; if (dc.readyState === 'open') dc.send(JSON.stringify({ t: 'ack', n: s.written })); this.speed(s); this.update(rec); this.save(); }
      }).catch((err) => {
        console.warn('p2p write', err);
        // A full disk won't get better by reconnecting: stop and say so.
        if (/space|quota/i.test(String(err.message || err.name || err))) { rec.status = 'error'; rec.note = t('Not enough storage on this device'); this.drop(s, 'write', true); return; }
        rec.note = String(err.message || err); this.drop(s, 'write');
      });
    };
  }

  async finishRecv(s) {
    const rec = s.rec;
    if (s.written < rec.size) return this.drop(s, 'short');
    try { const r = await s.writer.close(true); if (r?.uri) rec.uri = r.uri; s.writer = null; } catch (e) { console.warn(e); }
    rec.status = 'done'; rec.done = rec.size; rec.at = Date.now(); this.save(); this.update(rec);
    try { s.dc.send(JSON.stringify({ t: 'done' })); } catch {}
    setTimeout(() => this.drop(s, 'done', true), 1500);
    if (isNative) toast(t('Saved to Downloads/Vayro: {name}', { name: rec.name }), 4000);
  }

  // ------------------------------------------------ teardown / retry
  dropId(id) { const s = this.sess.get(id); if (s) this.drop(s, 'replaced', true); }
  drop(s, why, quiet = false) {
    if (s.dead) return; s.dead = true;
    if (!['done', 'replaced'].includes(why) && s.rec.status !== 'done') console.warn('p2p drop', s.role, why);
    clearTimeout(s.connectTimer); clearTimeout(s.dct); clearInterval(s.watch);
    if (this.sess.get(s.rec.id) === s) this.sess.delete(s.rec.id);
    try { s.dc && (s.dc.onmessage = s.dc.onclose = s.dc.onopen = s.dc.onbufferedamountlow = null); s.dc?.close(); } catch {}
    try { s.pc.onconnectionstatechange = null; s.pc.close(); } catch {}
    if (s.writer) { s.chain.finally(() => s.writer?.close(false).catch(() => {})); }
    const rec = s.rec;
    if (!['done', 'canceled', 'error', 'needfile'].includes(rec.status)) {
      rec.status = 'waiting';
      if (!quiet && !rec.paused) setTimeout(() => { rec.reqAt = 0; if (rec.role === 'recv') this.request(rec); else if (this.files.has(rec.id)) this.ready(rec); }, 4000);
    }
    this.save(); this.update(rec); this.keep();
  }

  async discardPartial(rec) {
    try {
      if (isNative && rec.uri) await Native.fileDelete({ uri: rec.uri });
      else if (opfsOK()) await (await navigator.storage.getDirectory()).removeEntry('p2p-' + rec.id);
      memFiles.delete(rec.id);
    } catch {}
  }

  // ------------------------------------------------ user actions
  pause(rec) { rec.paused = true; rec.pausedBy = 'me'; this.dropId(rec.id); this.signal(rec.peer, { t: 'pause', id: rec.id }); this.save(); this.update(rec); }
  resume(rec) { rec.paused = false; rec.pausedBy = null; rec.reqAt = 0; if (rec.status !== 'needfile') rec.status = 'waiting'; this.signal(rec.peer, { t: 'resume', id: rec.id }); this.save(); this.update(rec); if (rec.role === 'recv') this.request(rec); else this.ready(rec); }
  cancel(rec) { this.dropId(rec.id); rec.status = 'canceled'; this.signal(rec.peer, { t: 'cancel', id: rec.id }); this.save(); this.update(rec); if (rec.role === 'recv') this.discardPartial(rec); }
  pickAgain(rec) {
    const inp = h('input', { type: 'file', hidden: true });
    inp.onchange = () => {
      const f = inp.files[0]; inp.remove(); if (!f) return;
      if (f.size !== rec.size || f.name !== rec.name) return toast(t('That is not the same file ({name}, {size})', { name: rec.name, size: fmtSize(rec.size) }), 4500);
      this.files.set(rec.id, f); rec.status = 'waiting'; this.save(); this.update(rec); this.ready(rec);
    };
    document.body.append(inp); inp.click();
  }
  async saveFile(rec) {
    if (isNative) { if (rec.uri) Native.fileView({ uri: rec.uri, mime: rec.mime }).catch(() => toast(t('Saved in Downloads/Vayro'))); return; }
    let file;
    try {
      if (memFiles.has(rec.id)) file = new Blob(memFiles.get(rec.id), { type: rec.mime });
      else file = await (await (await navigator.storage.getDirectory()).getFileHandle('p2p-' + rec.id)).getFile();
    } catch { return toast(t('This file is no longer on this device')); }
    if (window.showSaveFilePicker) {
      try {
        const fh = await window.showSaveFilePicker({ suggestedName: rec.name });
        const w = await fh.createWritable();
        toast(t('Saving…'));
        await file.stream().pipeTo(w);
        toast(t('Saved'));
        return;
      } catch (e) { if (e.name === 'AbortError') return; }
    }
    downloadBlob(file, rec.name);
  }

  // ------------------------------------------------ progress, keep-alive, UI
  speed(s) {
    const now = Date.now(), b = s.role === 'send' ? s.acked : s.written;
    if (now - s.lastT >= 1000) { const v = (b - s.lastB) / ((now - s.lastT) / 1000); s.speed = s.speed ? s.speed * 0.6 + v * 0.4 : v; s.lastB = b; s.lastT = now; }
  }
  keep() {
    const live = [...this.sess.values()];
    if (!live.length) return keepAlive(false);
    const r = live[0].rec;
    keepAlive(true, `${r.role === 'send' ? t('Sending') : t('Receiving')} ${r.name} · ${Math.floor((r.done / (r.size || 1)) * 100)}%`);
  }
  update(rec) {
    if (!this.raf) this.raf = requestAnimationFrame(() => {
      this.raf = 0;
      for (const [id, set] of this.els) for (const el of [...set]) { if (!el.isConnected) { set.delete(el); continue; } this.paint(el, this.recs.get(id)); }
      if (Date.now() - (this.keptAt || 0) > 2000) { this.keptAt = Date.now(); this.keep(); }
    });
  }

  /** Bubble content for a P2P file message. */
  bubble(m) {
    const p = m.payload.m;
    const rec = this.noteIncoming(m.row, m.payload) || { id: p.p2p.id, role: m.row.sender_id === this.app.me.id ? 'send' : 'recv', name: p.name, size: p.size, status: 'waiting', done: 0 };
    const el = h('div', { class: 'doc ft', dataset: { ft: rec.id } });
    if (!this.els.has(rec.id)) this.els.set(rec.id, new Set());
    this.els.get(rec.id).add(el);
    this.paint(el, rec);
    return el;
  }

  paint(el, rec) {
    if (!rec) return;
    const pct = rec.size ? Math.min(100, Math.floor((rec.done / rec.size) * 100)) : 0;
    const s = this.sess.get(rec.id);
    const sp = s?.speed ? ` · ${fmtSize(s.speed)}/s` : '';
    const who = this.peerName(rec);
    const txt = {
      waiting: rec.role === 'send' ? t('Waiting for {name} to come online', { name: who }) : rec.note === 'nofile' ? t('Waiting for the sender to select the file again') : t('Waiting for {name}…', { name: who }),
      connecting: t('Connecting…'),
      active: `${pct}%${sp}`,
      needfile: t('Select the file again to continue'),
      done: rec.role === 'send' ? t('Sent') : isNative ? t('Saved in Downloads/Vayro') : t('Received'),
      canceled: t('Cancelled'),
      error: t('Failed: {e}', { e: rec.note || '' }),
    }[rec.status] || '';
    const status = rec.paused ? (rec.pausedBy === 'peer' ? t('Paused by {name}', { name: who }) : t('Paused')) : txt;
    const btn = (ic, label, fn, cls = '') => h('button', { class: 'icon-btn ft-btn ' + cls, type: 'button', 'aria-label': label, title: label, onclick: (e) => { e.stopPropagation(); fn(); } }, icon(ic, 18));
    const actions = [];
    if (rec.status === 'done' && rec.role === 'recv') actions.push(h('button', { class: 'btn sm primary', type: 'button', onclick: (e) => { e.stopPropagation(); this.saveFile(rec); } }, icon('download', 16), ' ', isNative ? t('Open') : t('Download')));
    else if (!['done', 'canceled', 'error'].includes(rec.status)) {
      if (rec.status === 'needfile' && rec.role === 'send') actions.push(h('button', { class: 'btn sm ghost', type: 'button', onclick: (e) => { e.stopPropagation(); this.pickAgain(rec); } }, t('Select file')));
      else if (rec.paused) actions.push(btn('play', t('Resume'), () => this.resume(rec)));
      else actions.push(btn('pause', t('Pause'), () => this.pause(rec)));
      actions.push(btn('x', t('Cancel'), () => this.cancel(rec)));
    }
    const ext = (rec.name || '').split('.').pop().slice(0, 4).toUpperCase();
    el.replaceChildren(
      h('div', { class: 'doc-ic' }, icon('file', 22), h('small', null, ext)),
      h('div', { class: 'doc-txt' }, h('b', null, rec.name), h('small', null, `${fmtSize(rec.size)} · ${status}`),
        !['done', 'canceled'].includes(rec.status) ? h('div', { class: 'ft-bar', role: 'progressbar', 'aria-valuenow': pct, 'aria-valuemin': 0, 'aria-valuemax': 100 }, h('i', { style: { width: pct + '%' } })) : null),
      h('div', { class: 'ft-actions' }, actions));
  }
}
