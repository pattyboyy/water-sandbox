// Runs scenes at a quality and checks what a GPU does not report: indirect dispatches past the group limit are skipped
// without an error. Also checks that the water stays water: cells neither empty out nor pile up, the pressure solve
// converges, and nothing is lost. node tools/scenes.mjs [quality] [scene:frames,...]
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [q = 'ultra', list = 'dam:120,pool:90,waves:120,falls:120,drop:90,twin:90,storm:120,vortex:120,brim:120,jets:120'] = process.argv.slice(2);
const s = await serve(0), b = await launch({ width: 640, height: 360 });
try {
  for (const it of list.split(',')) {
    const [scene, n] = it.split(':');
    await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${scene}&q=${q}${process.env.WITHOUT ? `&without=${process.env.WITHOUT}` : ""}`); await new Promise(r => setTimeout(r, 600)); await b.evaluate('app.ready');
    const r = JSON.parse(await b.evaluate(`(async()=>{const f=app.fluid,g=app.gpu,lim=g.device.limits.maxComputeWorkgroupsPerDimension;let top=0,at='',fly=0,res=0,lo=99,hi=0,st=await f.stats();
      for(let i=1;i<=${n};i++){f.step(1/60);if(i%2===0)await g.device.queue.onSubmittedWorkDone();if(i%15===0){st=await f.stats();fly=Math.max(fly,(await g.read(g.res.OH,0,32,Uint32Array))[5]/f.maxO);res=Math.max(res,st.resMean);lo=Math.min(lo,st.ppc);hi=Math.max(hi,st.ppc);
        const B=new Map();for(const[,[a]]of g.indirect)if(!B.has(a))B.set(a,await g.read(a,0,a.size,Uint32Array));for(const[k,[a,o]]of g.indirect){const m=Math.max(...B.get(a).slice(o/4,o/4+3));if(m>top){top=m;at=k}}}}
      return JSON.stringify({top,at,fly,res,lo,hi,lim,full:st.particles/f.maxP,ke:st.ke,vmax:st.vmax,e:g.errors.slice(0,2).join(' ')})})()`));
    const bad = [r.top > r.lim && 'dispatch past the limit', r.res > 0.02 && 'pressure', (r.lo < 5 || r.hi > 9.5) && 'density', r.full > 0.999 && 'particle buffer full', r.fly >= 1 && 'too much water in flight', r.e].filter(Boolean);
    console.log(`${bad.length ? 'FAIL' : 'PASS'} ${q} ${scene}: most groups ${r.top} of ${r.lim} (${r.at}), mean residual ${r.res.toExponential(1)}, in flight ${(r.fly * 100).toFixed(0)} %, particles per cell ${r.lo.toFixed(1)}-${r.hi.toFixed(1)}, energy ${r.ke.toFixed(3)}, buffer ${(r.full * 100).toFixed(0)} %  ${bad.join(', ')}`);
  }
} catch (e) { console.log('FAIL', e.message.slice(0, 1500)); } finally { await b.close(); s.close(); }
