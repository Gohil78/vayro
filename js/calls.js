// Voice & video calls: WebRTC peer-to-peer, signalling over Supabase Realtime
// broadcast. Every user listens on their private topic "inbox:<uid>"; offers,
// answers and ICE candidates are sent to the other person's inbox.
// Media is DTLS-SRTP encrypted end to end between the two browsers.
import { CONFIG } from '../config.js';
import { chOpts, sendTo } from './supa.js';
import { h, icon, toast, haptic, avatar, fmtDur, uuid } from './util.js';
import { t } from './i18n.js';

function iceServers() {
  const list = [...CONFIG.ICE_SERVERS];
  if (CONFIG.TURN?.urls) list.push({ urls: CONFIG.TURN.urls, username: CONFIG.TURN.username, credential: CONFIG.TURN.credential });
  return list;
}

// ---- synthesized tones (no audio files to download)
class Tone {
  constructor(kind) { this.kind = kind; }
  start() {
    try {
      this.ctx = new (window.AudioContext || window.webkitAudioContext)();
      const beep = () => {
        const t = this.ctx.currentTime;
        const notes = this.kind === 'ring' ? [[659, 0], [784, 0.18], [988, 0.36], [784, 0.9], [988, 1.08]] : [[440, 0], [480, 0]];
        for (const [f, at] of notes) {
          const o = this.ctx.createOscillator(), g = this.ctx.createGain();
          o.type = 'sine'; o.frequency.value = f;
          const len = this.kind === 'ring' ? 0.16 : 1.2;
          g.gain.setValueAtTime(0, t + at); g.gain.linearRampToValueAtTime(this.kind === 'ring' ? 0.18 : 0.05, t + at + 0.02);
          g.gain.linearRampToValueAtTime(0, t + at + len);
          o.connect(g).connect(this.ctx.destination); o.start(t + at); o.stop(t + at + len + 0.05);
        }
        if (this.kind === 'ring') haptic([200, 100, 200]);
      };
      beep();
      this.iv = setInterval(beep, this.kind === 'ring' ? 2400 : 3500);
    } catch {}
  }
  stop() { clearInterval(this.iv); this.ctx?.close().catch(() => {}); this.ctx = null; }
}

export class CallManager {
  constructor(app) {
    this.app = app;
    this.call = null;          // active call state
    this.pendingIce = new Map(); // callId → candidates that arrived early
    this.finished = new Set();     // call ids that ended here (ignore late re-offers)
  }

  init() {
    const { sb, me } = this.app;
    this.inbox = sb.channel('inbox:' + me.id, chOpts())
      .on('broadcast', { event: 'call' }, ({ payload }) => this.onSignal(payload).catch((e) => console.warn('call signal', e)))
      // big-file (P2P) transfers share this inbox for their signalling
      .on('broadcast', { event: 'ft' }, ({ payload }) => this.app.p2p?.onSignal(payload).catch((e) => console.warn('ft signal', e)))
      .subscribe();
  }
  destroy() {
    this.end(false);
    if (this.inbox) this.app.sb.removeChannel(this.inbox);
    this.inbox = null;
  }

  send(to, msg) { return sendTo(this.app.sb, 'inbox:' + to, 'call', { ...msg, from: this.app.me.id }); }

  async start(peerId, video) {
    if (this.call) return toast(t('You are already in a call'));
    if (this.app.prefs?.isBlocked(peerId)) return toast(t('Unblock this contact to call them'));
    if (!navigator.mediaDevices?.getUserMedia || !window.RTCPeerConnection) return toast(t('Calls need HTTPS and a modern browser'));
    const peer = await this.app.profileOf(peerId);
    const c = this.call = { id: uuid(), peerId, peer, video, outgoing: true, state: 'calling', facing: 'user' };
    this.renderUI();
    try {
      await this.setupPeer(c);
      const offer = await c.pc.createOffer();
      await c.pc.setLocalDescription(offer);
      await this.send(peerId, { t: 'offer', callId: c.id, sdp: c.pc.localDescription.toJSON(), video, name: this.app.myName() });
      c.tone = new Tone('ringback'); c.tone.start();
      // Ring the other phone through push even if Vayro is closed there (needs Firebase; harmless without it).
      this.app.sb.from('call_pings').insert({ callee: peerId, video: !!video }).then(({ error }) => { if (error) console.warn('call ping', error.message); }, () => {});
      // Re-offer every 4 s while ringing: someone who opens Vayro from the push
      // notification joins late and missed the first offer. The latest local
      // description already contains the gathered ICE candidates.
      c.reoffer = setInterval(() => {
        if (this.call !== c || c.state !== 'calling' || !c.pc?.localDescription) return clearInterval(c.reoffer);
        this.send(peerId, { t: 'offer', callId: c.id, sdp: c.pc.localDescription.toJSON(), video, name: this.app.myName(), re: true });
      }, 4000);
      c.timeout = setTimeout(() => { if (this.call === c && c.state === 'calling') { this.send(peerId, { t: 'cancel', callId: c.id }); this.end(false, t('No answer')); } }, 45000);
    } catch (e) {
      console.warn(e);
      this.end(true, e.name === 'NotAllowedError' ? t('Microphone/camera permission denied') : t('Could not start the call'));
    }
  }

