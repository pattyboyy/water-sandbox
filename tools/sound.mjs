// Record the sound of a scene without hearing it: node tools/sound.mjs out quality scene frames "js" ["js at frame n" n]
// Writes out.json (what the simulation reported, per frame) and, once src/synth.js has played it, out.wav.
import { writeFileSync } from 'node:fs'; import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [out, q = 'low', scene = 'dam', n = '360', js = '', late = '', at = '-1'] = process.argv.slice(2); const s = await serve(0), b = await launch({ width: 640, height: 360 });
try { await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${scene}&q=${q}`); await new Promise(r => setTimeout(r, 600)); await b.evaluate('app.ready');
  const J = JSON.parse(await b.evaluate(`(async()=>{ const S = await import('./src/sound.js'); await app.draw(); ${js}; let old = await S.counters(app.gpu); const F = [];
    for (let i = 0; i < ${n}; i++) { if (i === ${at}) { ${late} } app.pre?.(); app.fluid.step(1/60); const now = await S.counters(app.gpu); F.push(S.features(now, old, 1/60, app)); old = now; } return JSON.stringify(F); })()`));
  writeFileSync(out + '.json', JSON.stringify(J)); const sum = (k, a, z) => J.slice(a, z).reduce((t, f) => t + f[k].reduce((x, y) => x + y, 0), 0) / Math.max(1, Math.min(z, J.length) - a);
  for (let a = 0; a < J.length; a += 30) console.log(scene, q, (a / 60).toFixed(1) + 's', 'air', sum('air', a, a + 30).toFixed(0), 'hit', sum('hit', a, a + 30).toFixed(1), 'slam', sum('slam', a, a + 30).toFixed(1), 'out', (J.slice(a, a + 30).reduce((t, f) => t + f.out, 0) / 30).toFixed(0));
  console.log('errors:', await b.evaluate('app.gpu.errors.join("\\n").slice(0,2000)||"none"'));
  try { const { Synth } = await import('../src/synth.js'); const { wav } = await import('./wav.mjs'); wav(out + '.wav', new Synth(48000), J); } catch (e) { console.log('no sound yet:', e.message.slice(0, 200)); }
} catch (e) { console.log('FAIL', e.message.slice(0, 2500)); } finally { await b.close(); s.close(); }
