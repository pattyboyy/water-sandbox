// Render a scene headlessly and save PNGs: node tools/shot.mjs out.png scene=dam frames=60,120 q=high w=1600 h=900 js="..."
import { writeFileSync } from 'node:fs'; import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [out, ...rest] = process.argv.slice(2), a = Object.fromEntries(rest.map(r => { const i = r.indexOf('='); return [r.slice(0, i), r.slice(i + 1)]; }));
const frames = (a.frames ?? '60').split(',').map(Number), s = await serve(0), b = await launch({ width: +(a.w ?? 1600), height: +(a.h ?? 900) });
b.on((m, p) => { if (m === 'Runtime.consoleAPICalled') console.log('[page]', ...p.args.map(x => String(x.value ?? x.description).slice(0, 1500)).slice(0, 3)); if (m === 'Runtime.exceptionThrown') console.log('[exc]', p.exceptionDetails.exception?.description?.slice(0, 1500)); });
const T0 = performance.now(), lap = n => console.log(`  [${((performance.now() - T0) / 1000).toFixed(1)}s] ${n}`);
try {
  await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${a.scene ?? 'dam'}&q=${a.q ?? 'high'}`); await new Promise(r => setTimeout(r, 600)); await b.evaluate('app.ready'); lap('ready');
  if (a.js) await b.evaluate(`(async()=>{${a.js}})()`); let at = 0;
  for (const f of frames) { await b.evaluate(`app.advance(${f - at}, 1/60, ${a.every ?? 1000})`); at = f; lap('frame ' + f); if (a.at) await b.evaluate(`(async()=>{${a.at}})()`);
    const png = await b.screenshot(), name = frames.length > 1 ? out.replace('.png', `-${f}.png`) : out; writeFileSync(name, png); console.log('wrote', name); }
  console.log('gpu ms', await b.evaluate('JSON.stringify(Object.fromEntries(Object.entries(app.gpu.prof.times).map(([k,v])=>[k,+v.toFixed(2)])))'));
  console.log('stats', await b.evaluate('(async()=>JSON.stringify(await app.fluid.stats()))()')); console.log('errors:', await b.evaluate('app.gpu.errors.join("\\n").slice(0,3000) || "none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 4000)); } finally { await b.close(); s.close(); }
