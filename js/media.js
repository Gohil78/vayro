// Media helpers: image compression, video thumbnails, voice recording with a
// live waveform, encrypted upload with progress, download + decrypt + cache.
import { t } from './i18n.js';
import { CONFIG } from '../config.js';
import { encryptBlob, decryptBlob } from './crypto.js';
import { mediaGet, mediaPut } from './store.js';

export const MAX_BYTES = CONFIG.MAX_UPLOAD_MB * 1024 * 1024;

export function kindOf(file) {
  const t = file.type || '';
  if (t.startsWith('image/')) return 'image';
  if (t.startsWith('video/')) return 'video';
  if (t.startsWith('audio/')) return 'audio';
  return 'doc';
}

function canvasToBlob(c, type, q) { return new Promise((r) => c.toBlob(r, type, q)); }

async function loadBitmap(file) {
  try { return await createImageBitmap(file, { imageOrientation: 'from-image' }); }
  catch {
    const url = URL.createObjectURL(file);
    try {
      const img = new Image(); img.src = url; await img.decode();
      return img;
    } finally { URL.revokeObjectURL(url); }
  }
}

/** Resize to max 1600px and re-encode as JPEG; returns {blob,w,h,th}. GIFs are kept as-is. */
export async function compressImage(file, max = 1600, quality = 0.82) {
  const bmp = await loadBitmap(file);
  const w0 = bmp.width, h0 = bmp.height;
  const th = tinyThumb(bmp, w0, h0);
  if (file.type === 'image/gif') { bmp.close?.(); return { blob: file, w: w0, h: h0, th }; }
  const s = Math.min(1, max / Math.max(w0, h0));
  const w = Math.round(w0 * s), hgt = Math.round(h0 * s);
  const c = document.createElement('canvas'); c.width = w; c.height = hgt;
  c.getContext('2d').drawImage(bmp, 0, 0, w, hgt);
  bmp.close?.();
  let blob = await canvasToBlob(c, 'image/jpeg', quality);
  c.width = c.height = 0; // free the backing store
  if (!blob || (blob.size > file.size && s === 1)) blob = file;
  return { blob, w, h: hgt, th };
}

/** ~24px blurred preview as a data URL (travels inside the encrypted payload). */
function tinyThumb(src, w, hgt) {
  const s = 24 / Math.max(w, hgt);
  const c = document.createElement('canvas');
  c.width = Math.max(1, Math.round(w * s)); c.height = Math.max(1, Math.round(hgt * s));
  c.getContext('2d').drawImage(src, 0, 0, c.width, c.height);
  const url = c.toDataURL('image/jpeg', 0.5);
  c.width = c.height = 0;
  return url;
}

/** Duration, size and a poster frame for a video file (best effort, 4s timeout). */
export function videoInfo(file) {
  return new Promise((resolve) => {
    const url = URL.createObjectURL(file);
    const v = document.createElement('video');
    v.muted = true; v.preload = 'metadata'; v.playsInline = true; v.src = url;
    let done = false;
    const finish = (info) => { if (done) return; done = true; v.removeAttribute('src'); v.load(); URL.revokeObjectURL(url); resolve(info); };
    const t = setTimeout(() => finish({}), 4000);
    v.onloadedmetadata = () => { v.currentTime = Math.min(0.2, v.duration / 2 || 0); };
    v.onseeked = () => { clearTimeout(t); let th = null; try { th = tinyThumb(v, v.videoWidth, v.videoHeight); } catch {} finish({ dur: v.duration, w: v.videoWidth, h: v.videoHeight, th }); };
    v.onerror = () => { clearTimeout(t); finish({}); };
  });
}

export function audioDuration(file) {
  return new Promise((resolve) => {
    const url = URL.createObjectURL(file);
    const a = new Audio(); a.preload = 'metadata'; a.src = url;
    const fin = (d) => { URL.revokeObjectURL(url); a.removeAttribute('src'); resolve(d); };
    a.onloadedmetadata = () => fin(isFinite(a.duration) ? a.duration : null);
    a.onerror = () => fin(null);
    setTimeout(() => fin(null), 3000);
  });
}

// ---- voice recording
export function recorderSupported() { return !!(navigator.mediaDevices?.getUserMedia && window.MediaRecorder); }

