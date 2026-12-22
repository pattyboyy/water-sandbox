// Water-surface quality: height map, shaded relief image and high-pass roughness in millimetres.
// node tools/relief.mjs out.png scene:frames q '{"label":"js run before stepping", ...}'
import { writeFileSync, unlinkSync } from 'node:fs'; import { execFileSync } from 'node:child_process'; import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [out, sf, q = 'high', vs = '{"base":""}'] = process.argv.slice(2), [scene, n] = sf.split(':'), V = JSON.parse(vs), files = []; const s = await serve(0);
await Promise.all(Object.entries(V).map(async ([k, js]) => { const b = await launch({ width: 640, height: 360 });
  try { await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${scene}&q=${q}`); await new Promise(r => setTimeout(r, 600)); await b.evaluate('app.ready'); await b.evaluate(`(async()=>{${js}})()`); await b.evaluate(`app.advance(${n},1/60,1000)`);
    const r = JSON.parse(await b.evaluate(`(async()=>{const g=app.gpu,t=g.res.phiTex,[X,Y,Z]=t.size,row=Math.ceil(X*2/256)*256,buf=g.device.createBuffer({size:row*Y*Z,usage:9});const e=g.device.createCommandEncoder();e.copyTextureToBuffer({texture:t.tex},{buffer:buf,bytesPerRow:row,rowsPerImage:Y},[X,Y,Z]);g.device.queue.submit([e.finish()]);await buf.mapAsync(1);const u=new Uint16Array(buf.getMappedRange());
      const h2f=h=>{const s=h>>15?-1:1,x=(h>>10)&31,m=h&1023;return x?s*2**(x-15)*(1+m/1024):s*2**-14*m/1024},H=new Float32Array(X*Z),R=row/2;for(let z=0;z<Z;z++)for(let x=0;x<X;x++){let p=9;for(let y=Y-1;y>=0;y--){const v=h2f(u[x+R*(y+Y*z)]);if(v<0){H[x+X*z]=(y+.5+(p<9?v/(v-p):0))*app.fluid.h*500;break;}p=v;}}
      const st=await app.fluid.stats();return JSON.stringify({X,Z,h:app.fluid.h*500,ke:st.ke,vmax:st.vmax,errs:g.errors.slice(0,2),d:btoa(String.fromCharCode(...[]))+Array.from(H,v=>v.toFixed(2)).join(',')})})()`));
    const f = out.replace('.png', `-${k}.json`); writeFileSync(f, JSON.stringify({ ...r, k })); files.push(f);
  } catch (e) { console.log(k, 'FAIL', e.message.slice(0, 1500)); } finally { await b.close(); } })); s.close(); files.sort((a, b) => Object.keys(V).findIndex(k => a.includes('-' + k)) - Object.keys(V).findIndex(k => b.includes('-' + k)));
console.log(execFileSync('python', ['-c', `
import sys,json,numpy as np
from PIL import Image,ImageDraw,ImageFilter
ims=[]
def blur(a,s):
    r=int(s*3);k=np.exp(-np.arange(-r,r+1)**2/(2*s*s));k/=k.sum()
    for ax in (0,1):
        a=np.apply_along_axis(lambda v:np.convolve(np.pad(v,r,mode='reflect'),k,'valid'),ax,a)
    return a
for f in sys.argv[2:]:
    j=json.load(open(f));H=np.array([float(v) for v in j['d'].split(',')]).reshape(j['Z'],j['X']);h=j['h']
    hp=H-blur(H,4.0);gz,gx=np.gradient(blur(H,1.5)/h);sl=np.hypot(gx,gz);flat=sl<0.12;steep=(sl>=0.25)&(sl<2)
    m=lambda M: float(np.sqrt((np.clip(hp[M],-20,20)**2).mean())) if M.sum()>200 else float('nan')
    print(f"{j['k']:<12} roughness flat {m(flat):.3f} mm  steep {m(steep):.3f} mm  (steep share {steep.mean():.2f})  mean level {H.mean():.1f} mm  ke {j['ke']:.4f} vmax {j['vmax']:.2f}  {j['errs'] or ''}")
    gz,gx=np.gradient(H/h);nl=(0.55*gx*-1+0.35*gz*-1+0.75)/np.sqrt(gx**2+gz**2+1);im=Image.fromarray((np.clip(nl,0,1.1)/1.1*255).astype('uint8')).resize((j['X']*2,j['Z']*2),Image.BICUBIC);ImageDraw.Draw(im).text((6,4),j['k'],fill=255);ims.append(im)
w,h=ims[0].size;S=Image.new('L',(w,h*len(ims)));[S.paste(m,(0,i*h)) for i,m in enumerate(ims)];S.save(sys.argv[1])`, out, ...files]).toString()); files.forEach(f => unlinkSync(f));
