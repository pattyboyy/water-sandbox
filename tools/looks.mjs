// Contact sheet: one simulation state rendered under several look settings.
import { writeFileSync } from 'node:fs'; import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [out, scene, frame, looks, q = 'medium', cam = '{}'] = process.argv.slice(2); const s = await serve(0), b = await launch({ width: 1120, height: 630 });
try { await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${scene}&q=${q}`); await new Promise(r => setTimeout(r, 500)); await b.evaluate('app.ready');
  await b.evaluate(`Object.assign(app.renderer.camera, ${cam})`); await b.evaluate(`app.advance(${frame},1/60,1000)`); let i = 0;
  for (const l of JSON.parse(looks)) { await b.evaluate(`(async()=>{const l=${JSON.stringify(l)};Object.assign(app.renderer.look,l.look??{});Object.assign(app.renderer.opt,l.opt??{});if(l.look)app.renderer.skyDirty=true;if(l.cfg){Object.assign(app.fluid.cfg,l.cfg);app.fluid.setParams(1/60,2);const e=app.gpu.device.createCommandEncoder();const f=app.fluid;if(!f.asleep()){f.spilt=false;f.ahead(e,'QA','QB','QC');f.encodeSpill(e);}f.encodeSurface(e);f.cleared.clear();app.gpu.device.queue.submit([e.finish()]);}app.renderer.reset=true;for(let i=0;i<14;i++)await app.draw();await app.gpu.device.queue.onSubmittedWorkDone()})()`);
    writeFileSync(out.replace('.png', `-${i++}.png`), await b.screenshot()); }
  console.log('errors:', await b.evaluate('app.gpu.errors.join("\\n").slice(0,2000)||"none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 2500)); } finally { await b.close(); s.close(); }
import { execFileSync } from 'node:child_process';
const n = JSON.parse(looks).length; execFileSync('python', ['-c', `import sys\nfrom PIL import Image\nim=[Image.open(f) for f in sys.argv[2:]];w,h=im[0].size;s=Image.new('RGB',(w*2,h*(-(-len(im)//2))))\nfor i,m in enumerate(im): s.paste(m,((i%2)*w,(i//2)*h))\ns.save(sys.argv[1])`, out, ...Array.from({ length: n }, (_, i) => out.replace('.png', `-${i}.png`))]);