  async setupPeer(c) {
    c.local = await navigator.mediaDevices.getUserMedia({
      audio: { echoCancellation: true, noiseSuppression: true },
      video: c.video ? { facingMode: c.facing, width: { ideal: 1280 }, height: { ideal: 720 } } : false,
    });
    if (this.call !== c) { c.local.getTracks().forEach((t) => t.stop()); throw new Error('ended'); }
    this.ui?.localVideo && (this.ui.localVideo.srcObject = c.local);
    const pc = c.pc = new RTCPeerConnection({ iceServers: iceServers() });
    c.local.getTracks().forEach((t) => pc.addTrack(t, c.local));
    c.remote = new MediaStream();
    pc.ontrack = (e) => { e.streams[0]?.getTracks().forEach((t) => c.remote.addTrack(t)); if (!e.streams[0]) c.remote.addTrack(e.track); this.attachRemote(); };
    pc.onicecandidate = (e) => { if (e.candidate) this.send(c.peerId, { t: 'ice', callId: c.id, c: e.candidate.toJSON() }); };
    pc.onconnectionstatechange = () => {
      if (this.call !== c) return;
      const s = pc.connectionState;
      if (s === 'connected') this.onConnected();
      else if (s === 'failed') this.end(true, t('Connection failed — this network may need a TURN server (see README)'));
      else if (s === 'disconnected') { this.setStatus(t('Reconnecting…')); clearTimeout(c.dc); c.dc = setTimeout(() => { if (this.call === c && pc.connectionState !== 'connected') this.end(true, t('Call dropped')); }, 12000); }
    };
  }

  async onSignal(m) {
    const c = this.call;
    if (m.t === 'offer') {
      if (c && c.id === m.callId) return;              // re-offer of the call we already show
      if (this.finished.has(m.callId)) return;         // re-offer of a call we declined / missed
      if (this.app.prefs?.isBlocked(m.from)) return;   // blocked: never ring
      if (c) { this.send(m.from, { t: 'busy', callId: m.callId }); return; }
      const peer = await this.app.profileOf(m.from);
      if (!peer) return; // not someone we share a chat with
      this.call = { id: m.callId, peerId: m.from, peer, video: !!m.video, outgoing: false, state: 'ringing', offer: m.sdp, facing: 'user' };
      this.renderUI();
      this.call.tone = new Tone('ring'); this.call.tone.start();
      this.call.timeout = setTimeout(() => { if (this.call?.id === m.callId && this.call.state === 'ringing') this.end(false, t('Missed call')); }, 45000);
      this.app.notify(`${peer.display_name || peer.username}`, m.video ? t('Incoming video call') : t('Incoming voice call'), 'call');
      return;
    }
    if (!c || m.callId !== c.id || m.from !== c.peerId) {
      if (m.t === 'ice') { const l = this.pendingIce.get(m.callId) || []; l.push(m.c); this.pendingIce.set(m.callId, l.slice(-50)); }
      return;
    }
    switch (m.t) {
      case 'answer':
        if (c.state !== 'calling') break;              // duplicate answer
        clearTimeout(c.timeout); clearInterval(c.reoffer); c.tone?.stop();
        await c.pc.setRemoteDescription(m.sdp);
        c.state = 'connecting'; this.setStatus(t('Connecting…'));
        await this.flushIce(c);
        break;
      case 'ice':
        if (c.pc?.remoteDescription) await c.pc.addIceCandidate(m.c).catch(() => {});
        else { const l = this.pendingIce.get(c.id) || []; l.push(m.c); this.pendingIce.set(c.id, l); }
        break;
      case 'decline': this.end(false, t('Call declined')); break;
      case 'busy': this.end(false, t('Busy on another call')); break;
      case 'cancel': this.end(false, t('Missed call')); break;
      case 'end': this.end(false, t('Call ended')); break;
    }
  }

