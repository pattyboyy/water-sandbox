// Floating equilibrium against Archimedes: node tools/float.mjs '{"ghost":true}' [frames]
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [cfg = '{}', frames = '480', q = 'low'] = process.argv.slice(2); const s = await serve(0), b = await launch();
try { await b.navigate(`http://127.0.0.1:${s.address().port}/test-physics.html?q=${q}`); await new Promise(r => setTimeout(r, 700)); await b.evaluate('window.ready');
  console.log(cfg, 'expected: box 0.459  sphere(.25) 0.529  sphere(.7) 0.400', '\n' + await b.evaluate(`(async()=>{Object.assign(fluid.cfg,${cfg});fluid.loadScene({size:[4,2,2],fluid:[{min:[0,0,0],max:[4,.45,2]}],bodies:[{shape:'box',pos:[.8,.55,1],half:[.2,.2,.2],density:.5},{shape:'sphere',pos:[2,.6,1],half:[.2,.2,.2],density:.25},{shape:'sphere',pos:[3.1,.5,1],half:[.2,.2,.2],density:.7}]});
    const o=[],sum=[0,0,0];let n=0;for(let i=1;i<=${frames};i++){fluid.step(1/60);if(i%30===0){const d=await gpu.read(gpu.res.bodies);const y=[0,1,2].map(k=>d[k*32+1]);if(i>${frames}/2){n++;y.forEach((v,k)=>sum[k]+=v);}if(i%60===0)o.push((i/60).toFixed(0)+'s '+y.map(v=>v.toFixed(3)).join(' ')+'  v '+[0,1,2].map(k=>Math.hypot(d[k*32+8],d[k*32+9],d[k*32+10]).toFixed(3)).join(' '));}}
    const st=await fluid.stats();return o.join('\\n')+'\\nmean 2nd half '+sum.map(v=>(v/n).toFixed(3)).join(' ')+'  ke '+st.ke.toExponential(2)+' vmax '+st.vmax})()`)); console.log('errors:', await b.evaluate('gpu.errors.join("\\n")||"none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 2500)); } finally { await b.close(); s.close(); }
