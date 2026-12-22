// Finds code that a // comment in the middle of a long shader line has swallowed: it compiles, but what stood behind it is gone.
// Usage: node tools/lint.mjs
import { readdirSync, readFileSync } from 'node:fs';
const dir = new URL('../shaders/', import.meta.url); let bad = 0;
for (const f of readdirSync(dir).filter(f => f.endsWith('.wgsl'))) readFileSync(new URL(f, dir), 'utf8').split('\n').forEach((l, i) => {
  const t = l.replace(/\/\*.*?\*\//g, ''); const k = t.indexOf('//'); if (k < 0 || t.startsWith('//#')) return;
  const c = t.slice(k); if (/\b(let|var)\s+\w+\s*(:\s*\w+\s*)?=|[\w\])]\s*[*+-]=\s*[\w(]|;\s*(return|if|for)\b.*;|;\s*\}\s*$/.test(c)) { bad++; console.log(`${f}:${i + 1}: ${c.trim().slice(0, 160)}`); }
});
console.log(bad ? `FAIL ${bad} comments hold code` : 'PASS no comment holds code'); process.exit(bad ? 1 : 0);
