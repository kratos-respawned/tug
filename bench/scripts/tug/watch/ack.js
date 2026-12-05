// Usage: node ack.js recursive|flat|chokidar DIR LOG   Appends "<event> <path relative to DIR>" to LOG
// for every event, so a driver on the Mac can time each change on its own clock.
const fs = require('fs');
const path = require('path');
const [mode, dir, log] = process.argv.slice(2);
const ack = (what, name) => fs.appendFileSync(log, `${what} ${name}\n`);
if (mode === 'chokidar') {
  require('chokidar').watch(dir, { ignoreInitial: true })
    .on('all', (what, file) => ack(what, path.relative(dir, file)))
    .on('ready', () => ack('ready', '-'))
    .on('error', (error) => ack('error', error.message));
} else {
  fs.watch(dir, { recursive: mode === 'recursive' }, (what, name) => ack(what, name));
  ack('ready', '-');
}