  async flushIce(c) {
    const l = this.pendingIce.get(c.id) || [];
    this.pendingIce.delete(c.id);
    for (const cand of l) await c.pc.addIceCandidate(cand).catch(() => {});
  }

  async accept() {
    const c = this.call; if (!c || c.outgoing) return;
    clearTimeout(c.timeout); c.tone?.stop();
    c.state = 'connecting'; this.renderUI(); this.setStatus(t('Connecting…'));
    try {
      await this.setupPeer(c);
      await c.pc.setRemoteDescription(c.offer);
      await this.flushIce(c);
      const ans = await c.pc.createAnswer();
      await c.pc.setLocalDescription(ans);
      await this.send(c.peerId, { t: 'answer', callId: c.id, sdp: c.pc.localDescription.toJSON() });
    } catch (e) {
      console.warn(e);
      this.send(c.peerId, { t: 'end', callId: c.id });
      this.end(true, e.name === 'NotAllowedError' ? t('Microphone/camera permission denied') : t('Could not answer'));
    }
  }

  decline() { const c = this.call; if (!c) return; c.declined = true; this.send(c.peerId, { t: 'decline', callId: c.id }); this.end(false); }
  hangup() { const c = this.call; if (!c) return; this.send(c.peerId, { t: c.state === 'calling' ? 'cancel' : 'end', callId: c.id }); this.end(false, t('Call ended')); }

  onConnected() {
    const c = this.call; if (!c || c.state === 'connected') return;
    clearTimeout(c.dc);
    c.state = 'connected'; c.t0 = Date.now(); haptic(15);
    this.renderUI();
    c.tick = setInterval(() => this.setStatus(fmtDur((Date.now() - c.t0) / 1000)), 1000);
  }

  /** Releases every resource: tracks, peer connection, timers, tones, UI. */
  end(isError, msg) {
    const c = this.call; if (!c) return;
    this.call = null;
    this.log(c);
    this.finished.add(c.id); if (this.finished.size > 50) this.finished.delete(this.finished.values().next().value);
    clearTimeout(c.timeout); clearTimeout(c.dc); clearInterval(c.tick); clearInterval(c.reoffer);
    c.tone?.stop();
    c.local?.getTracks().forEach((t) => t.stop());
    c.remote?.getTracks().forEach((t) => t.stop());
    if (c.pc) { c.pc.ontrack = c.pc.onicecandidate = c.pc.onconnectionstatechange = null; c.pc.getSenders().forEach((s) => s.track?.stop()); c.pc.close(); }
    this.pendingIce.delete(c.id);
    if (this.ui) {
      for (const v of [this.ui.localVideo, this.ui.remoteVideo, this.ui.remoteAudio]) if (v) { v.pause?.(); v.srcObject = null; }
      this.ui.root.classList.add('closing');
      const root = this.ui.root; setTimeout(() => root.remove(), 220);
      this.ui = null;
    }
    if (msg) toast(msg);
  }

  /** Local call history for the Calls tab (kept on this device only). */
  log(c) {
    try {
      const key = 'hush.calls.' + this.app.me.id;
      const list = JSON.parse(localStorage.getItem(key) || '[]');
      const answered = !!c.t0;
      const result = answered ? 'answered' : c.outgoing ? 'unanswered' : c.declined ? 'declined-in' : 'missed';
      list.unshift({ id: c.id, peer: c.peerId, video: !!c.video, out: !!c.outgoing, result, at: Date.now(), dur: answered ? Math.round((Date.now() - c.t0) / 1000) : 0 });
      localStorage.setItem(key, JSON.stringify(list.slice(0, 100)));
      this.app.renderTabbar?.();
      if (this.app.tab === 'calls') this.app.renderTabBody?.();
    } catch {}
  }

