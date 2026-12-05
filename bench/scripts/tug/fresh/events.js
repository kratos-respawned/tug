// Usage: node events.js DIR native|polling|chokidar   Appends one line per change event under DIR to
// /tmp/events: fs.watch (inotify), or chokidar with or without polling (needs CHOKIDAR=path).
const fs = require('fs');
const [dir, mode] = process.argv.slice(2);
const log = (what, name) => fs.appendFileSync('/tmp/events', `${what} ${name}\n`);
if (mode === 'native') {
  fs.watch(dir, (what, name) => log(what, name));
} else {
  const chokidar = require(process.env.CHOKIDAR);
  chokidar.watch(dir, { usePolling: mode === 'polling', interval: 100, ignoreInitial: true })
    .on('all', (what, path) => log(what, path.split('/').pop()));
}
