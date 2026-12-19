// Writes incoming peer-to-peer file chunks straight to disk (Origin Private
// File System, in place, so a 5 GB file never sits in memory and a transfer
// can resume from the bytes already on disk).
let h = null, size = 0, lastFlush = 0;
onmessage = async (e) => {
  const { op, seq } = e.data;
  try {
    if (op === 'open') {
      const root = await navigator.storage.getDirectory();
      const fh = await root.getFileHandle(e.data.name, { create: true });
      h = await fh.createSyncAccessHandle();
      size = h.getSize(); lastFlush = size;
      postMessage({ seq, size });
    } else if (op === 'write') {
      const n = h.write(new Uint8Array(e.data.data), { at: size });
      size += n;
      if (size - lastFlush > 32 * 1024 * 1024) { h.flush(); lastFlush = size; }
      postMessage({ seq, size });
    } else if (op === 'close') {
      if (h) { h.flush(); h.close(); h = null; }
      postMessage({ seq, size });
    }
  } catch (err) {
    postMessage({ seq, error: String((err && err.message) || err) });
  }
};
