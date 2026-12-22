// Open sea against theory: wave height (JONSWAP), slopes from the FFT against finite differences, whitecap cover (Monahan).
// node tools/sea.mjs
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
const code = `
const r = app.renderer, g = app.gpu, out = []; await r.setPlace('sea'); const step = async () => { g.prof.begin(); await app.draw(); };
for (const U of [3, 5, 9, 13]) { r.look.wind = U; let v = 0, seam = 0;
  for (let k = 0; k < 6; k++) { r.seaClock = 100 + k * 37.7; await step(); const d = await g.read(g.res.sea); const H = new Float32Array(65536);
    for (let c = 0; c < 3; c++) for (let i = 0; i < 65536; i++) { const h = d[(c * 65536 + i) * 8 + 2]; v += h * h / 65536 / 6; if (!c) H[i] = h; }
    let e = 0, t = 0; for (let y = 0; y < 256; y++) for (let x = 0; x < 256; x++) { const s = d[(y * 256 + x) * 8 + 4], f = (H[y * 256 + (x + 1) % 256] - H[y * 256 + (x + 255) % 256]) / (2 * 83 / 256); e += (f - s) ** 2; t += s * s; } seam = Math.sqrt(e / t); }
  const m = 4 * Math.sqrt(v); out.push((Math.abs(m / r.seaHs - 1) < 0.15 && seam < 0.05 ? 'PASS' : 'FAIL') + ' wind ' + U + ' wave height ' + m.toFixed(3) + ' m, theory ' + r.seaHs.toFixed(3) + '; slope error ' + (seam * 100).toFixed(1) + '%'); }
for (const U of [11, 15]) { r.look.wind = U; let a = 0, n = 0; for (let k = 0; k < 240; k++) { app.fluid.time += 1 / 30; await step(); if (k > 120 && k % 40 === 0) { const f = await g.read(g.res.seaF); n++; for (let i = 0; i < 131072; i++) if (f[i] > 0.25) a++; } }
  const c = a / n / 655.36, w = 3.84e-4 * U ** 3.41; out.push((c / w > 0.5 && c / w < 2 ? 'PASS' : 'FAIL') + ' wind ' + U + ' foam cover ' + c.toFixed(2) + '%, Monahan ' + w.toFixed(2) + '%'); }
return out.join('\\n')`;
console.log(execFileSync('node', [fileURLToPath(new URL('./page.mjs', import.meta.url)), 'low', 'pool:0', code], { encoding: 'utf8' }));
