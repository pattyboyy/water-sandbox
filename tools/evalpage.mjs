// Run a JS snippet (file path or inline) against test-physics.html and print the result.
import { launch } from './cdp.mjs'; import { serve } from '../server.mjs';
const [q, code] = process.argv.slice(2); const s = await serve(0), b = await launch();
try { await b.navigate(`http://127.0.0.1:${s.address().port}/test-physics.html?q=${q}`); await new Promise(r => setTimeout(r, 700));
  await b.evaluate('window.ready'); console.log(await b.evaluate(`(async()=>{${code}})()`)); console.log('errors:', await b.evaluate('gpu.errors.join("\\n") || "none"'));
} catch (e) { console.log('FAIL', e.message.slice(0, 2000)); } finally { await b.close(); s.close(); }
