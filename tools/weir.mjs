// Overflow against weir theory: feed water in near the bottom at a known rate, wait until as much runs over the glass,
// and compare the discharge with the Rehbock formula for a sharp-crested weir at the measured level,
// q = 2/3 Cd sqrt(2 g) H^1.5. Also checks that no water is lost. node tools/weir.mjs [quality] [glass height] [heads] [cfg]
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [q = 'medium', rim = '0.6', heads = '[0.1,0.2]', cfg = '{}'] = process.argv.slice(2); const s = await serve(0), b = await launch({ width: 640, height: 360 });
try {
  await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=drop&q=${q}`); await new Promise(r => setTimeout(r, 600)); await b.evaluate('app.ready');
  for (const h0 of JSON.parse(heads)) {
    const r = JSON.parse(await b.evaluate(`(async()=>{const f=app.fluid,g=app.gpu,R=g.res,h0=${h0},per=15.36;f.loadScene({size:[5.12,2.56,2.56],rim:${rim},fluid:[{min:[0,0,0],max:[5.12,${+rim + h0},2.56]}]});Object.assign(f.cfg,${cfg});
      const rim=f.rimCells*f.h,v=f.h**3/8,cd=H=>2/3*(0.611+0.08*H/rim)*Math.sqrt(19.62)*H**1.5,want=cd(h0)*per/v/60;
      const level=async()=>{const t=R.phiTex,[X,Y,Z]=t.size,row=Math.ceil(X*2/256)*256,buf=g.device.createBuffer({size:row*Y*Z,usage:9});const e=g.device.createCommandEncoder();e.copyTextureToBuffer({texture:t.tex},{buffer:buf,bytesPerRow:row,rowsPerImage:Y},[X,Y,Z]);g.device.queue.submit([e.finish()]);await buf.mapAsync(1);const u=new Uint16Array(buf.getMappedRange()),
        h2f=h=>{const s=h>>15?-1:1,x=(h>>10)&31,m=h&1023;return x?s*2**(x-15)*(1+m/1024):s*2**-14*m/1024};let H=0,n=0;const L=row/2;for(let z=Math.round(Z*.4);z<Z*.6;z+=2)for(let x=Math.round(X*.25);x<X*.75;x+=2){let p=9;for(let y=Y-1;y>=0;y--){const v=h2f(u[x+L*(y+Y*z)]);if(v<0){H+=(y+.5+(p<9?v/(v-p):0))*f.h/2;n++;break}p=v}}buf.destroy();return H/n};
      const count=async()=>{const ct=(await g.read(R.CT,0,16,Uint32Array))[0],oh=await g.read(R.OH,0,32,Uint32Array),n=Math.min(oh[5],f.maxO),v=await g.read(R.outP,0,Math.max(32,n*32));let fly=0;for(let k=0;k<n;k++)fly+=v[k*8+7]>.5;return{ct,fly,land:oh[1],all:ct+fly+oh[1]}};
      let fed=0,acc=0,first,c0,f0,H=0,n=0;first=await count();for(let i=1;i<=270;i++){acc+=want;const k=Math.floor(acc);acc-=k;const w=1.5*.5*.1*8/(f.h**3)*8;f.emitQueue.push({shape:'box',pos:[2.56,.25,1.28],half:[1.5*k/w*1,.1,.5],vel:[0,0,0]});const e=f.emitQueue.at(-1);e.half=[1.5,.1,k*v/(8*1.5*.1)];e.pos[2]=.3+(i*.37%1)*1.96;fed+=k;f.step(1/60);
        if(i===120){c0=await count();f0=fed}if(i>=120&&i%10===0){H+=await level();n++}if(i%4===3)await g.device.queue.onSubmittedWorkDone()}
      const c1=await count();H=H/n-rim;return JSON.stringify({H,Q:(c0.ct-c1.ct+fed-f0)*v/2.5/per,th:cd(H),lost:c1.all/(first.all+fed)-1,h:f.h,c1,fed,cap:f.maxP,e:g.errors.slice(0,3)})})()`));
    console.log(`${Math.abs(r.Q / r.th - 1) < 0.15 ? 'PASS' : 'FAIL'} head ${(r.H * 1000).toFixed(0)} mm (${(r.H / r.h).toFixed(1)} cells)  flow ${(r.Q * 1000).toFixed(1)} l/s per m, weir ${(r.th * 1000).toFixed(1)}, ratio ${(r.Q / r.th).toFixed(2)}   ${Math.abs(r.lost) < 0.002 ? 'PASS' : 'FAIL'} water kept: ${(r.lost * 100).toFixed(3)} %  ${r.c1.ct} of ${r.cap} in the tank  ${r.e.join('\n').slice(0, 1500)}`);
  }
} catch (e) { console.log('FAIL', e.message.slice(0, 2500)); } finally { await b.close(); s.close(); }
