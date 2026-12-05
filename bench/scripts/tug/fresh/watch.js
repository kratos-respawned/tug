// Usage: node watch.js FILE OUTDIR   Every 20 ms writes what one long-running process sees of FILE:
// OUTDIR/stat (size and mtime second), OUTDIR/reread (content read through a new open) and
// OUTDIR/held (content read through one descriptor kept open since the file first existed).
const fs = require('fs');
const [file, out] = process.argv.slice(2);
let held = null;
const put = (name, text) => {
  fs.writeFileSync(`${out}/${name}.tmp`, text);
  fs.renameSync(`${out}/${name}.tmp`, `${out}/${name}`);
};
setInterval(() => {
  let stat = 'missing', reread = 'missing', heldText = 'none';
  try { const s = fs.statSync(file); stat = `${s.size} ${Math.floor(s.mtimeMs / 1000)}`; } catch {}
  try { reread = fs.readFileSync(file, 'utf8'); } catch {}
  try { held ??= fs.openSync(file, 'r'); } catch {}
  if (held !== null) {
    const buf = Buffer.alloc(256);
    heldText = buf.toString('utf8', 0, fs.readSync(held, buf, 0, 256, 0));
  }
  put('stat', stat); put('reread', reread); put('held', heldText);
}, 20);
