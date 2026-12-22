// Finds code that a // comment in the middle of a long shader line has swallowed: it compiles, but what stood behind it is gone.
// Usage: node tools/lint.mjs
import { readdirSync, readFileSync } from 'node:fs';
const dir = new URL('../shaders/', import.meta.url); let bad = 0;
for (const f of readdirSync(dir).filter(f => f.endsWith('.wgsl'))) readFileSync(new URL(f, dir), 'utf8').split('\n').forEach((l, i) => {
  const t = l.replace(/\/\*.*?\*\//g, ''); const k = t.indexOf('//'); if (k < 0 || t.startsWith('//#')) return;
  const c = t.slice(k); if (/\b(let|var)\s+\w+\s*(:\s*\w+\s*)?=|[\w\])]\s*[*+-]=\s*[\w(]|;\s*(return|if|for)\b.*;|;\s*\}\s*$/.test(c)) { bad++; console.log(`${f}:${i + 1}: ${c.trim().slice(0, 160)}`); }
});
let many = 0; for (const f of readdirSync(dir).filter(f => f.endsWith('.wgsl'))) { let k = ''; for (const l of readFileSync(new URL(f, dir), 'utf8').split('\n')) { // Safari on an iPhone rejects shaders with more than 8 buffers
  if (l.startsWith('//#kernel')) k = l.split(' ')[1]; if (!/^\s*\/\/#use/.test(l)) continue; const n = l.split(/\s+/).filter(u => /^\w+:(r|rw|a)(:|$)/.test(u)).length; if (n > 8) { many++; console.log(`${f} ${k}: ${n} buffers`); } const w = l.split(/\s+/).filter(u => /^\w+:w(:|$)/.test(u)).length; if (w > 4) { many++; console.log(`${f} ${k}: writes ${w} textures`); } } }
const v = [readFileSync(new URL('../version.txt', dir), 'utf8').trim(), /const VERSION = '(.*?)'/.exec(readFileSync(new URL('../src/main.js', dir), 'utf8'))?.[1]]; if (v[0] !== v[1]) { many++; console.log(`version.txt says ${v[0]}, src/main.js says ${v[1]}: phones would fetch the page twice`); }
console.log(bad ? `FAIL ${bad} comments hold code` : 'PASS no comment holds code'); console.log(many ? `FAIL ${many} shaders with more than 8 buffers or 4 written textures` : 'PASS no shader with more than 8 buffers or 4 written textures, one version number'); process.exit(bad || many ? 1 : 0);
