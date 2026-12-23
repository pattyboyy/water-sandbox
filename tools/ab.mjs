// Interleaved A/B timing on one frozen simulation state, so background GPU load hits every variant alike.
// node tools/ab.mjs q scene:frames '{"base":"","nofoam":"app.renderer.opt.foam=0"}' [rounds] [physics]
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [q = 'high', sf = 'dam:70', vs = '{"base":""}', rounds = '12', phys = ''] = process.argv.slice(2); const [scene, warm] = sf.split(':'), V = JSON.parse(vs);
const s = await serve(0), b = await launch({ width: 2560, height: 1440 });
try { await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${scene}&q=${q}`); await new Promise(r => setTimeout(r, 600)); await b.evaluate('app.ready'); await b.evaluate(`app.advance(${warm},1/60,1000)`);
  const r = JSON.parse(await b.evaluate(`(async()=>{const V=${JSON.stringify(V)},acc={},P=app.gpu.prof,F=Object.fromEntries(Object.entries(V).map(([k,c])=>[k,new Function('app',c)]));for(const k in V)acc[k]={};
    for(let i=0;i<${rounds};i++)for(const k in V){F[k](app);for(let j=0;j<3;j++){P.times={};P.begin();${phys ? 'app.fluid.step(1/60);' : ''}await app.draw();if(j)for(const n in P.times)(acc[k][n]??=[]).push(P.times[n]);}}
    const med=a=>a.sort((x,y)=>x-y)[a.length>>1];return JSON.stringify(Object.fromEntries(Object.entries(acc).map(([k,o])=>[k,Object.fromEntries(Object.entries(o).map(([n,a])=>[n,+(med(a)*a.length/${2 * rounds}).toFixed(2)]))])))})()`));
  const names = [...new Set(Object.values(r).flatMap(Object.keys))]; console.log(''.padEnd(12), ...Object.keys(r).map(k => k.padStart(9))); for (const n of names) console.log(n.padEnd(12), ...Object.values(r).map(o => String(o[n] ?? '-').padStart(9)));
  console.log('total'.padEnd(12), ...Object.values(r).map(o => Object.values(o).reduce((a, c) => a + c, 0).toFixed(2).padStart(9))); console.log('errors:', await b.evaluate('app.gpu.errors.join("\\n").slice(0,2000)||"none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 2500)); } finally { await b.close(); s.close(); }
