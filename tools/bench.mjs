// Per-pass GPU timings: node tools/bench.mjs quality scene warmup frames "js"
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [q = 'high', scene = 'dam', warm = '40', n = '40', js = ''] = process.argv.slice(2); const s = await serve(0), b = await launch({ width: 2560, height: 1440 });
try { await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${scene}&q=${q}`); await new Promise(r => setTimeout(r, 600)); await b.evaluate('app.ready'); if (js) await b.evaluate(`(async()=>{${js}})()`);
  await b.evaluate(`app.advance(${warm},1/60,1000)`); await b.evaluate('app.gpu.prof.times={}'); const wall = await b.evaluate(`(async()=>{const t=performance.now();await app.advance(${n},1/60,1);return (performance.now()-t)/${n}})()`);
  const t = JSON.parse(await b.evaluate('JSON.stringify(app.gpu.prof.times)')); const sum = Object.values(t).reduce((a, b) => a + b, 0);
  console.log(q, scene, 'gpu total', sum.toFixed(2), 'ms, wall', wall.toFixed(2), 'ms |', Object.entries(t).map(([k, v]) => k + ' ' + v.toFixed(2)).join('  ')); console.log('stats', await b.evaluate('(async()=>JSON.stringify(await app.fluid.stats()))()')); console.log('errors:', await b.evaluate('app.gpu.errors.join("\\n").slice(0,2000)||"none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 2500)); } finally { await b.close(); s.close(); }
