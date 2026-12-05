// Usage: node check.js NAME CONDITION [NAME CONDITION ...]   Runs each shell CONDITION as a new
// process every 20 ms, all in parallel, and prints the seconds until it first succeeded.
const { spawn } = require('child_process');
const args = process.argv.slice(2);
const start = performance.now();
const holds = (cond) => new Promise((done) => spawn('sh', ['-c', cond], { stdio: 'ignore' }).on('exit', (code) => done(code === 0)));
async function poll(name, cond) {
  while (performance.now() - start < 3000) {
    if (await holds(cond)) return `${name} ${((performance.now() - start) / 1000).toFixed(3)}`;
    await new Promise((r) => setTimeout(r, 20));
  }
  return `${name} never`;
}
const polls = [];
for (let i = 0; i < args.length; i += 2) polls.push(poll(args[i], args[i + 1]));
Promise.all(polls).then((lines) => console.log(lines.join('\n')));
