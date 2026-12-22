// Headless physics regression: prints volume, energy, divergence residual and body state over time.
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [q = 'low', frames = '120', every = '20', which = 'dam'] = process.argv.slice(2);
const scenes = {
  dam: { size: [4, 2, 2], fluid: [{ min: [0, 0, 0], max: [1.3, 1.4, 2] }] },
  calm: { size: [4, 2, 2], fluid: [{ min: [0, 0, 0], max: [4, 0.45, 2] }] },
  float: { size: [4, 2, 2], fluid: [{ min: [0, 0, 0], max: [4, 0.45, 2] }], bodies: [
    { shape: 'box', pos: [1, 0.8, 1], half: [0.2, 0.2, 0.2], density: 0.5 }, { shape: 'sphere', pos: [2, 0.8, 1], half: [0.2, 0.2, 0.2], density: 0.25 }, { shape: 'sphere', pos: [3, 0.8, 1], half: [0.2, 0.2, 0.2], density: 2.5 }] },
};
const s = await serve(0), b = await launch();
b.on((m, p) => { if (m === 'Runtime.consoleAPICalled') console.log('[page]', ...p.args.map(a => a.value ?? a.description).slice(0, 3)); if (m === 'Runtime.exceptionThrown') console.log('[exc]', p.exceptionDetails.exception?.description?.slice(0, 1500)); });
try {
  await b.navigate(`http://127.0.0.1:${s.address().port}/test-physics.html?q=${q}`);
  await new Promise(r => setTimeout(r, 700)); console.log(await b.evaluate('window.ready'));
  await b.evaluate(`fluid.loadScene(${JSON.stringify(scenes[which])})`);
  const rows = JSON.parse(await b.evaluate(`(async()=>{const t=performance.now();const o=await run(${frames},${every});o.push({wall_ms_per_frame:(performance.now()-t)/${frames}});return JSON.stringify(o)})()`));
  for (const r of rows) console.log(Object.entries(r).map(([k, v]) => `${k}=${typeof v === 'number' ? +v.toPrecision(4) : v}`).join(' '));
  for (const c of JSON.parse(await b.evaluate('(async()=>JSON.stringify(await converge(8)))()'))) console.log('  pcg', c.k, 'rz=' + c.rz.toExponential(2), 'mean|div|=' + c.resMean.toExponential(2), 'max=' + c.resMax.toFixed(5));
  if (scenes[which].bodies) console.log('bodies y / vy:', await b.evaluate(`(async()=>{const d=await gpu.read(gpu.res.bodies);return [0,1,2].map(i=>d[i*32+1].toFixed(3)+' / '+d[i*32+9].toFixed(3)).join('   ')})()`));
  console.log('errors:', await b.evaluate('gpu.errors.join("\\n") || "none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 3000)); } finally { await b.close(); s.close(); }
