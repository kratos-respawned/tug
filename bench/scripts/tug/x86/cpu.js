// A mixed CPU load for comparing arm64, FEX and QEMU: integer math, floats, strings, JSON, regex, maps.
const start = process.hrtime.bigint();
let primes = 0;
for (let n = 2; n < 2_000_000; n++) {
  let prime = true;
  for (let d = 2; d * d <= n; d++) if (n % d === 0) { prime = false; break; }
  if (prime) primes++;
}
let x = 0;
for (let i = 1; i < 20_000_000; i++) x += Math.sin(i) * Math.sqrt(i);
const rows = Array.from({ length: 200_000 }, (_, i) => ({ id: i, name: `user${i}`, tags: ['a', 'b', String(i % 7)] }));
const parsed = JSON.parse(JSON.stringify(rows));
const emails = parsed.map(r => `${r.name}@example.com`).filter(e => /^user\d*7@example\.com$/.test(e)).length;
const counts = new Map();
for (const r of parsed) counts.set(r.tags[2], (counts.get(r.tags[2]) || 0) + 1);
const seconds = Number(process.hrtime.bigint() - start) / 1e9;
console.log(JSON.stringify({ primes, x: Math.round(x), emails, groups: counts.size, seconds: +seconds.toFixed(3) }));