export async function startRecording(onLevel) {
  const stream = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true } });
  const types = ['audio/webm;codecs=opus', 'audio/mp4', 'audio/ogg;codecs=opus', 'audio/webm'];
  const mimeType = types.find((t) => MediaRecorder.isTypeSupported?.(t)) || '';
  const rec = new MediaRecorder(stream, mimeType ? { mimeType, audioBitsPerSecond: 32000 } : undefined);
  const chunks = [];
  rec.ondataavailable = (e) => e.data.size && chunks.push(e.data);
  const ctx = new (window.AudioContext || window.webkitAudioContext)();
  const srcNode = ctx.createMediaStreamSource(stream);
  const an = ctx.createAnalyser(); an.fftSize = 512;
  srcNode.connect(an);
  const buf = new Uint8Array(an.fftSize);
  const levels = [];
  const t0 = performance.now();
  const timer = setInterval(() => {
    an.getByteTimeDomainData(buf);
    let sum = 0; for (const v of buf) { const x = (v - 128) / 128; sum += x * x; }
    const lvl = Math.min(1, Math.sqrt(sum / buf.length) * 4);
    levels.push(lvl); onLevel?.(lvl, (performance.now() - t0) / 1000);
  }, 80);
  rec.start(250);
  const cleanup = () => { clearInterval(timer); stream.getTracks().forEach((t) => t.stop()); srcNode.disconnect(); ctx.close().catch(() => {}); };
  return {
    stop: () => new Promise((resolve) => {
      rec.onstop = () => {
        cleanup();
        const dur = (performance.now() - t0) / 1000;
        resolve({ blob: new Blob(chunks, { type: rec.mimeType || 'audio/webm' }), dur, wave: downsample(levels, 48) });
        chunks.length = 0;
      };
      rec.stop();
    }),
    cancel: () => { rec.onstop = null; try { rec.stop(); } catch {} cleanup(); chunks.length = 0; },
  };
}

export function downsample(levels, n) {
  if (!levels.length) return Array(n).fill(4);
  const out = [];
  for (let i = 0; i < n; i++) {
    const a = Math.floor(i * levels.length / n), b = Math.max(a + 1, Math.floor((i + 1) * levels.length / n));
    let m = 0; for (let j = a; j < b; j++) m = Math.max(m, levels[j] || 0);
    out.push(m);
  }
  const peak = Math.max(...out, 0.05);
  return out.map((v) => Math.max(2, Math.round((v / peak) * 31)));
}

// ---- encrypted transfer
/** Encrypts `blob`, uploads ciphertext to media/<path> with progress. Returns {key, iv, size}. */
export async function encryptForUpload(blob) {
  const { data, key, iv } = await encryptBlob(blob);
  return { data, key, iv };
}

export function uploadEncrypted(sb, path, data, onProgress, bucket = 'media') {
  return new Promise(async (resolve, reject) => {
    const { data: { session } } = await sb.auth.getSession();
    const xhr = new XMLHttpRequest();
    xhr.open('POST', `${CONFIG.SUPABASE_URL}/storage/v1/object/${bucket}/${path}`);
    xhr.setRequestHeader('Authorization', 'Bearer ' + session?.access_token);
    xhr.setRequestHeader('apikey', CONFIG.SUPABASE_ANON_KEY);
    xhr.setRequestHeader('x-upsert', 'false');
    xhr.setRequestHeader('Content-Type', 'application/octet-stream');
    xhr.upload.onprogress = (e) => e.lengthComputable && onProgress?.(e.loaded / e.total);
    xhr.onload = () => {
      if (xhr.status < 300 || xhr.status === 409 || /already exists|Duplicate/i.test(xhr.responseText)) resolve();
      else reject(new Error(`Upload failed (${xhr.status}): ${xhr.responseText.slice(0, 120)}`));
    };
    xhr.onerror = () => reject(Object.assign(new Error('network'), { network: true }));
    xhr.send(new Blob([data], { type: 'application/octet-stream' }));
  });
}

/**
 * Get the decrypted media for a message: local cache first, then download,
 * decrypt, cache, and tell the server we fetched it (so it can be purged).
 */
const inflight = new Map();
export function fetchMedia(app, msg) {
  if (inflight.has(msg.row.id)) return inflight.get(msg.row.id);
  const p = (async () => {
    const cached = await mediaGet(msg.row.id);
    if (cached) return cached;
    const m = msg.payload?.m;
    if (!m || !msg.row.media_path) throw new Error('nomedia');
    if (msg.row.media_purged) throw new Error('expired');
    const { data, error } = await app.sb.storage.from('media').download(msg.row.media_path);
    if (error || !data) throw new Error(error?.statusCode == 400 || error?.statusCode == 404 || /not found/i.test(error?.message || '') ? 'expired' : (error?.message || 'download failed'));
    const blob = await decryptBlob(await data.arrayBuffer(), m.k, m.iv, m.mime);
    await mediaPut(msg.row.id, blob);
    if (msg.row.sender_id !== app.me.id) app.reportFetched(msg.row);
    return blob;
  })();
  inflight.set(msg.row.id, p);
  p.finally(() => inflight.delete(msg.row.id));
  return p;
}
