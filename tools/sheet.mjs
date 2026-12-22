// Contact sheet of several scenes from one page load: node tools/sheet.mjs out.png q "dam:60,pool:120" [w] [h]
import { writeFileSync } from 'node:fs'; import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [out, q, list, w = '960', h = '540'] = process.argv.slice(2); const s = await serve(0), b = await launch({ width: +w, height: +h }), names = [];
try { await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${list.split(':')[0]}&q=${q}`); await new Promise(r => setTimeout(r, 500)); await b.evaluate('app.ready');
  for (const it of list.split(',')) { const [sc, f] = it.split(':'); await b.evaluate(`app.load('${sc}')`); await b.evaluate(`app.advance(${f},1/60,1000)`); const n = out.replace('.png', `-${sc}.png`); writeFileSync(n, await b.screenshot()); names.push(n);
    const st = JSON.parse(await b.evaluate('(async()=>JSON.stringify(await app.fluid.stats()))()')); console.log(sc.padEnd(8), 'particles', st.particles, 'vmax', st.vmax, 'ke', st.ke.toFixed(3), 'ppc', st.ppc.toFixed(2), 'spray', st.spray); }
  console.log('errors:', await b.evaluate('app.gpu.errors.join("\\n").slice(0,2000)||"none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 2500)); } finally { await b.close(); s.close(); }
import { execFileSync } from 'node:child_process';
execFileSync('python', ['-c', `import sys\nfrom PIL import Image\nim=[Image.open(f) for f in sys.argv[2:]];w,h=im[0].size;c=2;r=-(-len(im)//c);s=Image.new('RGB',(w*c,h*r))\nfor i,m in enumerate(im): s.paste(m,((i%c)*w,(i//c)*h))\ns.save(sys.argv[1])`, out, ...names]);