  // ---- in-call controls
  toggleMute(btn) {
    const t = this.call?.local?.getAudioTracks()[0]; if (!t) return;
    t.enabled = !t.enabled; btn.classList.toggle('off', !t.enabled);
    btn.replaceChildren(icon(t.enabled ? 'mic' : 'micOff')); haptic();
  }
  toggleCamera(btn) {
    const t = this.call?.local?.getVideoTracks()[0]; if (!t) return;
    t.enabled = !t.enabled; btn.classList.toggle('off', !t.enabled);
    btn.replaceChildren(icon(t.enabled ? 'video' : 'videoOff')); haptic();
  }
  async switchCamera() {
    const c = this.call; if (!c?.video || !c.pc) return;
    const next = c.facing === 'user' ? 'environment' : 'user';
    try {
      const s = await navigator.mediaDevices.getUserMedia({ video: { facingMode: { exact: next } } });
      const nt = s.getVideoTracks()[0];
      const old = c.local.getVideoTracks()[0];
      const sender = c.pc.getSenders().find((x) => x.track?.kind === 'video');
      await sender?.replaceTrack(nt);
      if (old) { c.local.removeTrack(old); old.stop(); }
      c.local.addTrack(nt); c.facing = next;
      if (this.ui?.localVideo) this.ui.localVideo.srcObject = c.local;
      haptic();
    } catch { toast(t('No other camera found')); }
  }
  async toggleSpeaker(btn) {
    const el = this.ui?.remoteVideo || this.ui?.remoteAudio;
    if (!el?.setSinkId) { toast(t('Use your phone’s speaker button or volume keys')); return; }
    try {
      const outs = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'audiooutput');
      if (outs.length < 2) { toast(t('Only one audio output available')); return; }
      const i = outs.findIndex((d) => d.deviceId === (el.sinkId || 'default'));
      const nx = outs[(i + 1) % outs.length];
      await el.setSinkId(nx.deviceId);
      toast(t('Audio:') + ' ' + (nx.label || ((i + 1) % outs.length + 1)));
      btn.classList.toggle('on');
    } catch { toast(t('Could not switch audio output')); }
  }

  // ---- UI
  setStatus(t) { if (this.ui) this.ui.status.textContent = t; }
  attachRemote() {
    const c = this.call; if (!c || !this.ui) return;
    if (this.ui.remoteVideo) { this.ui.remoteVideo.srcObject = c.remote; this.ui.remoteVideo.play?.().catch(() => {}); }
    if (this.ui.remoteAudio) { this.ui.remoteAudio.srcObject = c.remote; this.ui.remoteAudio.play?.().catch(() => {}); }
  }
  renderUI() {
    const c = this.call; if (!c) return;
    const name = c.peer?.display_name || c.peer?.username || 'Unknown';
    this.ui?.root.remove();
    const status = h('div', { class: 'call-status', 'aria-live': 'polite' },
      c.state === 'ringing' ? (c.video ? t('Incoming video call') : t('Incoming voice call')) : c.state === 'calling' ? t('Calling…') : c.state === 'connecting' ? t('Connecting…') : '');
    const remoteVideo = c.video ? h('video', { class: 'remote-video', autoplay: true, playsinline: true }) : null;
    const remoteAudio = c.video ? null : h('audio', { autoplay: true });
    const localVideo = c.video ? h('video', { class: 'local-video', autoplay: true, playsinline: true, muted: true }) : null;
    if (localVideo) localVideo.muted = true;
    const btn = (ic, label, fn, cls = '') => h('button', { class: 'call-btn ' + cls, 'aria-label': label, title: label, onclick: (e) => fn(e.currentTarget) }, icon(ic, 26));
    const controls = c.state === 'ringing'
      ? h('div', { class: 'call-controls ringing' },
        h('div', { class: 'call-ctl' }, btn('phoneOff', t('Decline'), () => this.decline(), 'end'), h('span', null, t('Decline'))),
        h('div', { class: 'call-ctl' }, btn(c.video ? 'video' : 'phone', t('Accept'), () => this.accept(), 'accept pulse'), h('span', null, t('Accept'))))
      : h('div', { class: 'call-controls' },
        btn('mic', t('Mute'), (b) => this.toggleMute(b)),
        c.video ? btn('video', t('Camera on/off'), (b) => this.toggleCamera(b)) : null,
        c.video ? btn('flip', t('Switch camera'), () => this.switchCamera()) : null,
        btn('speaker', t('Speaker'), (b) => this.toggleSpeaker(b)),
        btn('phoneOff', t('End call'), () => this.hangup(), 'end'));
    const root = h('div', { class: 'call-screen ' + (c.video ? 'is-video' : 'is-voice') + (c.state === 'connected' ? ' connected' : ''), role: 'dialog', 'aria-label': t('Call with {name}', { name }) },
      h('div', { class: 'call-aurora' }),
      remoteVideo, remoteAudio,
      h('div', { class: 'call-top' },
        avatar(name, this.app.avatarUrl(c.peer), c.video && c.state === 'connected' ? 44 : 112, 'call-avatar'),
        h('div', { class: 'call-name' }, name),
        h('div', { class: 'call-sub' }, icon('lock', 14), ' ' + t('End-to-end encrypted')),
        status),
      localVideo, controls);
    document.body.append(root);
    this.ui = { root, status, remoteVideo, remoteAudio, localVideo };
    if (c.local && localVideo) localVideo.srcObject = c.local;
    if (c.remote) this.attachRemote();
  }
}
