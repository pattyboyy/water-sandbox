// Run JS in the real app page at a given state: node tools/page.mjs q scene:frames 'return await ...'
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [q = 'high', sf = 'dam:60', js = 'return 1'] = process.argv.slice(2); const [scene, n = '0'] = sf.split(':'); const s = await serve(0), b = await launch({ width: 1280, height: 720 });
try { await b.navigate(`http://127.0.0.1:${s.address().port}/?test=1&scene=${scene}&q=${q}`); await new Promise(r => setTimeout(r, 600)); await b.evaluate('app.ready'); if (+n) await b.evaluate(`app.advance(${n},1/60,1000)`);
  const r = await b.evaluate(`(async()=>{${js}})()`); console.log(typeof r === 'string' ? r : JSON.stringify(r)); console.log('errors:', await b.evaluate('app.gpu.errors.join("\\n").slice(0,2000)||"none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 2500)); } finally { await b.close(); s.close(); }
